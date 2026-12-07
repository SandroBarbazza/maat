import Foundation

/// Lesende Sicht auf den Apple-Bestand für die Serienpflege. Jeder schreibende Aufruf wird
/// abgelehnt, ohne den Port zu erreichen: «nach Kalender» und die Auflösung über die Registry
/// arbeiten nur hiermit und können so nie in Apple schreiben.
struct ReadOnlyAppleData: AppleDataPort {
    private let base: any AppleDataPort

    init(_ base: any AppleDataPort) {
        self.base = base
    }

    func accessState(for entity: AppleEntity) async -> AccessState {
        await base.accessState(for: entity)
    }

    func requestAccess(for entity: AppleEntity) async throws -> AccessState {
        await base.accessState(for: entity)
    }

    func calendars(for entity: AppleEntity) async throws -> [AppleCalendar] {
        try await base.calendars(for: entity)
    }

    func defaultCalendarID(for entity: AppleEntity) async throws -> String? {
        try await base.defaultCalendarID(for: entity)
    }

    func events(in interval: DateInterval, calendarIDs: Set<String>?) async throws -> [AppleEvent] {
        try await base.events(in: interval, calendarIDs: calendarIDs)
    }

    func reminders(_ query: ReminderQuery) async throws -> [AppleReminder] {
        try await base.reminders(query)
    }

    func event(for key: AppleItemKey) async throws -> AppleEvent? {
        try await base.event(for: key)
    }

    func reminder(for key: AppleItemKey) async throws -> AppleReminder? {
        try await base.reminder(for: key)
    }

    func keys(withExternalID externalID: String, entity: AppleEntity) async throws -> [AppleItemKey] {
        try await base.keys(withExternalID: externalID, entity: entity)
    }

    func createEvent(_ draft: EventDraft) async throws -> AppleEvent {
        throw Self.refused
    }

    func updateEvent(_ key: AppleItemKey, patch: EventPatch, span: SeriesSpan) async throws -> AppleEvent {
        throw Self.refused
    }

    func deleteEvent(_ key: AppleItemKey, span: SeriesSpan) async throws {
        throw Self.refused
    }

    func createReminder(_ draft: ReminderDraft) async throws -> AppleReminder {
        throw Self.refused
    }

    func updateReminder(_ key: AppleItemKey, patch: ReminderPatch) async throws -> AppleReminder {
        throw Self.refused
    }

    func deleteReminder(_ key: AppleItemKey) async throws {
        throw Self.refused
    }

    func changes() async -> AsyncStream<Void> {
        await base.changes()
    }

    private static let refused = MaatError.invalidInput("Die Serienpflege liest hier nur.")
}

/// Einziger schreibender Apple-Zugang der Serienpflege: das Anlegen einer Folgeerinnerung
/// «ab Erledigung».
struct FollowUpReminderCreator: Sendable {
    private let apple: any AppleDataPort

    init(_ apple: any AppleDataPort) {
        self.apple = apple
    }

    func create(_ draft: ReminderDraft) async throws -> AppleReminder {
        try await apple.createReminder(draft)
    }
}

/// Ein Fehler des Speichers während der Serienpflege; wird als `MaatError.persistence` gemeldet.
struct SeriesStoreFailure: Error {
    let error: MaatError
}

/// Speicherzugang der Serienpflege: jeder Fehler wird zu `SeriesStoreFailure`, damit er sich von
/// Lesefehlern des Apple-Bestands (Serie ruht) unterscheidet.
struct SeriesStoreAccess: Sendable {
    let store: any MaatStore

    func all<R: MaatRecord>(_ type: R.Type) async throws -> [R] {
        do {
            return try await store.all(type)
        } catch {
            throw Self.failure(error)
        }
    }

    func get<R: MaatRecord>(_ type: R.Type, id: MaatID) async throws -> R? {
        do {
            return try await store.get(type, id: id)
        } catch {
            throw Self.failure(error)
        }
    }

    func apply(_ changes: [RecordChange]) async throws {
        do {
            try await store.apply(changes)
        } catch {
            throw Self.failure(error)
        }
    }

    static func failure(_ error: any Error) -> SeriesStoreFailure {
        if let failure = error as? SeriesStoreFailure {
            return failure
        }
        if let maatError = error as? MaatError, case .persistence = maatError {
            return SeriesStoreFailure(error: maatError)
        }
        return SeriesStoreFailure(error: .persistence("Serienpflege: Speichern fehlgeschlagen."))
    }
}

/// Regel für native Serien, deren aktuelles Vorkommen offen ist (Umfang 2.2, zweite Form).
///
/// Koordinator-Festlegung e: Auch eine in Apple Erinnerungen verschobene, nicht erledigte Fälligkeit
/// gilt als weitergerückt, wie der WP-Vertrag es schreibt. Die Frage liegt beim Auftraggeber; eine
/// Einengung erfolgt nur hier.
enum NativeSeriesRollPolicy {
    static func treatsOpenOccurrenceAsRolledOn(openDue: DueDate?, currentDue: DueDate?) -> Bool {
        guard let openDue, let currentDue else { return false }
        return openDue.date > currentDue.date
    }

    /// Gleiche Regel wie die Serie: Häufigkeit und Intervall gleich, Wochentage gleich oder auf einer
    /// Seite offen. Die Restanzahl und das Ende zählen nicht, weil Apple sie beim Weiterrücken nachführt.
    static func sameRule(_ lhs: RecurrenceRule, _ rhs: RecurrenceRule) -> Bool {
        guard lhs.frequency == rhs.frequency, lhs.interval == rhs.interval else { return false }
        guard let left = lhs.weekdays, let right = rhs.weekdays else { return true }
        return Set(left) == Set(right)
    }
}

/// Bausteine für das neue Vorkommen einer Serie.
enum SeriesOccurrence {
    static func fingerprint(_ reminder: AppleReminder) -> ItemFingerprint {
        AppleEntry.reminder(reminder).fingerprint
    }

    /// Lokale Kennungen der Erinnerungen, die ein nicht gelöschter Datensatz trägt.
    static func claimedLocalIDs(_ records: [ItemRecord]) -> Set<String> {
        var claimed = Set<String>()
        for record in records where record.ref.entity == .reminder {
            if case .deleted = record.state { continue }
            claimed.insert(record.ref.localID)
        }
        return claimed
    }

    /// Neuer Datensatz für ein Vorkommen; nur `seriesID` wird gesetzt (Festlegung b).
    static func newRecord(
        for reminder: AppleReminder,
        seriesID: MaatID,
        ids: any IDGenerating,
        now: Date
    ) -> ItemRecord {
        ItemRecord(
            id: ids.next(),
            ref: reminder.key,
            state: .linked,
            lastKnown: fingerprint(reminder),
            isWorkBlock: false,
            isDeadline: false,
            seriesID: seriesID,
            createdAt: now
        )
    }

    /// Kopien der Bereichszuordnungen und genau eine Schätzung des Vorgängers für den neuen Datensatz
    /// (Umfang 2.4; Festlegung a: der Vorgänger behält seine eigenen).
    static func carryOver(
        from predecessorID: MaatID,
        to newID: MaatID,
        store: SeriesStoreAccess,
        ids: any IDGenerating
    ) async throws -> [RecordChange] {
        var changes: [RecordChange] = []
        var areas = Set<MaatID>()
        for assignment in try await store.all(AreaAssignment.self) where assignment.itemID == predecessorID {
            guard areas.insert(assignment.areaID).inserted else { continue }
            changes.append(.upsert(AreaAssignment(id: ids.next(), areaID: assignment.areaID, itemID: newID)))
        }
        if let estimate = try await store.all(Estimate.self).first(where: { $0.itemID == predecessorID }) {
            changes.append(.upsert(Estimate(id: ids.next(), itemID: newID, totalMinutes: estimate.totalMinutes)))
        }
        return changes
    }
}
