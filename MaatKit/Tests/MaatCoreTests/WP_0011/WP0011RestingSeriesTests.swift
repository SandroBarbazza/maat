import Foundation
import Testing
import MaatCore
import MaatFakes

/// Gelöschtes oder nicht auflösbares aktuelles Vorkommen: die Serie ruht, nichts wird angelegt.
@Suite("WP0011 Ruhende Serie")
struct WP0011RestingSeriesTests {
    private let title = "Pflanzen giessen (Test)"

    /// Die Rückgabe entspricht den beobachteten Änderungen; ein zweiter Lauf ändert nichts.
    private func expectResting(_ world: WP0011World, seriesID: MaatID, predecessor: MaatID, first run: WP0011Run) async throws {
        #expect(run.appleWrites == 0, "keine Erinnerung angelegt")
        #expect(run.changed == run.observedChange, "Rückgabe true genau dann, wenn etwas geändert wurde")
        let series = try #require(try await world.seriesRecord(seriesID))
        #expect(series.pendingFollowUp == nil, "keine Absicht gespeichert")
        #expect(series.currentItemID == predecessor, "kein neues Vorkommen")
        #expect(try await world.store.all(ItemRecord.self).filter { $0.seriesID == seriesID && $0.id != predecessor }.isEmpty)

        let again = try await world.maintain()
        #expect(again.changed == false)
        #expect(again.appleWrites == 0)
        #expect(again.journalEntries == 0)
    }

    @Test("Ab Erledigung, Datensatz gelöscht, Erinnerung erledigt: keine Folgeerinnerung")
    func afterCompletionDeletedRecord() async throws {
        let world = try await WP0011World.make()
        let created = try await world.createSeriesTask(
            title, due: try WP0011Time.dayDue(2026, 12, 7), recurrence: .afterCompletion(wp0011WeeklyAfterCompletion)
        )
        try await world.completeExternally(created.key, at: try WP0011Time.at(2026, 12, 9, 17, 0))
        var record = try #require(try await world.record(created.id))
        record.state = .deleted(at: try WP0011Time.at(2026, 12, 9, 18, 0))
        try await world.overwrite(record)
        world.set(try WP0011Time.at(2026, 12, 10, 9, 0))

        let run = try await world.maintain()

        #expect(run.changed == false)
        #expect(run.journalEntries == 0)
        #expect(await world.reminders(titled: title).count == 1)
        try await expectResting(world, seriesID: created.seriesID, predecessor: created.id, first: run)
    }

    @Test("Ab Erledigung, erledigte Erinnerung in Apple gelöscht (nicht auflösbar): keine Folgeerinnerung")
    func afterCompletionUnresolvable() async throws {
        let world = try await WP0011World.make()
        let created = try await world.createSeriesTask(
            title, due: try WP0011Time.dayDue(2026, 12, 7), recurrence: .afterCompletion(wp0011WeeklyAfterCompletion)
        )
        try await world.completeExternally(created.key, at: try WP0011Time.at(2026, 12, 9, 17, 0))
        await world.apple.externalDelete(created.key)
        #expect(await world.reminders(titled: title).isEmpty, "Voraussetzung: gelöscht")
        world.set(try WP0011Time.at(2026, 12, 10, 9, 0))

        let run = try await world.maintain()

        #expect(await world.reminders(titled: title).isEmpty)
        try await expectResting(world, seriesID: created.seriesID, predecessor: created.id, first: run)
    }

    @Test("Ab Erledigung, offene Erinnerung in Apple gelöscht: keine Folgeerinnerung")
    func afterCompletionDeletedOpen() async throws {
        let world = try await WP0011World.make()
        let created = try await world.createSeriesTask(
            title, due: try WP0011Time.dayDue(2026, 12, 7), recurrence: .afterCompletion(wp0011WeeklyAfterCompletion)
        )
        await world.apple.externalDelete(created.key)
        world.set(try WP0011Time.at(2026, 12, 10, 9, 0))

        let run = try await world.maintain()

        #expect(await world.reminders(titled: title).isEmpty)
        try await expectResting(world, seriesID: created.seriesID, predecessor: created.id, first: run)
    }

    @Test("Nach Kalender, Datensatz gelöscht: das nächste Vorkommen wird nicht übernommen", arguments: [ReminderRollMode.spawnsNext, .advancesInPlace])
    func calendarDeletedRecord(mode: ReminderRollMode) async throws {
        let world = try await WP0011World.make(rollMode: mode)
        let created = try await world.createSeriesTask(
            title, due: try WP0011Time.dayDue(2026, 12, 8), recurrence: .calendar(wp0011WeeklyTuesday)
        )
        try await world.completeExternally(created.key, at: try WP0011Time.at(2026, 12, 9, 17, 0))
        _ = try await world.expectNativeRoll(
            original: created.key, title: title, nextDue: try WP0011Time.dayDue(2026, 12, 15), mode: mode
        )
        var record = try #require(try await world.record(created.id))
        record.state = .deleted(at: try WP0011Time.at(2026, 12, 9, 18, 0))
        try await world.overwrite(record)
        let stock = await world.apple.storedReminders().count

        let run = try await world.maintain()

        #expect(run.changed == false)
        #expect(run.journalEntries == 0)
        #expect(run.reminderCount == stock)
        try await expectResting(world, seriesID: created.seriesID, predecessor: created.id, first: run)
    }
}
