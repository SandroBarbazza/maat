import Foundation
import Testing
import MaatCore
import MaatFakes
import MaatUI

@Suite("WP_0012 KanbanModel: Brett, Auswahl, Zusammenfassung und Blockerhinweis", .timeLimit(.minutes(1)))
@MainActor
struct WP0012KanbanBoardTests {
    @Test("Ohne Auswahl: board entspricht Projections.kanban über alle Aufgaben, auch ohne Bereich")
    func boardWithoutSelection() {
        let harness = WP0012KanbanHarness()
        let snapshot = harness.plan.snapshot
        #expect(harness.model.selectedAreaIDs.isEmpty)
        #expect(harness.model.board == Projections.kanban(areaIDs: nil, in: snapshot))
        #expect(WP0012Fixtures.column(of: harness.plan.unassigned.id, in: harness.model.board) == .open)
        #expect(harness.model.errorMessage == nil)
    }

    @Test("areas nennt die Bereiche des Snapshots")
    func areasFromSnapshot() {
        let harness = WP0012KanbanHarness()
        #expect(Set(harness.model.areas.map(\.id)) == [harness.plan.areaA.id, harness.plan.areaB.id])
    }

    @Test("Auswahl eines Bereichs: board entspricht Projections.kanban für diesen Bereich")
    func boardForOneArea() {
        let harness = WP0012KanbanHarness()
        let a = harness.plan.areaA.id
        harness.model.select([a])
        #expect(harness.model.selectedAreaIDs == [a])
        #expect(harness.model.board == Projections.kanban(areaIDs: [a], in: harness.plan.snapshot))
        #expect(WP0012Fixtures.column(of: harness.plan.unassigned.id, in: harness.model.board) == nil)
        #expect(WP0012Fixtures.column(of: harness.plan.blockedTask.id, in: harness.model.board) == nil)
    }

    @Test("Auswahl zurücksetzen: wieder alle Aufgaben")
    func clearingSelection() {
        let harness = WP0012KanbanHarness()
        harness.model.select([harness.plan.areaB.id])
        harness.model.select([])
        #expect(harness.model.selectedAreaIDs.isEmpty)
        #expect(harness.model.board == Projections.kanban(areaIDs: nil, in: harness.plan.snapshot))
    }

    @Test("Die Auswahl bleibt bei einem neuen Snapshot erhalten")
    func selectionSurvivesNewSnapshot() {
        let harness = WP0012KanbanHarness()
        let b = harness.plan.areaB.id
        harness.model.select([b])
        var plan = harness.plan
        plan.sharedTask.title = "Übung 2 überarbeiten"
        harness.model.apply(plan.snapshot)
        #expect(harness.model.selectedAreaIDs == [b])
        #expect(harness.model.board == Projections.kanban(areaIDs: [b], in: plan.snapshot))
    }

    @Test("Aufgabe in zwei Bereichen: bei Auswahl beider einmal auf dem Brett, einmal in Anzahl und Zeit (P3)")
    func sharedTaskCountsOnce() throws {
        let world = UITestEnvironment()
        let a = UIFixtures.area("Bereich Alpha", sortIndex: 0)
        let b = UIFixtures.area("Bereich Beta", sortIndex: 1)
        let shared = WP0012Fixtures.task("Übung 2 lösen", column: .inProgress, areas: [a.id, b.id], booked: 2_100)
        let onlyA = WP0012Fixtures.task("Skript lesen", column: .open, areas: [a.id])
        let snapshot = UIFixtures.snapshot(areas: [a, b], items: [shared, onlyA])
        world.reading.snapshotValue = snapshot
        let model = KanbanModel(environment: world.environment, navigation: world.makeNavigation())
        model.apply(snapshot)
        model.select([a.id, b.id])

        let cards = WP0012Fixtures.cards(model.board)
        #expect(cards.filter { $0.id == shared.id }.count == 1)
        #expect(cards.count == 2)
        let summary = try #require(model.summary)
        #expect(summary.openTaskCount == 2)
        #expect(summary.bookedSeconds == 2_100)
        #expect(summary.tasks.filter { $0.id == shared.id }.count == 1)
    }

    @Test("summary entspricht Projections.overview für die Auswahl, einschliesslich Zeit gelöschter Einträge")
    func summaryForSelection() throws {
        let harness = WP0012KanbanHarness()
        let selection: Set<MaatID> = [harness.plan.areaA.id, harness.plan.areaB.id]
        harness.model.select(selection)
        let summary = try #require(harness.model.summary)
        #expect(summary == Projections.overview(areaIDs: selection, in: harness.plan.snapshot))
        #expect(summary.areaIDs == selection)
        #expect(summary.history.contains { $0.id == harness.plan.deleted.id })
    }

    @Test("Neuer Snapshot mit geändertem Titel: dieselbe Karte in derselben Spalte mit neuem Titel (P2)")
    func renamedTaskKeepsCard() throws {
        let harness = WP0012KanbanHarness()
        let id = harness.plan.sharedTask.id
        #expect(WP0012Fixtures.column(of: id, in: harness.model.board) == .inProgress)

        var plan = harness.plan
        plan.sharedTask.title = "Übung 2 abgeben"
        plan.sharedTask.reminder?.title = "Übung 2 abgeben"
        harness.model.apply(plan.snapshot)

        let cards = WP0012Fixtures.cards(harness.model.board).filter { $0.id == id }
        let card = try #require(cards.first)
        #expect(cards.count == 1)
        #expect(card.title == "Übung 2 abgeben")
        #expect(WP0012Fixtures.column(of: id, in: harness.model.board) == .inProgress)
        #expect(harness.model.board == Projections.kanban(areaIDs: nil, in: plan.snapshot))
    }

    @Test("blockerText nennt die Titel der offenen Voraussetzungen im Format «Wartet auf: A, B»")
    func blockerTextNamesPrerequisites() {
        let harness = WP0012KanbanHarness()
        #expect(harness.model.blockerText(for: harness.plan.blockedTask) == "Wartet auf: Daten sammeln, Vorlage holen")
    }

    @Test("blockerText bleibt bei begonnener, weiterhin geblockter Aufgabe vorhanden (P9)")
    func blockerTextForStartedTask() throws {
        let harness = WP0012KanbanHarness()
        let item = harness.plan.startedBlocked
        #expect(WP0012Fixtures.column(of: item.id, in: harness.model.board) == .inProgress)
        let text = try #require(harness.model.blockerText(for: item))
        #expect(text.contains("Daten sammeln"))
    }

    @Test("blockerText ohne Blocker: nil")
    func blockerTextWithoutBlockers() {
        let harness = WP0012KanbanHarness()
        #expect(harness.model.blockerText(for: harness.plan.openTask) == nil)
        #expect(harness.model.blockerText(for: harness.plan.sharedTask) == nil)
        #expect(harness.model.blockerText(for: harness.plan.doneTask) == nil)
    }

    @Test("apply, select und blockerText rufen keinen schreibenden Dienst und keinen Timer")
    func readingDoesNotWrite() {
        let harness = WP0012KanbanHarness()
        harness.model.select([harness.plan.areaA.id])
        _ = harness.model.blockerText(for: harness.plan.blockedTask)
        _ = harness.model.canMove(harness.plan.openTask, to: .inProgress)
        #expect(harness.world.writing.calls.isEmpty)
        #expect(harness.world.timer.calls.isEmpty)
    }
}
