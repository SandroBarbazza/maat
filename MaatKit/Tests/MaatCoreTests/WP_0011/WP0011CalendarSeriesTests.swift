import Foundation
import Testing
import MaatCore
import MaatFakes

/// «Nach Kalender»: maat folgt der nativen Serie und legt nie eine Erinnerung an (P6, A3).
@Suite("WP0011 Serie nach Kalender")
struct WP0011CalendarSeriesTests {
    private static let modes: [ReminderRollMode] = [.spawnsNext, .advancesInPlace]
    private let title = "Abfall rausstellen (Test)"

    /// Prüft das Ergebnis eines Weiterrückens: neuer Datensatz auf der offenen Erinnerung, Serie
    /// zeigt dorthin, Vorgänger auf einer erledigten Erinnerung.
    private func expectAdvanced(
        _ world: WP0011World,
        predecessor: MaatID,
        seriesID: MaatID,
        open next: AppleReminder,
        nextDue: DueDate
    ) async throws -> MaatID {
        let series = try #require(try await world.seriesRecord(seriesID))
        let newID = try #require(series.currentItemID)
        #expect(newID != predecessor, "das nächste Vorkommen ist ein eigener Eintrag")
        #expect(series.currentDue == nextDue)
        #expect(series.pendingFollowUp == nil)
        let newRecord = try #require(try await world.record(newID))
        #expect(newRecord.ref.localID == next.key.localID)
        #expect(newRecord.ref.calendarID == WP0011World.homeList.id)
        #expect(newRecord.seriesID == seriesID)
        #expect(newRecord.state == .linked)
        #expect(try await world.records(withLocalID: next.key.localID).count == 1, "genau ein Datensatz je Erinnerung")

        let old = try #require(try await world.record(predecessor))
        if !wp0011IsDeleted(old.state) {
            let oldReminder = try #require(try await world.apple.reminder(for: old.ref))
            #expect(oldReminder.isCompleted, "der Vorgänger steht auf dem erledigten Vorkommen")
        }
        return newID
    }

    @Test("P6: von aussen am Mittwoch erledigt → nächstes Vorkommen am folgenden Dienstag im selben Bereich, nichts angelegt", arguments: modes)
    func externalCompletion(mode: ReminderRollMode) async throws {
        let world = try await WP0011World.make(rollMode: mode)
        let area = try await world.addArea("Haushalt")
        let created = try await world.createSeriesTask(
            title, due: try WP0011Time.dayDue(2026, 12, 8), recurrence: .calendar(wp0011WeeklyTuesday), areaID: area
        )
        let nextDue = try WP0011Time.dayDue(2026, 12, 15)
        try await world.completeExternally(created.key, at: try WP0011Time.at(2026, 12, 9, 18, 0))
        let next = try await world.expectNativeRoll(original: created.key, title: title, nextDue: nextDue, mode: mode)
        let remindersBefore = await world.apple.storedReminders().count

        world.set(try WP0011Time.at(2026, 12, 9, 18, 5))
        let run = try await world.maintain()

        #expect(run.changed)
        #expect(run.appleWrites == 0, "maat legt bei «nach Kalender» nichts an")
        #expect(run.reminderCount == remindersBefore)
        let newID = try await expectAdvanced(world, predecessor: created.id, seriesID: created.seriesID, open: next, nextDue: nextDue)
        #expect(try await world.areaIDs(of: newID) == [area])
    }

    @Test("P6: in maat abgehakt → in Apple genau eine offene Erinnerung der Serie", arguments: modes)
    func completionInMaat(mode: ReminderRollMode) async throws {
        let world = try await WP0011World.make(rollMode: mode)
        let area = try await world.addArea("Haushalt")
        let created = try await world.createSeriesTask(
            title, due: try WP0011Time.dayDue(2026, 12, 8), recurrence: .calendar(wp0011WeeklyTuesday), areaID: area
        )
        let nextDue = try WP0011Time.dayDue(2026, 12, 15)
        world.set(try WP0011Time.at(2026, 12, 9, 18, 0))
        try await world.ops.setCompleted(.record(created.id), true)
        let next = try await world.expectNativeRoll(original: created.key, title: title, nextDue: nextDue, mode: mode)

        let run = try await world.maintain()

        #expect(run.changed)
        #expect(run.appleWrites == 0)
        #expect(await world.openReminders(titled: title).count == 1, "genau eine offene Erinnerung der Serie")
        #expect(await world.reminders(titled: title).count == 2, "keine zusätzliche Erinnerung")
        let newID = try await expectAdvanced(world, predecessor: created.id, seriesID: created.seriesID, open: next, nextDue: nextDue)
        #expect(try await world.areaIDs(of: newID) == [area])
    }

    @Test("Erneuter Lauf nach dem Weiterrücken ändert nichts und liefert false", arguments: modes)
    func idempotentAfterAdvance(mode: ReminderRollMode) async throws {
        let world = try await WP0011World.make(rollMode: mode)
        let created = try await world.createSeriesTask(
            title, due: try WP0011Time.dayDue(2026, 12, 8), recurrence: .calendar(wp0011WeeklyTuesday)
        )
        try await world.completeExternally(created.key, at: try WP0011Time.at(2026, 12, 9, 18, 0))
        let first = try await world.maintain()
        #expect(first.changed)
        let seriesAfterFirst = try await world.seriesRecord(created.seriesID)
        let recordsAfterFirst = try await world.store.all(ItemRecord.self)

        for _ in 0..<2 {
            let again = try await world.maintain()
            #expect(again.changed == false)
            #expect(again.appleWrites == 0)
            #expect(again.journalEntries == 0, "kein Schreiben in den Speicher")
        }
        #expect(try await world.seriesRecord(created.seriesID) == seriesAfterFirst)
        #expect(try await world.store.all(ItemRecord.self) == recordsAfterFirst)
    }

    @Test("Offenes Vorkommen unverändert: kein Lauf ändert etwas", arguments: modes)
    func nothingToDo(mode: ReminderRollMode) async throws {
        let world = try await WP0011World.make(rollMode: mode)
        let created = try await world.createSeriesTask(
            title, due: try WP0011Time.dayDue(2026, 12, 8), recurrence: .calendar(wp0011WeeklyTuesday)
        )
        let run = try await world.maintain()
        #expect(run.changed == false)
        #expect(run.appleWrites == 0)
        #expect(run.journalEntries == 0)
        let series = try #require(try await world.seriesRecord(created.seriesID))
        #expect(series.currentItemID == created.id)
    }

    @Test("Gleiches Objekt rückt vor, ohne erledigte Kopie: Vorgänger wird als gelöscht geführt")
    func advancedInPlaceWithoutCopy() async throws {
        let world = try await WP0011World.make(rollMode: .advancesInPlace)
        let created = try await world.createSeriesTask(
            title, due: try WP0011Time.dayDue(2026, 12, 8), recurrence: .calendar(wp0011WeeklyTuesday)
        )
        let nextDue = try WP0011Time.dayDue(2026, 12, 15)
        try await world.completeExternally(created.key, at: try WP0011Time.at(2026, 12, 9, 18, 0))
        let next = try await world.expectNativeRoll(original: created.key, title: title, nextDue: nextDue, mode: .advancesInPlace)
        let copy = try #require(await world.reminders(titled: title).first { $0.isCompleted })
        await world.apple.externalDelete(copy.key)
        #expect(await world.reminders(titled: title).count == 1, "Voraussetzung: keine erledigte Kopie")

        let run = try await world.maintain()

        #expect(run.changed)
        #expect(run.appleWrites == 0)
        let old = try #require(try await world.record(created.id))
        #expect(wp0011IsDeleted(old.state), "abgeschlossenes Vorkommen mit Zustand deleted")
        let series = try #require(try await world.seriesRecord(created.seriesID))
        let newID = try #require(series.currentItemID)
        #expect(newID != created.id)
        #expect(series.currentDue == nextDue)
        let newRecord = try #require(try await world.record(newID))
        #expect(newRecord.ref.localID == next.key.localID)
        #expect(newRecord.seriesID == created.seriesID)
        #expect(newRecord.state == .linked)
    }

    @Test("Nächstes Vorkommen: gleiche Liste, gleicher Titel, gleiche Regel, früheste Fälligkeit nach currentDue")
    func candidateSelection() async throws {
        let world = try await WP0011World.make(rollMode: .spawnsNext)
        let created = try await world.createSeriesTask(
            title, due: try WP0011Time.dayDue(2026, 12, 8), recurrence: .calendar(wp0011WeeklyTuesday)
        )
        let nextDue = try WP0011Time.dayDue(2026, 12, 15)
        try await world.completeExternally(created.key, at: try WP0011Time.at(2026, 12, 9, 18, 0))
        let next = try await world.expectNativeRoll(original: created.key, title: title, nextDue: nextDue, mode: .spawnsNext)
        // Ablenkungen: andere Liste; gleiche Liste ohne Regel; gleiche Liste mit Regel, aber später.
        let otherList = await world.apple.externalCreateReminder(ReminderDraft(
            calendarID: WP0011World.otherList.id, title: title, due: try WP0011Time.dayDue(2026, 12, 15),
            priority: 0, recurrence: wp0011WeeklyTuesday
        ))
        let noRule = await world.apple.externalCreateReminder(ReminderDraft(
            calendarID: WP0011World.homeList.id, title: title, due: try WP0011Time.dayDue(2026, 12, 11), priority: 0
        ))
        let later = await world.apple.externalCreateReminder(ReminderDraft(
            calendarID: WP0011World.homeList.id, title: title, due: try WP0011Time.dayDue(2026, 12, 22),
            priority: 0, recurrence: wp0011WeeklyTuesday
        ))

        let run = try await world.maintain()

        #expect(run.changed)
        #expect(run.appleWrites == 0)
        let series = try #require(try await world.seriesRecord(created.seriesID))
        let newID = try #require(series.currentItemID)
        let newRecord = try #require(try await world.record(newID))
        #expect(newRecord.ref.localID == next.key.localID)
        #expect(series.currentDue == nextDue)
        for distractor in [otherList, noRule, later] {
            #expect(try await world.records(withLocalID: distractor.key.localID).isEmpty)
        }
    }

    @Test("Nächstes Vorkommen noch nicht sichtbar: nichts ändert sich; sobald sichtbar, wird es übernommen")
    func nextNotYetVisible() async throws {
        let world = try await WP0011World.make(rollMode: .spawnsNext)
        let created = try await world.createSeriesTask(
            title, due: try WP0011Time.dayDue(2026, 12, 8), recurrence: .calendar(wp0011WeeklyTuesday)
        )
        // Erledigt, ohne dass Apple schon ein nächstes Vorkommen zeigt.
        world.set(try WP0011Time.at(2026, 12, 9, 18, 0))
        var patch = ReminderPatch()
        patch.recurrence = .set(nil)
        patch.isCompleted = .set(true)
        await world.apple.externalUpdateReminder(created.key, patch)
        let stock = await world.reminders(titled: title)
        #expect(stock.count == 1 && stock.allSatisfy(\.isCompleted), "Voraussetzung: kein nächstes Vorkommen sichtbar")
        let seriesBefore = try await world.seriesRecord(created.seriesID)

        for _ in 0..<2 {
            let run = try await world.maintain()
            #expect(run.changed == false)
            #expect(run.appleWrites == 0)
            #expect(run.journalEntries == 0)
        }
        #expect(try await world.seriesRecord(created.seriesID) == seriesBefore)
        #expect(try await world.store.all(ItemRecord.self).count == 1)

        let nextDue = try WP0011Time.dayDue(2026, 12, 15)
        let next = await world.apple.externalCreateReminder(ReminderDraft(
            calendarID: WP0011World.homeList.id, title: title, due: nextDue, priority: 0, recurrence: wp0011WeeklyTuesday
        ))
        let run = try await world.maintain()
        #expect(run.changed)
        #expect(run.appleWrites == 0)
        let series = try #require(try await world.seriesRecord(created.seriesID))
        let newID = try #require(series.currentItemID)
        #expect(newID != created.id)
        #expect(series.currentDue == nextDue)
        #expect(try await world.record(newID)?.ref.localID == next.key.localID)
    }

    @Test("Serie bei Bedarf: native Regel mit Datensatz und Bereich, ohne Serie → Serie entsteht, Folgevorkommen erbt den Bereich", arguments: modes)
    func seriesOnDemand(mode: ReminderRollMode) async throws {
        let world = try await WP0011World.make(rollMode: mode)
        let area = try await world.addArea("WG")
        let due = try WP0011Time.dayDue(2026, 12, 8)
        let reminder = await world.apple.externalCreateReminder(ReminderDraft(
            calendarID: WP0011World.homeList.id, title: title, due: due, priority: 0, recurrence: wp0011WeeklyTuesday
        ))
        let record = try await world.registry.ensureRecord(for: .apple(reminder.key))
        try await world.store.apply([.upsert(AreaAssignment(id: MaatID(), areaID: area, itemID: record.id))])
        #expect(record.seriesID == nil, "Voraussetzung: ohne Serie")
        #expect(try await world.store.all(RecurringSeries.self).isEmpty, "Voraussetzung: keine Serie")

        let run = try await world.maintain()

        #expect(run.changed)
        #expect(run.appleWrites == 0)
        let all = try await world.store.all(RecurringSeries.self)
        #expect(all.count == 1)
        let series = try #require(all.first)
        #expect(series.recurrence == .calendar(wp0011WeeklyTuesday))
        #expect(series.currentItemID == record.id)
        #expect(series.currentDue == due)
        #expect(series.pendingFollowUp == nil)
        #expect(try await world.record(record.id)?.seriesID == series.id)

        let again = try await world.maintain()
        #expect(again.changed == false)
        #expect(again.journalEntries == 0)
        #expect(try await world.store.all(RecurringSeries.self).count == 1)

        let nextDue = try WP0011Time.dayDue(2026, 12, 15)
        try await world.completeExternally(reminder.key, at: try WP0011Time.at(2026, 12, 9, 18, 0))
        let next = try await world.expectNativeRoll(original: reminder.key, title: title, nextDue: nextDue, mode: mode)
        let roll = try await world.maintain()
        #expect(roll.changed)
        #expect(roll.appleWrites == 0)
        let newID = try await expectAdvanced(world, predecessor: record.id, seriesID: series.id, open: next, nextDue: nextDue)
        #expect(try await world.areaIDs(of: newID) == [area])
    }

    @Test("Erinnerung mit nativer Regel ohne Datensatz: maintain legt nichts an und ändert nichts", arguments: modes)
    func nativeRuleWithoutRecord(mode: ReminderRollMode) async throws {
        let world = try await WP0011World.make(rollMode: mode)
        let reminder = await world.apple.externalCreateReminder(ReminderDraft(
            calendarID: WP0011World.homeList.id, title: title, due: try WP0011Time.dayDue(2026, 12, 8),
            priority: 0, recurrence: wp0011WeeklyTuesday
        ))
        let run = try await world.maintain()
        #expect(run.changed == false)
        #expect(run.appleWrites == 0)
        #expect(run.journalEntries == 0)

        try await world.completeExternally(reminder.key, at: try WP0011Time.at(2026, 12, 9, 18, 0))
        let stock = await world.apple.storedReminders().count
        let after = try await world.maintain()
        #expect(after.changed == false)
        #expect(after.appleWrites == 0)
        #expect(after.journalEntries == 0)
        #expect(after.reminderCount == stock)
        #expect(try await world.store.all(ItemRecord.self).isEmpty)
        #expect(try await world.store.all(RecurringSeries.self).isEmpty)
    }
}
