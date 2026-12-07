import Foundation
import MaatCore
import MaatFakes
import MaatUI

/// Synthetische Einträge und Timerzustände für die Tests von WP_0014. Nur erfundene, generische Inhalte.
enum WP0014Fixtures {
    /// Bezugszeitpunkt: Montag, 7. Dezember 2026, 08:00 (Europe/Zurich), zugleich die Zeit der Testuhr.
    static let t0 = UIFixtures.referenceDate

    /// `t0` plus `seconds` Sekunden.
    static func at(_ seconds: Int) -> Date {
        t0.addingTimeInterval(TimeInterval(seconds))
    }

    static func state(
        _ phase: TimerState.Phase,
        session: MaatID? = nil,
        block: PlanItemID? = nil,
        active: PlanItemID? = nil,
        startedAt: Date? = nil,
        worked: Int,
        asOf: Date = t0,
        planned: Int? = nil,
        blockEnd: Date? = nil,
        overrun: Bool = false
    ) -> TimerState {
        TimerState(
            phase: phase,
            sessionID: session,
            block: block,
            activeTask: active,
            startedAt: startedAt,
            workedSeconds: worked,
            asOf: asOf,
            plannedMinutes: planned,
            blockEnd: blockEnd,
            isOverrun: overrun
        )
    }
}

/// Ein Arbeitsblock mit drei Aufgaben in der Checkliste und eine Aufgabe ohne Block.
struct WP0014Plan {
    var block: PlanItem
    var taskA: PlanItem
    var taskB: PlanItem
    var taskC: PlanItem
    var solo: PlanItem

    /// Block 08:00–09:00. Aufgabe A: Schätzung 60, gebucht 35 Minuten. B: ohne Schätzung. C: Schätzung 30, gebucht 0.
    /// Aufgabe ohne Block: Schätzung 45, gebucht 10 Minuten.
    init(
        estimateA: Int? = 60,
        bookedA: Int = 2_100,
        titleA: String = "Übung 3 lösen"
    ) {
        let blockID = PlanItemID.record(MaatID())
        let idA = PlanItemID.record(MaatID())
        let idB = PlanItemID.record(MaatID())
        let idC = PlanItemID.record(MaatID())

        var block = UIFixtures.planItem(
            "Lernblock Statistik", id: blockID, entity: .event, calendarID: "kalender-1", isWorkBlock: true
        )
        block.checklist = [idA, idB, idC]
        self.block = block

        var taskA = UIFixtures.planItem(
            titleA, id: idA, kanban: .inProgress, estimateMinutes: estimateA, bookedSeconds: bookedA
        )
        taskA.blocks = [blockID]
        self.taskA = taskA

        var taskB = UIFixtures.planItem("Skript lesen", id: idB, kanban: .open)
        taskB.blocks = [blockID]
        self.taskB = taskB

        var taskC = UIFixtures.planItem(
            "Zusammenfassung", id: idC, kanban: .open, estimateMinutes: 30, bookedSeconds: 0
        )
        taskC.blocks = [blockID]
        self.taskC = taskC

        self.solo = UIFixtures.planItem(
            "Bericht schreiben", id: .record(MaatID()), kanban: .inProgress, estimateMinutes: 45, bookedSeconds: 600
        )
    }

    var items: [PlanItem] { [block, taskA, taskB, taskC, solo] }

    var snapshot: PlanningSnapshot {
        UIFixtures.snapshot(items: items)
    }

    var blockStart: Date { WP0014Fixtures.t0 }
    var blockEnd: Date { WP0014Fixtures.at(3_600) }

    /// Laufende Blocksitzung, aktive Aufgabe `active` (Vorgabe A; `withoutTask`: ohne Aufgabe), 10 Minuten gearbeitet, 50 Minuten geplant, Blockende 09:00.
    func runningBlock(
        session: MaatID,
        active: PlanItemID? = nil,
        withoutTask: Bool = false,
        worked: Int = 600,
        asOf: Date = WP0014Fixtures.t0,
        overrun: Bool = false
    ) -> TimerState {
        let activeTask: PlanItemID? = withoutTask ? nil : (active ?? taskA.id)
        return WP0014Fixtures.state(
            .running, session: session, block: block.id, active: activeTask, startedAt: blockStart,
            worked: worked, asOf: asOf, planned: 50, blockEnd: blockEnd, overrun: overrun
        )
    }

    /// Pausierte Blocksitzung, aktive Aufgabe wie bei `runningBlock`.
    func pausedBlock(
        session: MaatID,
        active: PlanItemID? = nil,
        withoutTask: Bool = false,
        worked: Int = 600,
        asOf: Date = WP0014Fixtures.t0,
        overrun: Bool = false
    ) -> TimerState {
        let activeTask: PlanItemID? = withoutTask ? nil : (active ?? taskA.id)
        return WP0014Fixtures.state(
            .paused, session: session, block: block.id, active: activeTask, startedAt: blockStart,
            worked: worked, asOf: asOf, planned: 50, blockEnd: blockEnd, overrun: overrun
        )
    }

    /// Laufende spontane Sitzung auf der Aufgabe ohne Block, 25 Minuten geplant.
    func runningSolo(session: MaatID, worked: Int = 300, asOf: Date = WP0014Fixtures.t0, overrun: Bool = false) -> TimerState {
        WP0014Fixtures.state(
            .running, session: session, block: nil, active: solo.id, startedAt: WP0014Fixtures.at(-worked),
            worked: worked, asOf: asOf, planned: 25, blockEnd: nil, overrun: overrun
        )
    }

    /// Umplanung, die ein Verlängern bis 09:30 auslöst: der Block und ein verdrängter Folgeblock.
    func reschedulePlan(until end: Date) -> ReschedulePlan {
        let request = MoveRequest(moves: [BlockMove(item: block.id, newStart: blockStart, newEnd: end)])
        let followerOld = DateInterval(start: blockEnd, duration: 3_600)
        return ReschedulePlan(
            request: request,
            changes: [
                ProposedMove(
                    id: MaatID(), item: block.id, title: block.title,
                    old: DateInterval(start: blockStart, end: blockEnd),
                    new: DateInterval(start: blockStart, end: end),
                    cause: .requested, warnings: []
                ),
                ProposedMove(
                    id: MaatID(), item: .record(MaatID()), title: "Lerngruppe vorbereiten",
                    old: followerOld,
                    new: DateInterval(start: followerOld.start.addingTimeInterval(1_800), duration: 3_600),
                    cause: .displaced(byTitle: block.title), warnings: []
                ),
            ],
            conflicts: [
                .overlap(title: "Lerngruppe vorbereiten", interval: followerOld, isFixed: false),
            ]
        )
    }
}

/// Testumgebung aus Doubles mit Navigation und Modell. Der Planungsstand steht im Lese-Double
/// und ist dem Modell übergeben; der Zustand des Timer-Doubles ist der zuletzt mit `show` gezeigte.
@MainActor
struct WP0014Harness {
    let world: UITestEnvironment
    let navigation: NavigationModel
    let model: TimerBarModel
    let plan: WP0014Plan

    init(plan: WP0014Plan = WP0014Plan(), applySnapshot: Bool = true) {
        let world = UITestEnvironment()
        world.reading.snapshotValue = plan.snapshot
        let navigation = world.makeNavigation()
        self.world = world
        self.navigation = navigation
        self.plan = plan
        self.model = TimerBarModel(environment: world.environment, navigation: navigation)
        if applySnapshot {
            model.apply(plan.snapshot)
        }
    }

    /// Der Dienst meldet `state`, und das Modell erhält ihn.
    func show(_ state: TimerState) {
        world.timer.stateValue = state
        model.apply(state)
    }

    /// Steuerbefehle an den Timerdienst (ohne `state` und `updates`).
    var timerControlCalls: [TimerControllingDouble.Call] {
        world.timer.calls.filter { call in
            switch call {
            case .state, .updates:
                return false
            default:
                return true
            }
        }
    }
}
