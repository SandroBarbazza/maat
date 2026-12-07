import Foundation
import Testing
import MaatCore
import MaatFakes

/// «Ab Erledigung» nach Abbruch und Fehlern: es entsteht genau eine Folgeerinnerung (L15).
@Suite("WP0011 Folgeerinnerung nach Abbruch und Fehler")
struct WP0011FollowUpRecoveryTests {
    private let title = "Rechnungen zahlen (Test)"

    /// Serie «ab Erledigung», aktuelles Vorkommen am Mittwoch von aussen erledigt; Uhr am Donnerstag.
    private func completedSeries(_ world: WP0011World) async throws -> (id: MaatID, key: AppleItemKey, seriesID: MaatID) {
        let created = try await world.createSeriesTask(
            title, due: try WP0011Time.dayDue(2026, 12, 7), recurrence: .afterCompletion(wp0011WeeklyAfterCompletion)
        )
        try await world.completeExternally(created.key, at: try WP0011Time.at(2026, 12, 9, 17, 0))
        #expect(try await world.apple.reminder(for: created.key)?.isCompleted == true, "Voraussetzung: erledigt")
        world.set(try WP0011Time.at(2026, 12, 10, 9, 0))
        return created
    }

    /// Schreibt eine gespeicherte Absicht, wie sie vor dem Anlegen entsteht (Abbruch danach).
    private func storePending(_ world: WP0011World, seriesID: MaatID, predecessor: MaatID, due: DueDate) async throws -> PendingFollowUp {
        var series = try #require(try await world.seriesRecord(seriesID))
        let pending = PendingFollowUp(
            predecessorItemID: predecessor, due: due, title: title, listID: WP0011World.homeList.id,
            plannedAt: try WP0011Time.at(2026, 12, 10, 8, 59)
        )
        series.pendingFollowUp = pending
        try await world.overwrite(series)
        return pending
    }

    private func expectExactlyOneFollowUp(_ world: WP0011World, seriesID: MaatID, predecessor: MaatID, due: DueDate) async throws -> AppleReminder {
        let open = await world.openReminders(titled: title)
        #expect(open.count == 1, "genau eine Folgeerinnerung")
        let followUp = try #require(open.first)
        #expect(followUp.due == due)
        #expect(followUp.key.calendarID == WP0011World.homeList.id)
        let series = try #require(try await world.seriesRecord(seriesID))
        #expect(series.pendingFollowUp == nil)
        #expect(series.currentDue == due)
        let newID = try #require(series.currentItemID)
        #expect(newID != predecessor)
        let record = try #require(try await world.record(newID))
        #expect(record.ref.localID == followUp.key.localID)
        #expect(record.seriesID == seriesID)
        #expect(try await world.records(withLocalID: followUp.key.localID).count == 1)
        return followUp
    }

    @Test("Abbruch nach gespeicherter Absicht, vor dem Anlegen: der nächste Lauf legt genau eine an")
    func abortBeforeCreate() async throws {
        let world = try await WP0011World.make()
        let created = try await completedSeries(world)
        let due = try WP0011Time.dayDue(2026, 12, 16)
        _ = try await storePending(world, seriesID: created.seriesID, predecessor: created.id, due: due)
        #expect(await world.reminders(titled: title).count == 1, "Voraussetzung: noch keine Folge")

        let run = try await world.maintain()

        #expect(run.changed)
        #expect(run.appleWrites == 1)
        _ = try await expectExactlyOneFollowUp(world, seriesID: created.seriesID, predecessor: created.id, due: due)
        let again = try await world.maintain()
        #expect(again.changed == false)
        #expect(again.appleWrites == 0)
        #expect(again.journalEntries == 0)
    }

    @Test("Abbruch nach dem Anlegen, vor dem Speichern: vorhandene Erinnerung wird übernommen, keine zweite")
    func abortAfterCreateAdoptsExisting() async throws {
        let world = try await WP0011World.make()
        let created = try await completedSeries(world)
        let due = try WP0011Time.dayDue(2026, 12, 16)
        _ = try await storePending(world, seriesID: created.seriesID, predecessor: created.id, due: due)
        let existing = await world.apple.externalCreateReminder(ReminderDraft(
            calendarID: WP0011World.homeList.id, title: title, due: due, priority: 0
        ))

        let run = try await world.maintain()

        #expect(run.changed)
        #expect(run.appleWrites == 0, "übernommen, nicht angelegt")
        let followUp = try await expectExactlyOneFollowUp(world, seriesID: created.seriesID, predecessor: created.id, due: due)
        #expect(followUp.key.localID == existing.key.localID)
    }

    @Test("Übernahme nur aus derselben Liste mit gleichem Titel und gleicher Fälligkeit")
    func adoptionRequiresListTitleAndDue() async throws {
        let world = try await WP0011World.make()
        let created = try await completedSeries(world)
        let due = try WP0011Time.dayDue(2026, 12, 16)
        _ = try await storePending(world, seriesID: created.seriesID, predecessor: created.id, due: due)
        let otherList = await world.apple.externalCreateReminder(ReminderDraft(
            calendarID: WP0011World.otherList.id, title: title, due: due, priority: 0
        ))
        let otherDue = await world.apple.externalCreateReminder(ReminderDraft(
            calendarID: WP0011World.homeList.id, title: title, due: try WP0011Time.dayDue(2026, 12, 17), priority: 0
        ))

        let run = try await world.maintain()

        #expect(run.changed)
        #expect(run.appleWrites == 1, "keine passende Erinnerung: angelegt")
        let inList = await world.openReminders(titled: title).filter {
            $0.key.calendarID == WP0011World.homeList.id && $0.due == due
        }
        #expect(inList.count == 1)
        let followUp = try #require(inList.first)
        #expect(followUp.key.localID != otherList.key.localID && followUp.key.localID != otherDue.key.localID)
        let series = try #require(try await world.seriesRecord(created.seriesID))
        #expect(series.pendingFollowUp == nil)
        let newID = try #require(series.currentItemID)
        #expect(try await world.record(newID)?.ref.localID == followUp.key.localID)
        #expect(try await world.records(withLocalID: otherList.key.localID).isEmpty)
        #expect(try await world.records(withLocalID: otherDue.key.localID).isEmpty)
    }

    @Test("Speicherfehler beim abschliessenden apply: der nächste Lauf übernimmt die angelegte Erinnerung")
    func storeFailureAfterCreate() async throws {
        let world = try await WP0011World.make()
        let created = try await completedSeries(world)
        let due = try WP0011Time.dayDue(2026, 12, 16)
        await world.store.failNextApplyCreatingItem("Speicher nicht erreichbar (Test)")

        let failed = try await world.maintainIgnoringError()

        #expect(failed.appleWrites == 1, "die Folge wurde in Apple angelegt")
        #expect(await world.openReminders(titled: title).count == 1)
        let pending = try #require(try await world.seriesRecord(created.seriesID)?.pendingFollowUp, "die Absicht bleibt gespeichert")
        #expect(pending.due == due)
        #expect(pending.title == title)
        #expect(pending.listID == WP0011World.homeList.id)
        #expect(pending.predecessorItemID == created.id)
        let createdReminder = try #require(await world.openReminders(titled: title).first)
        #expect(try await world.records(withLocalID: createdReminder.key.localID).isEmpty, "Voraussetzung: Speichern gescheitert")

        let run = try await world.maintain()

        #expect(run.changed)
        #expect(run.appleWrites == 0, "keine zweite Erinnerung")
        let followUp = try await expectExactlyOneFollowUp(world, seriesID: created.seriesID, predecessor: created.id, due: due)
        #expect(followUp.key.localID == createdReminder.key.localID)
    }

    @Test("Anlegen scheitert mit saveFailed: wirft nicht, Absicht bleibt; danach genau eine")
    func saveFailed() async throws {
        let world = try await WP0011World.make()
        let created = try await completedSeries(world)
        let due = try WP0011Time.dayDue(2026, 12, 16)
        await world.apple.setNextSaveError("Speichern abgelehnt (Test)")

        let failed: WP0011Run
        do {
            failed = try await world.maintain()
        } catch {
            Issue.record("maintain darf bei gescheitertem Anlegen nicht werfen: \(error)")
            return
        }
        #expect(failed.changed, "die gespeicherte Absicht ist eine Änderung")
        #expect(failed.appleWrites == 0)
        #expect(await world.reminders(titled: title).count == 1, "nichts angelegt")
        let pending = try #require(try await world.seriesRecord(created.seriesID)?.pendingFollowUp)
        #expect(pending.due == due)
        #expect(pending.predecessorItemID == created.id)

        let retry = try await world.maintain()
        #expect(retry.changed)
        #expect(retry.appleWrites == 1)
        _ = try await expectExactlyOneFollowUp(world, seriesID: created.seriesID, predecessor: created.id, due: due)
        let again = try await world.maintain()
        #expect(again.changed == false)
        #expect(again.journalEntries == 0)
        #expect(await world.openReminders(titled: title).count == 1)
    }

    @Test("Anlegen scheitert am Schreibschutz: wirft nicht, wiederholte Fehlversuche ändern nichts; danach genau eine")
    func readOnlyList() async throws {
        let world = try await WP0011World.make()
        let created = try await completedSeries(world)
        let due = try WP0011Time.dayDue(2026, 12, 16)
        var readOnly = WP0011World.homeList
        readOnly.allowsModifications = false
        await world.apple.addCalendar(readOnly)

        let failed: WP0011Run
        do {
            failed = try await world.maintain()
        } catch {
            Issue.record("maintain darf bei Schreibschutz nicht werfen: \(error)")
            return
        }
        #expect(failed.changed)
        #expect(failed.appleWrites == 0)
        #expect(await world.reminders(titled: title).count == 1)
        #expect(try await world.seriesRecord(created.seriesID)?.pendingFollowUp?.due == due)

        let failedAgain = try await world.maintain()
        #expect(failedAgain.changed == false, "die Absicht steht schon; nichts geändert")
        #expect(failedAgain.appleWrites == 0)
        #expect(failedAgain.journalEntries == 0)
        #expect(try await world.seriesRecord(created.seriesID)?.pendingFollowUp?.due == due)

        await world.apple.addCalendar(WP0011World.homeList)
        let retry = try await world.maintain()
        #expect(retry.changed)
        #expect(retry.appleWrites == 1)
        _ = try await expectExactlyOneFollowUp(world, seriesID: created.seriesID, predecessor: created.id, due: due)
    }

    @Test("Fehlender Zugriff bei gespeicherter Absicht: wirft nicht, ändert nichts; danach genau eine")
    func accessDenied() async throws {
        let world = try await WP0011World.make()
        let created = try await completedSeries(world)
        let due = try WP0011Time.dayDue(2026, 12, 16)
        let pending = try await storePending(world, seriesID: created.seriesID, predecessor: created.id, due: due)
        await world.apple.setAccess(.denied, for: .reminder)

        let failed: WP0011Run
        do {
            failed = try await world.maintain()
        } catch {
            Issue.record("maintain darf ohne Zugriff nicht werfen: \(error)")
            return
        }
        #expect(failed.changed == false)
        #expect(failed.appleWrites == 0)
        #expect(failed.journalEntries == 0)
        #expect(try await world.seriesRecord(created.seriesID)?.pendingFollowUp == pending)

        await world.apple.setAccess(.fullAccess, for: .reminder)
        let retry = try await world.maintain()
        #expect(retry.changed)
        #expect(retry.appleWrites == 1)
        _ = try await expectExactlyOneFollowUp(world, seriesID: created.seriesID, predecessor: created.id, due: due)
    }
}
