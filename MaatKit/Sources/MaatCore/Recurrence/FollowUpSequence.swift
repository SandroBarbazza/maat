import Foundation

/// «Ab Erledigung» (Umfang 2.3) als wiederaufnehmbare Folge, deren Schritte zuerst prüfen, ob sie
/// schon geschehen sind:
///
/// 1. Absicht gespeichert (`pendingFollowUp`), solange keine steht.
/// 2. Erinnerung vorhanden: eine offene Erinnerung ohne Datensatz in der Liste mit Titel und
///    Fälligkeit der Absicht wird übernommen, sonst genau eine angelegt.
/// 3. In einem `apply`: neuer Datensatz, Übernahme, `currentItemID`, `currentDue`, Absicht gelöscht.
///
/// Nach dem dritten Schritt ist der Vorgänger nicht mehr das aktuelle Vorkommen; erneutes Öffnen
/// oder Abhaken des Vorgängers löst nichts mehr aus.
struct FollowUpSequence: Sendable {
    let resolver: SeriesCurrentResolver
    let creator: FollowUpReminderCreator
    let store: SeriesStoreAccess
    let clock: any MaatClock
    let ids: any IDGenerating

    /// `true`, wenn Apple- oder maat-Daten geschrieben wurden. Fehler beim Anlegen in Apple verlassen
    /// die Funktion nie; Fehler des Speichers als `SeriesStoreFailure`.
    func maintain(_ series: RecurringSeries, interval: RecurrenceInterval, open: [AppleReminder]) async throws -> Bool {
        if let pending = series.pendingFollowUp {
            guard let predecessor = try await resolver.resolve(pending.predecessorItemID) else { return false }
            return try await complete(series, pending: pending, predecessor: predecessor, open: open)
        }

        guard let current = try await resolver.resolve(series.currentItemID),
              current.reminder.isCompleted
        else { return false }

        let completion = current.reminder.completionDate ?? clock.now()
        let calendar = clock.calendar
        let previous = current.reminder.due
            ?? series.currentDue
            ?? DueDate(date: calendar.startOfDay(for: completion), hasTime: false)
        let due = RecurrenceMath.nextDue(
            afterCompletion: completion,
            previous: previous,
            interval: interval,
            calendar: calendar
        )
        let pending = PendingFollowUp(
            predecessorItemID: current.record.id,
            due: due,
            title: current.reminder.title,
            listID: current.reminder.key.calendarID,
            plannedAt: clock.now()
        )
        var intended = series
        intended.pendingFollowUp = pending
        try await store.apply([.upsert(intended)])
        _ = try await complete(intended, pending: pending, predecessor: current, open: open)
        return true
    }

    /// Schritte 2 und 3 bei gespeicherter Absicht.
    private func complete(
        _ series: RecurringSeries,
        pending: PendingFollowUp,
        predecessor: (record: ItemRecord, reminder: AppleReminder),
        open: [AppleReminder]
    ) async throws -> Bool {
        let claimed = SeriesOccurrence.claimedLocalIDs(try await store.all(ItemRecord.self))
        let followUp: AppleReminder
        if let existing = open.first(where: { reminder in
            !reminder.isCompleted
                && reminder.key.calendarID == pending.listID
                && reminder.title == pending.title
                && reminder.due == pending.due
                && reminder.key.localID != predecessor.reminder.key.localID
                && !claimed.contains(reminder.key.localID)
        }) {
            followUp = existing
        } else {
            let draft = ReminderDraft(
                calendarID: pending.listID,
                title: pending.title,
                due: pending.due,
                priority: predecessor.reminder.priority,
                notes: predecessor.reminder.notes,
                recurrence: nil
            )
            do {
                followUp = try await creator.create(draft)
            } catch {
                // Umfang 2.6: die Absicht bleibt, der nächste Lauf versucht es erneut.
                return false
            }
        }

        let now = clock.now()
        let record = SeriesOccurrence.newRecord(for: followUp, seriesID: series.id, ids: ids, now: now)
        var changes: [RecordChange] = [.upsert(record)]
        changes += try await SeriesOccurrence.carryOver(
            from: pending.predecessorItemID,
            to: record.id,
            store: store,
            ids: ids
        )
        var updated = series
        updated.currentItemID = record.id
        updated.currentDue = followUp.due ?? pending.due
        updated.pendingFollowUp = nil
        changes.append(.upsert(updated))
        try await store.apply(changes)
        return true
    }
}
