import Foundation

/// Löst das aktuelle Vorkommen einer Serie auf, ohne zu speichern.
///
/// `nil` heisst: die Serie ruht (Umfang 2.5): Datensatz fehlt, ist nicht verknüpft (`unavailable`,
/// `ambiguous`, `deleted`) oder die Erinnerung ist nicht auflösbar.
struct SeriesCurrentResolver: Sendable {
    let reader: ReadOnlyAppleData
    let registry: ItemRegistry
    let store: SeriesStoreAccess

    func resolve(_ recordID: MaatID?) async throws -> (record: ItemRecord, reminder: AppleReminder)? {
        guard let recordID,
              let record = try await store.get(ItemRecord.self, id: recordID),
              record.ref.entity == .reminder,
              record.state == .linked
        else { return nil }
        do {
            let key = try await registry.key(for: .record(recordID))
            guard let reminder = try await reader.reminder(for: key) else { return nil }
            return (record, reminder)
        } catch {
            return nil
        }
    }
}

/// «Nach Kalender» (Umfang 2.2): folgt der nativen Serie. Hat nur lesenden Apple-Zugang und kann
/// daher nie eine Erinnerung anlegen, ändern oder löschen.
struct CalendarSeriesFollower: Sendable {
    let reader: ReadOnlyAppleData
    let resolver: SeriesCurrentResolver
    let store: SeriesStoreAccess
    let clock: any MaatClock
    let ids: any IDGenerating

    /// `true`, wenn maat-Daten geschrieben wurden.
    func maintain(_ series: RecurringSeries, rule: RecurrenceRule, open: [AppleReminder]) async throws -> Bool {
        guard let current = try await resolver.resolve(series.currentItemID) else { return false }
        let records = try await store.all(ItemRecord.self)
        let claimed = SeriesOccurrence.claimedLocalIDs(records)

        if current.reminder.isCompleted {
            // Erste Form: ein neues Objekt trägt das nächste Vorkommen.
            guard let next = nextOccurrence(after: series.currentDue ?? current.reminder.due,
                                            like: current.reminder, rule: rule, open: open, claimed: claimed)
            else { return false }
            try await roll(series, from: current.record, to: next, previousChange: nil)
            return true
        }

        guard NativeSeriesRollPolicy.treatsOpenOccurrenceAsRolledOn(
            openDue: current.reminder.due,
            currentDue: series.currentDue
        ) else { return false }

        // Zweite Form: dasselbe Objekt ist weitergerückt. Kein anderer Datensatz darf es tragen.
        let othersClaim = records.contains { record in
            guard record.id != current.record.id, record.ref.entity == .reminder else { return false }
            if case .deleted = record.state { return false }
            return record.ref.localID == current.reminder.key.localID
        }
        guard !othersClaim else { return false }

        let copy: AppleReminder?
        do {
            copy = try await completedCopy(of: current.reminder, claimed: claimed)
        } catch {
            return false
        }
        var previous = current.record
        if let copy {
            previous.ref = copy.key
            previous.lastKnown = SeriesOccurrence.fingerprint(copy)
        } else {
            previous.state = .deleted(at: clock.now())
        }
        try await roll(series, from: current.record, to: current.reminder, previousChange: previous)
        return true
    }

    /// Offene Erinnerung ohne Datensatz in derselben Liste mit gleichem Titel und gleicher Regel und
    /// der frühesten Fälligkeit nach `currentDue`; bei Gleichstand die frühere im gelesenen Bestand.
    private func nextOccurrence(
        after currentDue: DueDate?,
        like previous: AppleReminder,
        rule: RecurrenceRule,
        open: [AppleReminder],
        claimed: Set<String>
    ) -> AppleReminder? {
        var best: AppleReminder?
        for candidate in open {
            guard !candidate.isCompleted,
                  candidate.key.entity == .reminder,
                  candidate.key.calendarID == previous.key.calendarID,
                  candidate.key.localID != previous.key.localID,
                  candidate.title == previous.title,
                  let candidateRule = candidate.recurrence,
                  NativeSeriesRollPolicy.sameRule(candidateRule, rule),
                  !claimed.contains(candidate.key.localID)
            else { continue }
            if let currentDue {
                guard let due = candidate.due, due.date > currentDue.date else { continue }
            }
            guard let chosen = best else {
                best = candidate
                continue
            }
            if Self.dueOrder(candidate.due, chosen.due) {
                best = candidate
            }
        }
        return best
    }

    /// Strikt früher; ohne Fälligkeit zuletzt.
    private static func dueOrder(_ lhs: DueDate?, _ rhs: DueDate?) -> Bool {
        switch (lhs, rhs) {
        case let (left?, right?): left.date < right.date
        case (.some, nil): true
        default: false
        }
    }

    /// Erledigte Kopie ohne Datensatz mit gleichem Titel in derselben Liste; bei mehreren die mit dem
    /// spätesten Erledigungsdatum, bei Gleichstand die erste im gelesenen Bestand (Festlegung c).
    private func completedCopy(of reminder: AppleReminder, claimed: Set<String>) async throws -> AppleReminder? {
        let listID = reminder.key.calendarID
        let completed = try await reader.reminders(
            ReminderQuery(calendarIDs: [listID], includeIncomplete: false, completedSince: .distantPast)
        )
        var best: AppleReminder?
        for candidate in completed {
            guard candidate.isCompleted,
                  candidate.key.calendarID == listID,
                  candidate.key.localID != reminder.key.localID,
                  candidate.title == reminder.title,
                  !claimed.contains(candidate.key.localID)
            else { continue }
            guard let chosen = best else {
                best = candidate
                continue
            }
            if (candidate.completionDate ?? .distantPast) > (chosen.completionDate ?? .distantPast) {
                best = candidate
            }
        }
        return best
    }

    /// Ein `apply`: neuer Datensatz mit Übernahme, geänderter Vorgänger (zweite Form), Serie.
    private func roll(
        _ series: RecurringSeries,
        from predecessor: ItemRecord,
        to reminder: AppleReminder,
        previousChange: ItemRecord?
    ) async throws {
        let now = clock.now()
        var changes: [RecordChange] = []
        if let previousChange {
            changes.append(.upsert(previousChange))
        }
        let record = SeriesOccurrence.newRecord(for: reminder, seriesID: series.id, ids: ids, now: now)
        changes.append(.upsert(record))
        changes += try await SeriesOccurrence.carryOver(from: predecessor.id, to: record.id, store: store, ids: ids)
        var updated = series
        updated.currentItemID = record.id
        updated.currentDue = reminder.due
        if let rule = reminder.recurrence {
            updated.recurrence = .calendar(rule)
        }
        changes.append(.upsert(updated))
        try await store.apply(changes)
    }
}
