import Foundation
import Testing
import MaatCore
import MaatFakes

/// «Ab Erledigung»: nach dem Abhaken genau eine Folgeerinnerung (P7, L15).
@Suite("WP0011 Serie ab Erledigung")
struct WP0011AfterCompletionTests {
    private let title = "Wäsche machen (Test)"

    /// Prüft genau eine Folgeerinnerung und den neuen Datensatz; liefert dessen ID.
    private func expectFollowUp(
        _ world: WP0011World,
        predecessor: MaatID,
        seriesID: MaatID,
        due: DueDate,
        priority: Int = 0,
        notes: String? = nil
    ) async throws -> (id: MaatID, reminder: AppleReminder) {
        let open = await world.openReminders(titled: title)
        #expect(open.count == 1, "genau eine Folgeerinnerung")
        #expect(await world.reminders(titled: title).count == 2, "Vorgänger und genau eine Folge")
        let followUp = try #require(open.first)
        #expect(followUp.due == due)
        #expect(followUp.key.calendarID == WP0011World.homeList.id, "in derselben Liste")
        #expect(followUp.recurrence == nil, "ohne native Regel")
        #expect(followUp.priority == priority)
        #expect(followUp.notes == notes)

        let series = try #require(try await world.seriesRecord(seriesID))
        let newID = try #require(series.currentItemID)
        #expect(newID != predecessor)
        #expect(series.currentDue == due)
        #expect(series.pendingFollowUp == nil)
        #expect(series.recurrence == .afterCompletion(wp0011WeeklyAfterCompletion))
        let record = try #require(try await world.record(newID))
        #expect(record.ref.localID == followUp.key.localID)
        #expect(record.seriesID == seriesID)
        #expect(record.state == .linked)
        #expect(try await world.records(withLocalID: followUp.key.localID).count == 1)
        return (newID, followUp)
    }

    @Test("P7: fällig Montag, am Mittwoch von aussen erledigt, maintain am Donnerstag → eine Folge am folgenden Mittwoch, selber Bereich, selbe Liste")
    func p7ExternalCompletion() async throws {
        let world = try await WP0011World.make()
        let area = try await world.addArea("Haushalt")
        let created = try await world.createSeriesTask(
            title, due: try WP0011Time.dayDue(2026, 12, 7), recurrence: .afterCompletion(wp0011WeeklyAfterCompletion),
            areaID: area, priority: 5, notes: "Synthetische Notiz"
        )
        try await world.completeExternally(created.key, at: try WP0011Time.at(2026, 12, 9, 17, 0))
        #expect(try await world.apple.reminder(for: created.key)?.isCompleted == true, "Voraussetzung: erledigt")
        #expect(await world.reminders(titled: title).count == 1, "Voraussetzung: Apple legt nichts an")

        world.set(try WP0011Time.at(2026, 12, 10, 9, 0))
        let run = try await world.maintain()

        #expect(run.changed)
        #expect(run.appleWrites == 1, "genau ein Apple-Schreiben: die Folgeerinnerung")
        let followUp = try await expectFollowUp(
            world, predecessor: created.id, seriesID: created.seriesID,
            due: try WP0011Time.dayDue(2026, 12, 16), priority: 5, notes: "Synthetische Notiz"
        )
        #expect(try await world.areaIDs(of: followUp.id) == [area], "im selben Bereich")
    }

    @Test("P7: zweiter und dritter Lauf ändern nichts und liefern false")
    func p7RepeatedRuns() async throws {
        let world = try await WP0011World.make()
        let created = try await world.createSeriesTask(
            title, due: try WP0011Time.dayDue(2026, 12, 7), recurrence: .afterCompletion(wp0011WeeklyAfterCompletion)
        )
        try await world.completeExternally(created.key, at: try WP0011Time.at(2026, 12, 9, 17, 0))
        world.set(try WP0011Time.at(2026, 12, 10, 9, 0))
        let first = try await world.maintain()
        #expect(first.changed)
        let seriesAfterFirst = try await world.seriesRecord(created.seriesID)

        for hour in [10, 11] {
            world.set(try WP0011Time.at(2026, 12, 10, hour, 0))
            let again = try await world.maintain()
            #expect(again.changed == false)
            #expect(again.appleWrites == 0)
            #expect(again.journalEntries == 0)
        }
        #expect(await world.openReminders(titled: title).count == 1)
        #expect(await world.reminders(titled: title).count == 2)
        #expect(try await world.seriesRecord(created.seriesID) == seriesAfterFirst)
    }

    @Test("Abhaken in maat: gleiche Wirkung wie von aussen")
    func completionInMaat() async throws {
        let world = try await WP0011World.make()
        let area = try await world.addArea("Haushalt")
        let created = try await world.createSeriesTask(
            title, due: try WP0011Time.dayDue(2026, 12, 7), recurrence: .afterCompletion(wp0011WeeklyAfterCompletion),
            areaID: area
        )
        world.set(try WP0011Time.at(2026, 12, 9, 17, 0))
        try await world.ops.setCompleted(.record(created.id), true)
        #expect(try await world.apple.reminder(for: created.key)?.isCompleted == true, "Voraussetzung: erledigt")
        #expect(await world.reminders(titled: title).count == 1, "Voraussetzung: Apple legt nichts an")

        world.set(try WP0011Time.at(2026, 12, 10, 9, 0))
        let run = try await world.maintain()

        #expect(run.changed)
        #expect(run.appleWrites == 1)
        let followUp = try await expectFollowUp(
            world, predecessor: created.id, seriesID: created.seriesID, due: try WP0011Time.dayDue(2026, 12, 16)
        )
        #expect(try await world.areaIDs(of: followUp.id) == [area])

        let again = try await world.maintain()
        #expect(again.changed == false)
        #expect(again.appleWrites == 0)
        #expect(again.journalEntries == 0)
    }

    @Test("Fehlendes Erledigungsdatum: gerechnet ab dem Zeitpunkt der Feststellung")
    func missingCompletionDate() async throws {
        let world = try await WP0011World.make()
        let created = try await world.createSeriesTask(
            title, due: try WP0011Time.dayDue(2026, 12, 7), recurrence: .afterCompletion(wp0011WeeklyAfterCompletion)
        )
        try await world.completeExternally(created.key, at: try WP0011Time.at(2026, 12, 9, 17, 0), withoutCompletionDate: true)
        let completed = try #require(try await world.apple.reminder(for: created.key))
        #expect(completed.isCompleted && completed.completionDate == nil, "Voraussetzung: erledigt ohne Datum")

        world.set(try WP0011Time.at(2026, 12, 11, 9, 0))
        let run = try await world.maintain()

        #expect(run.changed)
        _ = try await expectFollowUp(
            world, predecessor: created.id, seriesID: created.seriesID, due: try WP0011Time.dayDue(2026, 12, 18)
        )
    }

    @Test("Wieder-Öffnen des Vorgängers nach angelegter Folge ändert nichts, auch erneutes Abhaken nicht")
    func reopenPredecessor() async throws {
        let world = try await WP0011World.make()
        let created = try await world.createSeriesTask(
            title, due: try WP0011Time.dayDue(2026, 12, 7), recurrence: .afterCompletion(wp0011WeeklyAfterCompletion)
        )
        try await world.completeExternally(created.key, at: try WP0011Time.at(2026, 12, 9, 17, 0))
        world.set(try WP0011Time.at(2026, 12, 10, 9, 0))
        #expect(try await world.maintain().changed)
        let seriesAfter = try await world.seriesRecord(created.seriesID)
        #expect(await world.reminders(titled: title).count == 2, "erster Lauf hat die Folge angelegt")

        var reopen = ReminderPatch()
        reopen.isCompleted = .set(false)
        await world.apple.externalUpdateReminder(created.key, reopen)
        #expect(try await world.apple.reminder(for: created.key)?.isCompleted == false, "Voraussetzung: wieder offen")
        let afterReopen = try await world.maintain()
        #expect(afterReopen.changed == false)
        #expect(afterReopen.appleWrites == 0)
        #expect(afterReopen.journalEntries == 0)

        try await world.completeExternally(created.key, at: try WP0011Time.at(2026, 12, 11, 8, 0))
        let afterRecomplete = try await world.maintain()
        #expect(afterRecomplete.changed == false)
        #expect(afterRecomplete.appleWrites == 0)
        #expect(afterRecomplete.journalEntries == 0)
        #expect(await world.reminders(titled: title).count == 2)
        #expect(try await world.seriesRecord(created.seriesID) == seriesAfter)
    }

    @Test("Wieder-Öffnen des Vorgängers in maat ändert nichts")
    func reopenPredecessorInMaat() async throws {
        let world = try await WP0011World.make()
        let created = try await world.createSeriesTask(
            title, due: try WP0011Time.dayDue(2026, 12, 7), recurrence: .afterCompletion(wp0011WeeklyAfterCompletion)
        )
        world.set(try WP0011Time.at(2026, 12, 9, 17, 0))
        try await world.ops.setCompleted(.record(created.id), true)
        world.set(try WP0011Time.at(2026, 12, 10, 9, 0))
        #expect(try await world.maintain().changed)
        let seriesAfter = try await world.seriesRecord(created.seriesID)

        try await world.ops.setCompleted(.record(created.id), false)
        let run = try await world.maintain()
        #expect(run.changed == false)
        #expect(run.appleWrites == 0)
        #expect(run.journalEntries == 0)
        #expect(await world.openReminders(titled: title).count == 2, "Vorgänger offen, eine Folge")
        #expect(await world.reminders(titled: title).count == 2)
        #expect(try await world.seriesRecord(created.seriesID) == seriesAfter)
    }

    @Test("Offenes aktuelles Vorkommen: nichts geschieht")
    func openCurrentOccurrence() async throws {
        let world = try await WP0011World.make()
        let created = try await world.createSeriesTask(
            title, due: try WP0011Time.dayDue(2026, 12, 7), recurrence: .afterCompletion(wp0011WeeklyAfterCompletion)
        )
        world.set(try WP0011Time.at(2026, 12, 10, 9, 0))
        let run = try await world.maintain()
        #expect(run.changed == false)
        #expect(run.appleWrites == 0)
        #expect(run.journalEntries == 0)
        #expect(try await world.seriesRecord(created.seriesID)?.currentItemID == created.id)
    }
}
