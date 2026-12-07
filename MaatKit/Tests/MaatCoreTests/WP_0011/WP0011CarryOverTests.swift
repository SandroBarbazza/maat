import Foundation
import Testing
import MaatCore
import MaatFakes

/// Übernahme der Zuordnung beim Weiterrücken; geleistete Zeit bleibt beim erledigten Vorkommen.
@Suite("WP0011 Übernahme und gebuchte Zeit")
struct WP0011CarryOverTests {
    private let title = "WG-Ämtli (Test)"

    @Test("35 gebuchte Minuten bleiben beim erledigten Vorkommen; das neue hat Bereich und Schätzung, aber keine Vormerkung, kein startedAt, keine Blockverknüpfung", arguments: WP0011Scenario.all)
    func carryOver(scenario: WP0011Scenario) async throws {
        let world = try await WP0011World.make(rollMode: scenario.rollMode)
        let area = try await world.addArea("WG")
        let recurrence: TaskRecurrence
        let nextDue: DueDate
        switch scenario {
        case .calendar:
            recurrence = .calendar(wp0011WeeklyTuesday)
            nextDue = try WP0011Time.dayDue(2026, 12, 15)
        case .afterCompletion:
            recurrence = .afterCompletion(wp0011WeeklyAfterCompletion)
            nextDue = try WP0011Time.dayDue(2026, 12, 16)
        }
        let earmarkDay = DayKey(year: 2026, month: 12, day: 8)
        let created = try await world.createSeriesTask(
            title, due: try WP0011Time.dayDue(2026, 12, 8), recurrence: recurrence,
            areaID: area, estimateMinutes: 45, earmark: earmarkDay
        )
        let block = try await world.addBlock(
            "Fokusblock (Test)", start: try WP0011Time.at(2026, 12, 8, 9, 0), end: try WP0011Time.at(2026, 12, 8, 10, 0),
            task: created.id
        )

        // 35 Minuten Arbeit am aktuellen Vorkommen.
        world.set(try WP0011Time.at(2026, 12, 8, 9, 0))
        try await world.timer.start(.task(.record(created.id)), plannedMinutes: nil)
        world.set(try WP0011Time.at(2026, 12, 8, 9, 35))
        try await world.timer.stop()
        let startedAt = try #require(try await world.record(created.id)?.startedAt, "Voraussetzung: begonnen")
        let eventsBefore = try await world.store.all(SessionEvent.self)
        #expect(TimeLedger.bookedSeconds(byTask: eventsBefore, now: world.clock.now())[created.id] == 35 * 60, "Voraussetzung: 35 Minuten gebucht")

        try await world.completeExternally(created.key, at: try WP0011Time.at(2026, 12, 9, 17, 0))
        world.set(try WP0011Time.at(2026, 12, 10, 8, 0))
        let run = try await world.maintain()
        #expect(run.changed)
        if case .calendar = scenario {
            #expect(run.appleWrites == 0)
        }

        let series = try #require(try await world.seriesRecord(created.seriesID))
        let newID = try #require(series.currentItemID)
        #expect(newID != created.id)
        #expect(series.currentDue == nextDue)

        // Neues Vorkommen: Bereich und Schätzung übernommen.
        #expect(try await world.areaIDs(of: newID) == [area])
        let estimates = try await world.estimates(of: newID)
        #expect(estimates.count == 1)
        #expect(estimates.first?.totalMinutes == 45)
        let newRecord = try #require(try await world.record(newID))
        #expect(newRecord.startedAt == nil, "kein startedAt")
        #expect(try await world.store.all(Earmark.self).filter { $0.itemID == newID }.isEmpty, "keine Vormerkung")
        #expect(try await world.store.all(BlockTask.self).filter { $0.taskItemID == newID }.isEmpty, "keine Blockverknüpfung")

        // Vorgänger: Sitzungsereignisse, Vormerkung, Blockverknüpfung und startedAt bleiben.
        #expect(try await world.store.all(SessionEvent.self) == eventsBefore)
        #expect(try await world.record(created.id)?.startedAt == startedAt)
        #expect(try await world.store.all(Earmark.self).filter { $0.itemID == created.id }.map(\.day) == [earmarkDay])
        let links = try await world.store.all(BlockTask.self)
        #expect(links.count == 1)
        #expect(links.first?.blockItemID == block && links.first?.taskItemID == created.id)

        // Über die Planung: 35 Minuten am erledigten Eintrag, 0 am neuen, das neue steht in «Offen».
        let snapshot = try await world.engine.refresh()
        let old = try #require(snapshot.items.first { $0.id == .record(created.id) }, "erledigtes Vorkommen in der Planung")
        #expect(old.bookedSeconds == 35 * 60)
        let next = try #require(snapshot.items.first { $0.id == .record(newID) }, "neues Vorkommen in der Planung")
        #expect(next.bookedSeconds == 0)
        #expect(next.kanban == .open)
        #expect(next.earmarks.isEmpty)
        #expect(next.estimateMinutes == 45)
        #expect(next.areaIDs.contains(area))
        #expect(next.reminder?.due == nextDue)
        #expect(next.reminder?.isCompleted == false)
    }
}
