import Foundation
import MaatCore

/// In-Memory-Umsetzung von `MaatStore` mit Änderungsjournal.
///
/// - Datensätze liegen als JSON vor (`JSONEncoder` mit Vorgabestrategien und `.sortedKeys`) und werden
///   beim Lesen mit einem einfachen `JSONDecoder()` dekodiert; `all` liefert sie in Anlegereihenfolge.
/// - `apply` ist atomar: Scheitert eine Änderung, bleiben Datensätze und Journal unverändert, keine
///   Folgenummer wird verbraucht und nichts wird gemeldet.
/// - Je wirksamer Änderung ein `ChangeEntry`: `sequence` ab 1 lückenlos, `logicalTime` streng steigend,
///   `changedAt = clock.now()`, Löscheinträge ohne Nutzlast. Löschen eines fehlenden Datensatzes ist
///   ohne Wirkung und ohne Journaleintrag.
public actor InMemoryMaatStore: MaatStore, ChangeMerging {
    private struct Table: Sendable {
        var order: [MaatID] = []
        var payloads: [MaatID: Data] = [:]
    }

    private let storedDeviceID: String
    private let clock: any MaatClock

    private var tables: [RecordKind: Table] = [:]
    private var entries: [ChangeEntry] = []
    private var lastSequence: Int64 = 0
    private var lastLogicalTime: Int64 = 0
    private var pendingApplyError: String?

    private var subscribers: [Int: AsyncStream<Set<RecordKind>>.Continuation] = [:]
    private var subscriberCounter = 0

    public init(deviceID: String, clock: any MaatClock) {
        self.storedDeviceID = deviceID
        self.clock = clock
    }

    /// Das nächste `apply` wirft `persistence`; `nil` hebt einen ausstehenden Fehler auf.
    public func setNextApplyError(_ message: String?) {
        pendingApplyError = message
    }

    public func all<R: MaatRecord>(_ type: R.Type) async throws -> [R] {
        guard let table = tables[R.kind] else { return [] }
        let decoder = JSONDecoder()
        var records: [R] = []
        for id in table.order {
            guard let payload = table.payloads[id] else { continue }
            records.append(try Self.decode(type, from: payload, decoder: decoder))
        }
        return records
    }

    public func get<R: MaatRecord>(_ type: R.Type, id: MaatID) async throws -> R? {
        guard let payload = tables[R.kind]?.payloads[id] else { return nil }
        return try Self.decode(type, from: payload, decoder: JSONDecoder())
    }

    public func apply(_ changes: [RecordChange]) async throws {
        if let message = pendingApplyError {
            pendingApplyError = nil
            throw MaatError.persistence(message)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let now = clock.now()

        var staged = tables
        var newEntries: [ChangeEntry] = []
        var sequence = lastSequence
        var logicalTime = lastLogicalTime
        var kinds = Set<RecordKind>()

        for change in changes {
            switch change {
            case .upsert(let record):
                let kind = type(of: record).kind
                let id = record.id
                let payload: Data
                do {
                    payload = try encoder.encode(record)
                } catch {
                    throw MaatError.persistence("Datensatz \(kind.rawValue) \(id) lässt sich nicht kodieren.")
                }
                var table = staged[kind] ?? Table()
                if table.payloads[id] == nil {
                    table.order.append(id)
                }
                table.payloads[id] = payload
                staged[kind] = table
                sequence += 1
                logicalTime += 1
                newEntries.append(ChangeEntry(
                    sequence: sequence,
                    kind: kind,
                    recordID: id,
                    isDelete: false,
                    payload: payload,
                    changedAt: now,
                    deviceID: storedDeviceID,
                    logicalTime: logicalTime
                ))
                kinds.insert(kind)
            case .delete(let kind, let id):
                guard var table = staged[kind], table.payloads[id] != nil else { continue }
                table.payloads[id] = nil
                table.order.removeAll { $0 == id }
                staged[kind] = table
                sequence += 1
                logicalTime += 1
                newEntries.append(ChangeEntry(
                    sequence: sequence,
                    kind: kind,
                    recordID: id,
                    isDelete: true,
                    payload: nil,
                    changedAt: now,
                    deviceID: storedDeviceID,
                    logicalTime: logicalTime
                ))
                kinds.insert(kind)
            }
        }

        guard !newEntries.isEmpty else { return }
        tables = staged
        entries.append(contentsOf: newEntries)
        lastSequence = sequence
        lastLogicalTime = logicalTime
        for continuation in subscribers.values {
            continuation.yield(kinds)
        }
    }

    /// Zusammenführung fremder Einträge (C15) nach `JournalMerge`, atomar wie `apply`: Ein mit
    /// `setNextApplyError` gesetzter Fehler lässt auch `merge` scheitern, ohne dass sich Datensätze,
    /// Journal oder logische Uhr ändern. Übernommene Einträge behalten `deviceID`, `logicalTime`,
    /// `changedAt` und Nutzlast und erhalten neue Folgenummern; Upserts ohne lesbare Nutzlast werden
    /// übersprungen und gezählt. Die logische Uhr rückt auf `Decision.logicalTime` vor.
    public func merge(_ remote: [ChangeEntry]) async throws -> MergeReport {
        if let message = pendingApplyError {
            pendingApplyError = nil
            throw MaatError.persistence(message)
        }
        let decision = JournalMerge.decide(local: entries, remote: remote, localLogicalTime: lastLogicalTime)

        var staged = tables
        var newEntries: [ChangeEntry] = []
        var sequence = lastSequence
        var dropped = 0
        var kinds = Set<RecordKind>()

        for entry in decision.apply {
            // `JournalMerge.decide` lässt gerätegebundene Arten nie durch; zweite Sperre nach Art.
            guard !JournalMerge.deviceLocalKinds.contains(entry.kind) else {
                dropped += 1
                continue
            }
            let id = entry.recordID
            var table = staged[entry.kind] ?? Table()
            if entry.isDelete {
                if table.payloads[id] != nil {
                    table.payloads[id] = nil
                    table.order.removeAll { $0 == id }
                }
            } else {
                guard let payload = JournalMerge.storedPayload(for: entry, localPayload: table.payloads[id]) else {
                    dropped += 1
                    continue
                }
                if table.payloads[id] == nil {
                    table.order.append(id)
                }
                table.payloads[id] = payload
            }
            staged[entry.kind] = table
            sequence += 1
            var adopted = entry
            adopted.sequence = sequence
            newEntries.append(adopted)
            kinds.insert(entry.kind)
        }

        tables = staged
        entries.append(contentsOf: newEntries)
        lastSequence = sequence
        lastLogicalTime = max(lastLogicalTime, decision.logicalTime)
        if !newEntries.isEmpty {
            for continuation in subscribers.values {
                continuation.yield(kinds)
            }
        }
        return MergeReport(
            applied: newEntries.count,
            skipped: decision.skipped + dropped,
            conflicts: decision.conflicts
        )
    }

    public func journal(after sequence: Int64) async throws -> [ChangeEntry] {
        entries.filter { $0.sequence > sequence }
    }

    /// Jeder Aufruf liefert einen eigenen Strom; je wirksamem `apply` ein Element mit den betroffenen Arten.
    public func changes() async -> AsyncStream<Set<RecordKind>> {
        let (stream, continuation) = AsyncStream<Set<RecordKind>>.makeStream(bufferingPolicy: .unbounded)
        subscriberCounter += 1
        let id = subscriberCounter
        subscribers[id] = continuation
        continuation.onTermination = { [weak self] _ in
            Task { await self?.removeSubscriber(id) }
        }
        return stream
    }

    public func deviceID() async -> String {
        storedDeviceID
    }

    private func removeSubscriber(_ id: Int) {
        subscribers[id] = nil
    }

    private static func decode<R: MaatRecord>(_ type: R.Type, from payload: Data, decoder: JSONDecoder) throws -> R {
        do {
            return try decoder.decode(type, from: payload)
        } catch {
            throw MaatError.persistence("Datensatz \(R.kind.rawValue) lässt sich nicht lesen.")
        }
    }
}
