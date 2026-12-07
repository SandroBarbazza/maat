import Foundation
import MaatCore
import SwiftData

/// SwiftData-Speicher der maat-Daten mit Änderungsjournal (L4, L33). `storeURL` `nil` = nur im Speicher.
///
/// Transaktionen: Jede Operation arbeitet mit einem eigenen, kurzlebigen `ModelContext`, der nur
/// innerhalb eines synchronen Abschnitts des Actors lebt (kein `await` dazwischen). Der Actor
/// serialisiert damit alle Operationen dieser Instanz. `apply` liest Folgenummer und logische Uhr
/// im selben Kontext, in dem es Datensätze, Journal und Zähler schreibt, und sichert alles mit
/// einem einzigen `save()`. Scheitert irgendein Schritt, wird der Kontext verworfen: Es bleibt
/// nichts zurück, auch kein Zustand im Speicher, und kein Zähler ist verbraucht.
public actor SwiftDataMaatStore: MaatStore, ChangeMerging {
    private let container: ModelContainer
    private let clock: any MaatClock
    private let device: String
    private var subscribers: [UUID: AsyncStream<Set<RecordKind>>.Continuation] = [:]

    public init(storeURL: URL?, clock: any MaatClock) throws {
        let container = try Self.makeContainer(storeURL: storeURL)
        try self.init(container: container, clock: clock)
    }

    public init(container: ModelContainer, clock: any MaatClock) throws {
        let device = try Self.loadOrCreateDeviceID(in: container)
        self.container = container
        self.clock = clock
        self.device = device
    }

    deinit {
        for continuation in subscribers.values {
            continuation.finish()
        }
    }

    /// Erzeugt den Container mit dem Schema dieses Speichers. `nil` = nur im Speicher, jeder
    /// Aufruf ergibt einen eigenen, unabhängigen Speicher. Sonst Datei; das übergeordnete
    /// Verzeichnis wird bei Bedarf angelegt.
    public static func makeContainer(storeURL: URL?) throws -> ModelContainer {
        let schema = Schema([StoredRecord.self, StoredChange.self, StoredMeta.self])
        let configuration: ModelConfiguration
        if let storeURL {
            do {
                try FileManager.default.createDirectory(
                    at: storeURL.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
            } catch {
                throw MaatError.persistence("Das Verzeichnis des Speichers konnte nicht angelegt werden.")
            }
            configuration = ModelConfiguration(schema: schema, url: storeURL, cloudKitDatabase: .none)
        } else {
            configuration = ModelConfiguration(
                "maat-memory-\(UUID().uuidString)",
                schema: schema,
                isStoredInMemoryOnly: true,
                cloudKitDatabase: .none
            )
        }
        do {
            return try ModelContainer(for: schema, configurations: [configuration])
        } catch {
            throw MaatError.persistence("Der Speicher konnte nicht geöffnet werden.")
        }
    }

    // MARK: - MaatStore

    public func all<R: MaatRecord>(_ type: R.Type) async throws -> [R] {
        let kind = R.kind.rawValue
        let context = Self.makeContext(container)
        let descriptor = FetchDescriptor<StoredRecord>(
            predicate: #Predicate { $0.kind == kind },
            sortBy: [SortDescriptor(\.logicalTime), SortDescriptor(\.updatedAt)]
        )
        let rows: [StoredRecord]
        do {
            rows = try context.fetch(descriptor)
        } catch {
            throw MaatError.persistence("Datensätze der Art \(kind) konnten nicht gelesen werden.")
        }
        let decoder = JSONDecoder()
        // Nicht lesbare Datensätze werden übersprungen; die übrigen bleiben verfügbar.
        return rows.compactMap { try? decoder.decode(R.self, from: $0.payload) }
    }

    public func get<R: MaatRecord>(_ type: R.Type, id: MaatID) async throws -> R? {
        let kind = R.kind.rawValue
        let context = Self.makeContext(container)
        let row: StoredRecord?
        do {
            row = try Self.fetchRecord(kind: kind, id: id.raw, in: context)
        } catch {
            throw MaatError.persistence("Ein Datensatz der Art \(kind) konnte nicht gelesen werden.")
        }
        guard let row else { return nil }
        return try? JSONDecoder().decode(R.self, from: row.payload)
    }

    public func apply(_ changes: [RecordChange]) async throws {
        guard !changes.isEmpty else { return }
        let affected = try commit(changes)
        guard !affected.isEmpty else { return }
        for continuation in subscribers.values {
            continuation.yield(affected)
        }
    }

    public func journal(after sequence: Int64) async throws -> [ChangeEntry] {
        let context = Self.makeContext(container)
        do {
            return try Self.fetchJournal(after: sequence, in: context)
        } catch {
            throw MaatError.persistence("Das Änderungsjournal konnte nicht gelesen werden.")
        }
    }

    public func changes() async -> AsyncStream<Set<RecordKind>> {
        let (stream, continuation) = AsyncStream.makeStream(
            of: Set<RecordKind>.self,
            bufferingPolicy: .unbounded
        )
        let id = UUID()
        subscribers[id] = continuation
        continuation.onTermination = { [weak self] _ in
            Task { await self?.removeSubscriber(id) }
        }
        return stream
    }

    public func deviceID() async -> String {
        device
    }

    // MARK: - ChangeMerging

    /// Zusammenführung fremder Einträge (C15) nach `JournalMerge`, in einer Transaktion wie `apply`:
    /// lokales Journal, Entscheid, Datensätze, übernommene Journaleinträge und Zähler im selben
    /// Kontext, ein einziges `save()`; scheitert ein Schritt, wird der Kontext verworfen.
    public func merge(_ remote: [ChangeEntry]) async throws -> MergeReport {
        let (report, affected) = try commitMerge(remote)
        if !affected.isEmpty {
            for continuation in subscribers.values {
                continuation.yield(affected)
            }
        }
        return report
    }

    // MARK: - Schreiben

    private func removeSubscriber(_ id: UUID) {
        subscribers[id] = nil
    }

    /// Eine Transaktion für alle Änderungen eines `apply`. Liefert die betroffenen Arten;
    /// leer, wenn keine Änderung Wirkung hatte (dann wird nichts gesichert).
    private func commit(_ changes: [RecordChange]) throws -> Set<RecordKind> {
        let context = Self.makeContext(container)
        do {
            var transaction = try WriteTransaction(context: context, deviceID: device)
            for change in changes {
                switch change {
                case .upsert(let record):
                    try transaction.upsert(record, at: clock.now())
                case .delete(let kind, let id):
                    try transaction.delete(kind: kind, id: id.raw, at: clock.now())
                }
            }
            guard !transaction.affected.isEmpty else {
                context.rollback()
                return []
            }
            try transaction.finish()
            try context.save()
            return transaction.affected
        } catch let error as MaatError {
            context.rollback()
            throw error
        } catch {
            context.rollback()
            throw MaatError.persistence("Die Änderungen konnten nicht gespeichert werden.")
        }
    }

    /// Eine Transaktion für eine Zusammenführung. Liefert den Bericht und die betroffenen Arten.
    /// Gesichert wird nur, wenn ein Eintrag übernommen wurde oder die logische Uhr vorrückt.
    private func commitMerge(_ remote: [ChangeEntry]) throws -> (MergeReport, Set<RecordKind>) {
        let context = Self.makeContext(container)
        do {
            var transaction = try WriteTransaction(context: context, deviceID: device)
            let local = try Self.fetchJournal(after: 0, in: context)
            let decision = JournalMerge.decide(
                local: local,
                remote: remote,
                localLogicalTime: transaction.currentLogicalClock
            )
            var applied = 0
            var dropped = 0
            for entry in decision.apply {
                if try transaction.adopt(entry) {
                    applied += 1
                } else {
                    dropped += 1
                }
            }
            let clockAdvanced = transaction.raiseLogicalClock(to: decision.logicalTime)
            let report = MergeReport(
                applied: applied,
                skipped: decision.skipped + dropped,
                conflicts: decision.conflicts
            )
            guard applied > 0 || clockAdvanced else {
                context.rollback()
                return (report, [])
            }
            try transaction.finish()
            try context.save()
            return (report, transaction.affected)
        } catch let error as MaatError {
            context.rollback()
            throw error
        } catch {
            context.rollback()
            throw MaatError.persistence("Die Zusammenführung konnte nicht gespeichert werden.")
        }
    }

    // MARK: - Hilfen

    static func makeContext(_ container: ModelContainer) -> ModelContext {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        return context
    }

    /// Journaleinträge nach `sequence`, aufsteigend. Einträge einer unbekannten Art (z. B. aus einer
    /// neueren Fassung) werden übersprungen.
    static func fetchJournal(after sequence: Int64, in context: ModelContext) throws -> [ChangeEntry] {
        let descriptor = FetchDescriptor<StoredChange>(
            predicate: #Predicate { $0.sequence > sequence },
            sortBy: [SortDescriptor(\.sequence)]
        )
        let rows = try context.fetch(descriptor)
        return rows.compactMap { row in
            guard let kind = RecordKind(rawValue: row.kind) else { return nil }
            return ChangeEntry(
                sequence: row.sequence,
                kind: kind,
                recordID: MaatID(row.recordID),
                isDelete: row.isDelete,
                payload: row.payload,
                changedAt: row.changedAt,
                deviceID: row.deviceID,
                logicalTime: row.logicalTime
            )
        }
    }

    static func fetchRecord(kind: String, id: UUID, in context: ModelContext) throws -> StoredRecord? {
        var descriptor = FetchDescriptor<StoredRecord>(
            predicate: #Predicate { $0.kind == kind && $0.recordID == id }
        )
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    static func fetchMeta(_ key: String, in context: ModelContext) throws -> StoredMeta? {
        var descriptor = FetchDescriptor<StoredMeta>(predicate: #Predicate { $0.key == key })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    static func setMeta(_ key: String, _ value: String, in context: ModelContext) throws {
        if let existing = try fetchMeta(key, in: context) {
            existing.value = value
        } else {
            context.insert(StoredMeta(key: key, value: value))
        }
    }

    /// Liest die Geräte-ID oder legt sie beim ersten Öffnen an; danach bleibt sie unverändert.
    private static func loadOrCreateDeviceID(in container: ModelContainer) throws -> String {
        let context = makeContext(container)
        do {
            if let existing = try fetchMeta(StoredMetaKey.deviceID, in: context), !existing.value.isEmpty {
                return existing.value
            }
            let deviceID = UUID().uuidString
            try setMeta(StoredMetaKey.deviceID, deviceID, in: context)
            try context.save()
            return deviceID
        } catch {
            context.rollback()
            throw MaatError.persistence("Die Geräte-ID konnte nicht gelesen oder angelegt werden.")
        }
    }
}

/// Sammelt die Wirkung eines `apply` in einem Kontext. Zähler werden im selben Kontext gelesen
/// und geschrieben wie Datensätze und Journal; nichts davon wird ausserhalb zwischengespeichert.
private struct WriteTransaction {
    private struct Key: Hashable {
        let kind: RecordKind
        let id: UUID
    }

    private enum FinalState {
        case stored(payload: Data, updatedAt: Date, logicalTime: Int64)
        case deleted
    }

    private let context: ModelContext
    private let deviceID: String
    private var nextSequence: Int64
    private var logicalClock: Int64
    /// Zustand vor dieser Transaktion; ein Schlüssel ohne Datensatz steht mit `nil`.
    private var originals: [Key: StoredRecord?] = [:]
    /// Ob der Datensatz an der aktuellen Stelle der Änderungsfolge besteht.
    private var present: [Key: Bool] = [:]
    private var finals: [Key: FinalState] = [:]
    private(set) var affected: Set<RecordKind> = []

    init(context: ModelContext, deviceID: String) throws {
        self.context = context
        self.deviceID = deviceID

        var lastBySequence = FetchDescriptor<StoredChange>(sortBy: [SortDescriptor(\.sequence, order: .reverse)])
        lastBySequence.fetchLimit = 1
        var lastByTime = FetchDescriptor<StoredChange>(sortBy: [SortDescriptor(\.logicalTime, order: .reverse)])
        lastByTime.fetchLimit = 1
        let journalNext = (try context.fetch(lastBySequence).first?.sequence ?? 0) + 1
        let journalClock = try context.fetch(lastByTime).first?.logicalTime ?? 0

        let storedNext = try SwiftDataMaatStore.fetchMeta(StoredMetaKey.nextSequence, in: context)
            .flatMap { Int64($0.value) } ?? 1
        let storedClock = try SwiftDataMaatStore.fetchMeta(StoredMetaKey.logicalClock, in: context)
            .flatMap { Int64($0.value) } ?? 0

        // Das Journal ist massgebend; der Zählerstand in `StoredMeta` kann nur weiter sein.
        nextSequence = max(storedNext, journalNext, 1)
        logicalClock = max(storedClock, journalClock, 0)
    }

    mutating func upsert(_ record: any MaatRecord, at changedAt: Date) throws {
        let kind = type(of: record).kind
        let key = Key(kind: kind, id: record.id.raw)
        let payload = try Self.encode(record, kind: kind)
        try loadOriginal(key)
        let (sequence, logicalTime) = advance()
        context.insert(StoredChange(
            sequence: sequence,
            kind: kind.rawValue,
            recordID: key.id,
            isDelete: false,
            payload: payload,
            changedAt: changedAt,
            deviceID: deviceID,
            logicalTime: logicalTime
        ))
        present[key] = true
        finals[key] = .stored(payload: payload, updatedAt: changedAt, logicalTime: logicalTime)
        affected.insert(kind)
    }

    mutating func delete(kind: RecordKind, id: UUID, at changedAt: Date) throws {
        let key = Key(kind: kind, id: id)
        try loadOriginal(key)
        let existedBefore = (originals[key] ?? nil) != nil
        let exists = present[key] ?? existedBefore
        // Löschen eines fehlenden Datensatzes: ohne Wirkung, ohne Journaleintrag.
        guard exists else { return }
        let (sequence, logicalTime) = advance()
        context.insert(StoredChange(
            sequence: sequence,
            kind: kind.rawValue,
            recordID: id,
            isDelete: true,
            payload: nil,
            changedAt: changedAt,
            deviceID: deviceID,
            logicalTime: logicalTime
        ))
        present[key] = false
        finals[key] = .deleted
        affected.insert(kind)
    }

    var currentLogicalClock: Int64 { logicalClock }

    /// Übernimmt einen fremden Eintrag aus `JournalMerge.Decision.apply`: Journaleintrag mit
    /// ursprünglicher `deviceID`, `logicalTime`, `changedAt` und Nutzlast und neuer Folgenummer;
    /// die logische Uhr bleibt. `false`, wenn ein Upsert keine lesbare Nutzlast hat (übersprungen,
    /// ohne Journaleintrag). Eine Löschung eines fehlenden Datensatzes wird nur ins Journal geschrieben.
    mutating func adopt(_ entry: ChangeEntry) throws -> Bool {
        // `JournalMerge.decide` lässt gerätegebundene Arten nie durch; zweite Sperre nach Art.
        guard !JournalMerge.deviceLocalKinds.contains(entry.kind) else { return false }
        let key = Key(kind: entry.kind, id: entry.recordID.raw)
        try loadOriginal(key)
        let original = originals[key] ?? nil
        if entry.isDelete {
            if present[key] ?? (original != nil) {
                present[key] = false
                finals[key] = .deleted
            }
        } else {
            let localPayload: Data?
            switch finals[key] {
            case .stored(let payload, _, _): localPayload = payload
            case .deleted: localPayload = nil
            case nil: localPayload = original?.payload
            }
            guard let payload = JournalMerge.storedPayload(for: entry, localPayload: localPayload) else {
                return false
            }
            present[key] = true
            finals[key] = .stored(payload: payload, updatedAt: entry.changedAt, logicalTime: entry.logicalTime)
        }
        let sequence = nextSequence
        nextSequence += 1
        context.insert(StoredChange(
            sequence: sequence,
            kind: entry.kind.rawValue,
            recordID: key.id,
            isDelete: entry.isDelete,
            payload: entry.payload,
            changedAt: entry.changedAt,
            deviceID: entry.deviceID,
            logicalTime: entry.logicalTime
        ))
        affected.insert(entry.kind)
        return true
    }

    /// Hebt die logische Uhr auf `time`, nie zurück. `true`, wenn sie vorrückt.
    mutating func raiseLogicalClock(to time: Int64) -> Bool {
        guard time > logicalClock else { return false }
        logicalClock = time
        return true
    }

    /// Überträgt den Endzustand jedes berührten Datensatzes und die Zähler in den Kontext.
    func finish() throws {
        for (key, state) in finals {
            let original = originals[key] ?? nil
            switch state {
            case .stored(let payload, let updatedAt, let logicalTime):
                if let original {
                    original.payload = payload
                    original.updatedAt = updatedAt
                    original.logicalTime = logicalTime
                } else {
                    context.insert(StoredRecord(
                        kind: key.kind.rawValue,
                        recordID: key.id,
                        payload: payload,
                        updatedAt: updatedAt,
                        logicalTime: logicalTime
                    ))
                }
            case .deleted:
                if let original {
                    context.delete(original)
                }
            }
        }
        try SwiftDataMaatStore.setMeta(StoredMetaKey.nextSequence, String(nextSequence), in: context)
        try SwiftDataMaatStore.setMeta(StoredMetaKey.logicalClock, String(logicalClock), in: context)
    }

    private mutating func loadOriginal(_ key: Key) throws {
        guard !originals.keys.contains(key) else { return }
        let row = try SwiftDataMaatStore.fetchRecord(kind: key.kind.rawValue, id: key.id, in: context)
        originals[key] = .some(row)
    }

    private mutating func advance() -> (sequence: Int64, logicalTime: Int64) {
        let sequence = nextSequence
        nextSequence += 1
        logicalClock += 1
        return (sequence, logicalClock)
    }

    /// Projektweite Kodierung: `JSONEncoder` mit Standardstrategien und sortierten Schlüsseln.
    private static func encode(_ record: any MaatRecord, kind: RecordKind) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        do {
            return try encoder.encode(record)
        } catch {
            throw MaatError.persistence("Ein Datensatz der Art \(kind.rawValue) konnte nicht kodiert werden.")
        }
    }
}
