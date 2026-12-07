import Foundation
import Testing
import MaatCore
import MaatFakes
import MaatUI

@Suite("WP_0012 AreaModel: Übersicht, Quellen, Verlauf und Aktionen eines Bereichs", .timeLimit(.minutes(1)))
@MainActor
struct WP0012AreaModelTests {
    @MainActor
    private struct Setup {
        let world: UITestEnvironment
        let navigation: NavigationModel
        let model: AreaModel
        let plan: WP0012AreaPlan

        init(apply: Bool = true) {
            world = UITestEnvironment()
            navigation = world.makeNavigation()
            plan = WP0012AreaPlan()
            world.reading.snapshotValue = plan.snapshot
            model = AreaModel(areaID: plan.area.id, environment: world.environment, navigation: navigation)
            if apply {
                model.apply(plan.snapshot)
            }
        }
    }

    @Test("apply: area und overview für genau diesen Bereich")
    func overviewForThisArea() throws {
        let setup = Setup()
        let x = setup.plan.area.id
        #expect(setup.model.area == setup.plan.area)
        let overview = try #require(setup.model.overview)
        #expect(overview == Projections.overview(areaIDs: [x], in: setup.plan.snapshot))
        #expect(overview.areaIDs == [x])
        #expect(overview.events.map(\.id) == [setup.plan.event.id])
        #expect(overview.deadlines.map(\.id) == [setup.plan.deadline.id])
        #expect(Set(overview.tasks.map(\.id)) == [setup.plan.task.id, setup.plan.sharedTask.id])
        #expect(setup.model.errorMessage == nil)
    }

    @Test("apply: history enthält gelöschte Einträge mit ihrer Zeit; Zeit zählt jede Identität einmal (P3)")
    func historyKeepsDeletedTime() throws {
        let setup = Setup()
        let overview = try #require(setup.model.overview)
        let deleted = try #require(overview.history.first { $0.id == setup.plan.deleted.id })
        #expect(deleted.bookedSeconds == 2_100)
        #expect(overview.history.count == 1)
        // 600 (Aufgabe) + 2_100 (geteilte Aufgabe) + 2_100 (gelöscht); die Aufgabe nur des anderen Bereichs zählt nicht.
        #expect(overview.bookedSeconds == 4_800)
    }

    @Test("apply: sources sind die mit dem Bereich verknüpften Kalender und Listen aus areaSources")
    func sourcesFromAreaSources() {
        let setup = Setup()
        #expect(Set(setup.model.sources.map(\.id)) == ["kal-a", "liste-b"])
        #expect(setup.model.sources.count == 2)
        #expect(setup.model.sources.allSatisfy { $0 == setup.plan.calendar($0.id) })
    }

    @Test("Bereich existiert nicht mehr: area == nil, kein Fehler")
    func missingArea() {
        let setup = Setup()
        let plan = setup.plan
        let other = plan.other
        let snapshot = UIFixtures.snapshot(
            calendars: plan.calendars, areas: [other],
            areaSources: plan.sources.filter { $0.areaID == other.id },
            items: [plan.otherOnly]
        )
        setup.model.apply(snapshot)
        #expect(setup.model.area == nil)
        #expect(setup.model.errorMessage == nil)
    }

    @Test("Unbekannter Bereich von Anfang an: area == nil, kein Fehler")
    func unknownAreaFromStart() {
        let world = UITestEnvironment()
        let plan = WP0012AreaPlan()
        let model = AreaModel(areaID: MaatID(), environment: world.environment, navigation: world.makeNavigation())
        model.apply(plan.snapshot)
        #expect(model.area == nil)
        #expect(model.errorMessage == nil)
    }

    @Test("newTask öffnet den Editor mit areaID und ohne Zeiten")
    func newTaskSeed() {
        let setup = Setup()
        setup.model.newTask()
        #expect(setup.navigation.sheet == .editor(.newTask(NewTaskSeed(areaID: setup.plan.area.id))))
        #expect(setup.world.writing.calls.isEmpty)
    }

    @Test("newEvent öffnet den Editor mit areaID, ohne Zeiten, ohne Arbeitsblock und ohne Aufgaben")
    func newEventSeed() {
        let setup = Setup()
        setup.model.newEvent()
        let seed = NewEventSeed(start: nil, end: nil, areaID: setup.plan.area.id, isWorkBlock: false, tasks: [])
        #expect(setup.navigation.sheet == .editor(.newEvent(seed)))
        #expect(setup.world.writing.calls.isEmpty)
    }

    @Test("open öffnet den Editor für den Eintrag")
    func openShowsEditor() {
        let setup = Setup()
        setup.model.open(setup.plan.event.id)
        #expect(setup.navigation.sheet == .editor(.edit(setup.plan.event.id)))
    }

    @Test("unassign ruft setAssignment(…, assigned: false) für diesen Bereich, sonst nichts")
    func unassignCallsAssignment() async {
        let setup = Setup()
        let id = setup.plan.sharedTask.id
        await setup.model.unassign(id)
        await settle()
        #expect(setup.world.writing.calls == [.setAssignment(id, areaID: setup.plan.area.id, assigned: false)])
        #expect(setup.model.errorMessage == nil)
    }

    @Test("unassign mit Fehler: errorMessage gesetzt, Übersicht unverändert")
    func unassignFailure() async {
        let setup = Setup()
        let before = setup.model.overview
        setup.world.writing.fail(.setAssignment, with: DoubleError("Speichern abgelehnt"))
        await setup.model.unassign(setup.plan.task.id)
        #expect(setup.model.errorMessage?.isEmpty == false)
        #expect(setup.model.overview == before)
    }

    @Test("toggleCompleted: offene Aufgabe abhaken; Fehler setzt errorMessage")
    func toggleCompleted() async {
        let setup = Setup()
        let id = setup.plan.task.id
        await setup.model.toggleCompleted(id)
        await settle()
        #expect(setup.world.writing.calls == [.setCompleted(id, true)])

        setup.world.writing.resetCalls()
        setup.world.writing.fail(.setCompleted, with: MaatError.readOnly(calendarID: "liste-b"))
        let before = setup.model.overview
        await setup.model.toggleCompleted(id)
        #expect(setup.model.errorMessage?.isEmpty == false)
        #expect(setup.model.overview == before)
    }
}
