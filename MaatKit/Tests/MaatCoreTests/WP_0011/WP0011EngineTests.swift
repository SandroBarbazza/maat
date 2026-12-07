import Foundation
import Testing
import MaatCore
import MaatFakes

/// `PlanningEngine` ruft `maintain()` vor jedem Laden: der nächste Snapshot zeigt das neue Vorkommen.
@Suite("WP0011 Serienpflege über die PlanningEngine")
struct WP0011EngineTests {
    private let title = "Abfall rausstellen (Engine-Test)"

    @Test("Nach dem Abhaken von aussen zeigt der nächste Snapshot das neue Vorkommen mit Serie und Bereich", arguments: WP0011Scenario.all)
    func nextSnapshotShowsNewOccurrence(scenario: WP0011Scenario) async throws {
        let world = try await WP0011World.make(rollMode: scenario.rollMode)
        let area = try await world.addArea("Haushalt")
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
        let created = try await world.createSeriesTask(
            title, due: try WP0011Time.dayDue(2026, 12, 8), recurrence: recurrence, areaID: area
        )
        let initial = try await world.engine.refresh()
        #expect(initial.items.contains { $0.id == .record(created.id) }, "Voraussetzung: Vorkommen in der Planung")
        let writesBefore = await world.apple.writeCount()

        try await world.completeExternally(created.key, at: try WP0011Time.at(2026, 12, 9, 17, 0))
        world.set(try WP0011Time.at(2026, 12, 10, 8, 0))
        let snapshot = try await world.engine.refresh()

        let series = try #require(try await world.seriesRecord(created.seriesID))
        let newID = try #require(series.currentItemID)
        #expect(newID != created.id)
        let item = try #require(snapshot.items.first { $0.id == .record(newID) }, "neues Vorkommen im Snapshot")
        #expect(item.series?.seriesID == created.seriesID)
        #expect(item.series?.recurrence == recurrence)
        #expect(item.areaIDs.contains(area))
        #expect(item.reminder?.due == nextDue)
        #expect(item.reminder?.isCompleted == false)
        #expect(item.kanban == .open)
        let openOfSeries = snapshot.items.filter { $0.title == title && $0.reminder?.isCompleted == false }
        #expect(openOfSeries.count == 1, "genau ein offenes Vorkommen in der Planung")

        let appleWrites = await world.apple.writeCount() - writesBefore
        switch scenario {
        case .calendar:
            #expect(appleWrites == 0)
        case .afterCompletion:
            #expect(appleWrites == 1)
        }

        // Weitere Ladevorgänge ändern nichts mehr.
        let again = try await world.engine.refresh()
        #expect(again.items.filter { $0.title == title }.count == snapshot.items.filter { $0.title == title }.count)
        #expect(await world.apple.writeCount() - writesBefore == appleWrites)
    }
}
