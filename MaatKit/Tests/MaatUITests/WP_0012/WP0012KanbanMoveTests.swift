import Foundation
import Testing
import MaatCore
import MaatFakes
import MaatUI

@Suite("WP_0012 KanbanModel: erlaubte Züge, Beginnen, Abhaken, Timer und Fehler", .timeLimit(.minutes(1)))
@MainActor
struct WP0012KanbanMoveTests {
    @MainActor
    private struct Setup {
        let world: UITestEnvironment
        let navigation: NavigationModel
        let model: KanbanModel
        let plan: WP0012ColumnPlan

        init() {
            world = UITestEnvironment()
            navigation = world.makeNavigation()
            plan = WP0012ColumnPlan()
            world.reading.snapshotValue = plan.snapshot
            model = KanbanModel(environment: world.environment, navigation: navigation)
            model.apply(plan.snapshot)
        }

        func card(_ column: KanbanColumn) throws -> PlanItem {
            try #require(plan.byColumn[column])
        }
    }

    private static func expectedCall(_ move: WP0012Move, id: PlanItemID) -> PlanningWritingDouble.Call {
        switch (move.from, move.to) {
        case (_, .inProgress) where move.from != .done:
            .startManually(id)
        case (_, .done):
            .setCompleted(id, true)
        default:
            .setCompleted(id, false)
        }
    }

    @Test("canMove: erlaubte Züge", arguments: WP0012Move.allowed)
    func canMoveAllowed(_ move: WP0012Move) throws {
        let setup = Setup()
        #expect(setup.model.canMove(try setup.card(move.from), to: move.to))
    }

    @Test("canMove: unerlaubte Züge, u. a. nach «Geblockt» und von «In Arbeit» nach «Offen»", arguments: WP0012Move.forbidden)
    func canMoveForbidden(_ move: WP0012Move) throws {
        let setup = Setup()
        #expect(!setup.model.canMove(try setup.card(move.from), to: move.to))
    }

    @Test("move bei erlaubtem Zug: genau der eine vorgesehene Aufruf, kein Timer", arguments: WP0012Move.allowed)
    func moveAllowedCallsExactlyOne(_ move: WP0012Move) async throws {
        let setup = Setup()
        let item = try setup.card(move.from)
        await setup.model.move(item.id, to: move.to)
        await settle()
        #expect(setup.world.writing.calls == [Self.expectedCall(move, id: item.id)])
        #expect(setup.world.timer.calls.isEmpty)
        #expect(setup.model.errorMessage == nil)
    }

    @Test("move bei unerlaubtem Zug: kein Aufruf, Brett unverändert", arguments: WP0012Move.forbidden)
    func moveForbiddenCallsNothing(_ move: WP0012Move) async throws {
        let setup = Setup()
        let before = setup.model.board
        let item = try setup.card(move.from)
        await setup.model.move(item.id, to: move.to)
        await settle()
        #expect(setup.world.writing.calls.isEmpty)
        #expect(setup.world.timer.calls.isEmpty)
        #expect(setup.model.board == before)
    }

    @Test("Erfolgreicher Zug ohne neuen Snapshot: das Brett zeigt weiter den gemeldeten Stand (keine eigene Spaltenwahl)")
    func moveIsNotOptimistic() async throws {
        let setup = Setup()
        let before = setup.model.board
        let item = try setup.card(.open)
        await setup.model.move(item.id, to: .done)
        await settle()
        #expect(setup.world.writing.calls == [.setCompleted(item.id, true)])
        #expect(setup.model.board == before)
        #expect(WP0012Fixtures.column(of: item.id, in: setup.model.board) == .open)
    }

    @Test("Nach dem Zug zeigt der nächste Snapshot die Karte in der abgeleiteten Spalte")
    func columnFollowsSnapshot() async throws {
        let setup = Setup()
        let item = try setup.card(.blocked)
        await setup.model.move(item.id, to: .inProgress)
        var plan = setup.plan
        plan.byColumn[.blocked]?.kanban = .inProgress
        setup.model.apply(plan.snapshot)
        #expect(WP0012Fixtures.column(of: item.id, in: setup.model.board) == .inProgress)
        let moved = try #require(WP0012Fixtures.cards(setup.model.board).first { $0.id == item.id })
        #expect(setup.model.blockerText(for: moved) != nil)
    }

    @Test("begin auf einer geblockten Aufgabe ruft startManually (P9)")
    func beginBlocked() async throws {
        let setup = Setup()
        let item = try setup.card(.blocked)
        await setup.model.begin(item.id)
        await settle()
        #expect(setup.world.writing.calls == [.startManually(item.id)])
        #expect(setup.world.timer.calls.isEmpty)
    }

    @Test("begin auf einer offenen Aufgabe ruft startManually")
    func beginOpen() async throws {
        let setup = Setup()
        let item = try setup.card(.open)
        await setup.model.begin(item.id)
        await settle()
        #expect(setup.world.writing.calls == [.startManually(item.id)])
    }

    @Test("toggleCompleted: offene Aufgabe wird abgehakt, erledigte wieder geöffnet")
    func toggleCompleted() async throws {
        let setup = Setup()
        let open = try setup.card(.open)
        let done = try setup.card(.done)
        await setup.model.toggleCompleted(open.id)
        #expect(setup.world.writing.calls == [.setCompleted(open.id, true)])
        setup.world.writing.resetCalls()
        await setup.model.toggleCompleted(done.id)
        await settle()
        #expect(setup.world.writing.calls == [.setCompleted(done.id, false)])
    }

    @Test("Abhaken der letzten Unteraufgabe hakt die übergeordnete Aufgabe nicht ab")
    func parentIsNeverCompletedWithChild() async throws {
        let world = UITestEnvironment()
        var parent = WP0012Fixtures.task("Projekt abgeben", column: .inProgress)
        var childDone = WP0012Fixtures.task("Tests schreiben", column: .done)
        var childOpen = WP0012Fixtures.task("Tests korrigieren", column: .open)
        parent.children = [childDone.id, childOpen.id]
        parent.progress = ItemProgress(done: 1, total: 2)
        childDone.parent = parent.id
        childOpen.parent = parent.id
        let snapshot = UIFixtures.snapshot(items: [parent, childDone, childOpen])
        world.reading.snapshotValue = snapshot
        let model = KanbanModel(environment: world.environment, navigation: world.makeNavigation())
        model.apply(snapshot)

        await model.toggleCompleted(childOpen.id)
        await settle()
        #expect(world.writing.calls == [.setCompleted(childOpen.id, true)])

        world.writing.resetCalls()
        await model.move(childOpen.id, to: .done)
        await settle()
        #expect(world.writing.calls == [.setCompleted(childOpen.id, true)])
    }

    @Test("startTimer ruft timer.start(.task(id), plannedMinutes: nil) und schreibt nichts")
    func startTimer() async throws {
        let setup = Setup()
        let item = try setup.card(.open)
        await setup.model.startTimer(item.id)
        await settle()
        #expect(setup.world.timer.calls == [.start(.task(item.id), plannedMinutes: nil)])
        #expect(setup.world.writing.calls.isEmpty)
    }

    @Test("Fehler des Timers: errorMessage gesetzt, Brett unverändert")
    func timerFailure() async throws {
        let setup = Setup()
        let before = setup.model.board
        setup.world.timer.fail(.start, with: DoubleError("Timer nicht verfügbar"))
        await setup.model.startTimer(try setup.card(.open).id)
        #expect(setup.model.errorMessage?.isEmpty == false)
        #expect(setup.model.board == before)
    }

    @Test("open öffnet den Editor für die Karte")
    func openShowsEditor() throws {
        let setup = Setup()
        let item = try setup.card(.blocked)
        setup.model.open(item.id)
        #expect(setup.navigation.sheet == .editor(.edit(item.id)))
        #expect(setup.world.writing.calls.isEmpty)
    }

    @Test("Fehler readOnly bei begin: errorMessage gesetzt, Brett unverändert")
    func beginReadOnlyFailure() async throws {
        let setup = Setup()
        let before = setup.model.board
        let item = try setup.card(.blocked)
        setup.world.writing.fail(.startManually, with: MaatError.readOnly(calendarID: "liste-1"))
        await setup.model.begin(item.id)
        #expect(setup.world.writing.calls == [.startManually(item.id)])
        #expect(setup.model.errorMessage?.isEmpty == false)
        #expect(setup.model.board == before)
        #expect(WP0012Fixtures.column(of: item.id, in: setup.model.board) == .blocked)
    }

    @Test("Fehler beim Abhaken über move: errorMessage gesetzt, Brett unverändert")
    func moveToDoneFailure() async throws {
        let setup = Setup()
        let before = setup.model.board
        let item = try setup.card(.inProgress)
        setup.world.writing.fail(.setCompleted, with: MaatError.readOnly(calendarID: "liste-1"))
        await setup.model.move(item.id, to: .done)
        #expect(setup.model.errorMessage?.isEmpty == false)
        #expect(setup.model.board == before)
        #expect(WP0012Fixtures.column(of: item.id, in: setup.model.board) == .inProgress)
    }

    @Test("Fehler beim Wiederöffnen über toggleCompleted: errorMessage gesetzt, Brett unverändert")
    func toggleFailure() async throws {
        let setup = Setup()
        let before = setup.model.board
        let item = try setup.card(.done)
        setup.world.writing.fail(.setCompleted, with: DoubleError("Speichern abgelehnt"))
        await setup.model.toggleCompleted(item.id)
        #expect(setup.model.errorMessage?.isEmpty == false)
        #expect(setup.model.board == before)
        #expect(WP0012Fixtures.column(of: item.id, in: setup.model.board) == .done)
    }
}
