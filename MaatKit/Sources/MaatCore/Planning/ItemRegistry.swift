import Foundation

/// Verbindet Plan-Einträge mit maat-Datensätzen und aktuellen Apple-Referenzen.
///
/// - `ensureRecord(.apple(key))` liefert den vorhandenen Datensatz des Eintrags (Suche wie
///   `record(for:)`) oder legt genau einen an; das Anlegen läuft prozessweit nacheinander.
///   `.record(id)` liefert den vorhandenen Datensatz, unbekannt: `notFound`.
/// - `key(for:)` löst selbst auf (Regeln wie der Abgleich, ohne zu speichern): verknüpft → aktueller
///   Schlüssel; Zugriff fehlt oder Kalender nicht verfügbar → `unavailable`; mehrdeutig →
///   `ambiguous`; gespeichert gelöscht oder unbekannt → `notFound`; ohne Treffer bei verfügbarem
///   Kalender → `unavailable` (die Registry bestätigt nie eine Löschung, E15).
/// - `record(for:)` sucht nach lokaler Kennung (bei Serieninstanz mit Vorkommensdatum), dann nach
///   externer Kennung in derselben Quelle; gelöschte Datensätze zählen nicht.
public struct ItemRegistry: Sendable {
    private let apple: any AppleDataPort
    private let store: any MaatStore
    private let clock: any MaatClock
    private let ids: any IDGenerating

    /// Serialisiert das Anlegen über alle Registries des Prozesses.
    private static let creationGate = AsyncSerialGate()

    public init(apple: any AppleDataPort, store: any MaatStore, clock: any MaatClock, ids: any IDGenerating) {
        self.apple = apple
        self.store = store
        self.clock = clock
        self.ids = ids
    }

    /// Legt bei Bedarf an (L11).
    public func ensureRecord(for id: PlanItemID) async throws -> ItemRecord {
        switch id {
        case .record(let recordID):
            guard let record = try await store.get(ItemRecord.self, id: recordID) else {
                throw MaatError.notFound("Datensatz \(recordID)")
            }
            return record
        case .apple(let key):
            let registry = self
            return try await Self.creationGate.run {
                try await registry.findOrCreate(key)
            }
        }
    }

    /// Aufgelöste, aktuelle Referenz.
    public func key(for id: PlanItemID) async throws -> AppleItemKey {
        switch id {
        case .apple(let key):
            // Kein Ausweichen über die externe Kennung: der Schlüssel löst lokal auf oder nicht.
            let available = try await availableCalendarIDs(for: key.entity)
            guard available.contains(key.calendarID) else {
                throw MaatError.unavailable("Kalender \(key.calendarID) ist nicht verfügbar")
            }
            let entry: AppleEntry?
            do {
                entry = try await lookupEntry(key, apple: apple)
            } catch MaatError.accessDenied(let entity) {
                throw MaatError.unavailable("Kein Zugriff auf \(entity.rawValue)")
            }
            guard let entry, entry.entity == key.entity else {
                throw MaatError.notFound("Apple-Eintrag \(key.localID)")
            }
            return LinkResolver.updatedRef(key, to: entry)
        case .record(let recordID):
            guard let record = try await store.get(ItemRecord.self, id: recordID) else {
                throw MaatError.notFound("Datensatz \(recordID)")
            }
            if case .deleted = record.state {
                throw MaatError.notFound("Datensatz \(recordID) ist gelöscht")
            }
            let records = try await store.all(ItemRecord.self)
            let resolution: LinkResolution
            do {
                resolution = try await resolve(record, among: records)
            } catch MaatError.accessDenied(let deniedEntity) {
                throw MaatError.unavailable("Kein Zugriff auf \(deniedEntity.rawValue)")
            }
            switch resolution {
            case .linked(let entry):
                return LinkResolver.updatedRef(record.ref, to: entry)
            case .ambiguous:
                throw MaatError.ambiguous("Verknüpfung von \(recordID) ist mehrdeutig")
            case .unavailable:
                throw MaatError.unavailable("Quelle von \(recordID) ist nicht verfügbar")
            case .deleted:
                // E15: Die Registry bestätigt nie eine Löschung; erst ein bestätigendes Laden setzt sie.
                throw MaatError.unavailable("Apple-Eintrag von \(recordID) ist nicht auffindbar")
            }
        }
    }

    public func record(for key: AppleItemKey) async throws -> ItemRecord? {
        let records = try await store.all(ItemRecord.self)
        return try await findRecord(for: key, in: records)
    }

    // MARK: Intern

    private func findOrCreate(_ key: AppleItemKey) async throws -> ItemRecord {
        let records = try await store.all(ItemRecord.self)
        if let existing = try await findRecord(for: key, in: records) {
            return existing
        }
        guard let entry = try await lookupEntry(key, apple: apple), entry.entity == key.entity else {
            throw MaatError.notFound("Apple-Eintrag \(key.localID)")
        }
        let ref = LinkResolver.updatedRef(key, to: entry)
        if ref != key, let existing = try await findRecord(for: ref, in: records) {
            return existing
        }
        let record = ItemRecord(
            id: ids.next(),
            ref: ref,
            state: .linked,
            lastKnown: entry.fingerprint,
            isWorkBlock: false,
            isDeadline: false,
            createdAt: clock.now()
        )
        try await store.apply([.upsert(record)])
        return record
    }

    /// Ohne Vollzugriff `unavailable`; sonst die Kennungen der verfügbaren Kalender.
    private func availableCalendarIDs(for entity: AppleEntity) async throws -> Set<String> {
        guard await apple.accessState(for: entity) == .fullAccess else {
            throw MaatError.unavailable("Kein Zugriff auf \(entity.rawValue)")
        }
        do {
            return Set(try await apple.calendars(for: entity).map(\.id))
        } catch MaatError.accessDenied(let deniedEntity) {
            throw MaatError.unavailable("Kein Zugriff auf \(deniedEntity.rawValue)")
        }
    }

    /// Löst einen Datensatz nach denselben Regeln wie der Abgleich auf, ohne zu speichern: lokaler
    /// Treffer; externe Suche ohne Einträge, die ein anderer aktiver Datensatz lokal trägt;
    /// `deleted` nur, wenn der Kalender auch nach der letzten Suche verfügbar ist.
    private func resolve(_ record: ItemRecord, among records: [ItemRecord]) async throws -> LinkResolution {
        let entity = record.ref.entity
        let available = try await availableCalendarIDs(for: entity)
        let resolver = LinkResolver(apple: apple, availableCalendarIDs: available)
        let others = Self.activeRecords(records, entity: entity).filter { $0.id != record.id }
        var resolution = try await resolver.resolve(record.ref) { candidate in
            for other in others where other.ref.localID == candidate.key.localID {
                if let hit = try await resolver.localHit(other.ref), hit.identity == candidate.identity {
                    return true
                }
            }
            return false
        }
        if resolution == .deleted {
            let availableAfter = try await availableCalendarIDs(for: entity)
            if !availableAfter.contains(record.ref.calendarID) {
                resolution = .unavailable
            }
        }
        return resolution
    }

    /// Lokale Kennung, dann externe Kennung in derselben Quelle; nie über Quellen hinweg, nie
    /// gelöschte Datensätze. Ein Datensatz zählt über die externe Kennung nur, wenn die Auflösung
    /// seiner eigenen Referenz genau auf den Eintrag dieses Schlüssels führt.
    private func findRecord(for key: AppleItemKey, in records: [ItemRecord]) async throws -> ItemRecord? {
        let occurrence = Self.occurrence(of: key)
        let active = Self.activeRecords(records, entity: key.entity)

        if let local = active.first(where: { $0.ref.localID == key.localID && Self.occurrence(of: $0.ref) == occurrence }) {
            return local
        }

        guard let externalID = key.externalID, !externalID.isEmpty else { return nil }
        let target = EntryIdentity(key)
        for record in active where record.ref.externalID == externalID
            && record.ref.sourceID == key.sourceID
            && Self.occurrence(of: record.ref) == occurrence {
            if case .linked(let entry) = try await resolve(record, among: records), entry.identity == target {
                return record
            }
        }
        return nil
    }

    private static func activeRecords(_ records: [ItemRecord], entity: AppleEntity) -> [ItemRecord] {
        records
            .filter { record in
                if case .deleted = record.state { return false }
                return record.ref.entity == entity
            }
            .sorted { lhs, rhs in
                if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
                return lhs.id.description < rhs.id.description
            }
    }

    private static func occurrence(of key: AppleItemKey) -> Date? {
        key.entity == .event ? key.occurrenceDate : nil
    }
}
