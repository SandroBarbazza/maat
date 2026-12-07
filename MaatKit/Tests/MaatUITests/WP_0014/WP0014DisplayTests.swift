import Foundation
import Testing
import MaatCore
import MaatFakes
import MaatUI

@Suite("WP_0014 TimerBarModel: Anzeige von Zeit, Titeln, Checkliste und Rest", .timeLimit(.minutes(1)))
@MainActor
struct WP0014DisplayTests {
    // MARK: elapsedSeconds

    @Test("elapsedSeconds: im Zustand running wächst der Wert mit now ab state.asOf; der Dienst wird nicht befragt")
    func elapsedGrowsWhileRunning() async {
        let harness = WP0014Harness()
        harness.show(harness.plan.runningBlock(session: MaatID(), worked: 600, asOf: WP0014Fixtures.t0))
        harness.world.timer.resetCalls()

        #expect(harness.model.elapsedSeconds(at: WP0014Fixtures.t0) == 600)
        #expect(harness.model.elapsedSeconds(at: WP0014Fixtures.at(90)) == 690)
        #expect(harness.model.elapsedSeconds(at: WP0014Fixtures.at(3_600)) == 4_200)
        await settle()
        #expect(harness.world.timer.calls.isEmpty)
    }

    @Test("elapsedSeconds: pausiert bleibt der Wert bei workedSeconds stehen")
    func elapsedStandsWhilePaused() {
        let harness = WP0014Harness()
        harness.show(harness.plan.pausedBlock(session: MaatID(), worked: 600, asOf: WP0014Fixtures.t0))

        #expect(harness.model.elapsedSeconds(at: WP0014Fixtures.t0) == 600)
        #expect(harness.model.elapsedSeconds(at: WP0014Fixtures.at(90)) == 600)
        #expect(harness.model.elapsedSeconds(at: WP0014Fixtures.at(7_200)) == 600)
    }

    @Test("elapsedSeconds: im Leerlauf bleibt der Wert stehen")
    func elapsedStandsWhileIdle() {
        let harness = WP0014Harness()
        harness.show(.idle(asOf: WP0014Fixtures.t0))

        #expect(harness.model.elapsedSeconds(at: WP0014Fixtures.t0) == 0)
        #expect(harness.model.elapsedSeconds(at: WP0014Fixtures.at(90)) == 0)
        #expect(harness.model.elapsedSeconds(at: WP0014Fixtures.at(3_600)) == 0)
    }

    @Test("elapsedSeconds: jede Zustandsmeldung ersetzt die Basis; nach Pause zählt die gemeldete Zeit, nicht die lokal gezählte")
    func elapsedRebasesOnEachState() {
        let harness = WP0014Harness()
        let session = MaatID()
        harness.show(harness.plan.runningBlock(session: session, worked: 600, asOf: WP0014Fixtures.t0))
        #expect(harness.model.elapsedSeconds(at: WP0014Fixtures.at(100)) == 700)

        harness.show(harness.plan.pausedBlock(session: session, worked: 690, asOf: WP0014Fixtures.at(100)))
        #expect(harness.model.elapsedSeconds(at: WP0014Fixtures.at(500)) == 690)

        harness.show(harness.plan.runningBlock(session: session, worked: 690, asOf: WP0014Fixtures.at(400)))
        #expect(harness.model.elapsedSeconds(at: WP0014Fixtures.at(460)) == 750)
    }

    // MARK: Zustand nach Neustart und Titel

    @Test("Nach Neustart: laufende Sitzung zeigt Titel und Zeit aus dem gemeldeten Zustand (Pausen zählen nicht)")
    func restartShowsServiceState() {
        let harness = WP0014Harness()
        // Sitzung seit 45 Minuten, davon 10 Minuten Pause: gemeldet sind 35 Minuten Arbeit.
        let state = WP0014Fixtures.state(
            .running, session: MaatID(), block: harness.plan.block.id, active: harness.plan.taskA.id,
            startedAt: WP0014Fixtures.at(-2_700), worked: 2_100, asOf: WP0014Fixtures.t0,
            planned: 50, blockEnd: harness.plan.blockEnd
        )
        harness.show(state)

        #expect(harness.model.state == state)
        #expect(harness.model.activeTitle == harness.plan.taskA.title)
        #expect(harness.model.blockTitle == harness.plan.block.title)
        #expect(harness.model.elapsedSeconds(at: WP0014Fixtures.t0) == 2_100)
        #expect(harness.model.elapsedSeconds(at: WP0014Fixtures.at(60)) == 2_160)
    }

    @Test("Titel stimmen auch, wenn der Zustand vor dem Planungsstand eintrifft")
    func titlesWhenStateArrivesFirst() {
        let harness = WP0014Harness(applySnapshot: false)
        harness.show(harness.plan.runningBlock(session: MaatID()))
        harness.model.apply(harness.plan.snapshot)

        #expect(harness.model.activeTitle == harness.plan.taskA.title)
        #expect(harness.model.blockTitle == harness.plan.block.title)
        #expect(harness.model.estimateMinutes == 60)
        #expect(harness.model.bookedSeconds == 2_100)
    }

    @Test("Spontane Sitzung auf einer Aufgabe: Titel, Schätzung und Gebuchtes der Aufgabe, kein Blocktitel")
    func soloSessionShowsTask() {
        let harness = WP0014Harness()
        harness.show(harness.plan.runningSolo(session: MaatID()))

        #expect(harness.model.activeTitle == harness.plan.solo.title)
        #expect(harness.model.blockTitle == nil)
        #expect(harness.model.estimateMinutes == 45)
        #expect(harness.model.bookedSeconds == 600)
    }

    @Test("Block ohne aktive Aufgabe: Blocktitel, aber kein Aufgabentitel, keine Schätzung, nichts gebucht, kein Rest")
    func blockWithoutTask() {
        let harness = WP0014Harness()
        harness.show(harness.plan.runningBlock(session: MaatID(), withoutTask: true))

        #expect(harness.model.blockTitle == harness.plan.block.title)
        #expect(harness.model.activeTitle == nil)
        #expect(harness.model.estimateMinutes == nil)
        #expect(harness.model.bookedSeconds == 0)
        #expect(harness.model.remainingMinutes(at: WP0014Fixtures.t0) == nil)
    }

    @Test("Nach dem Stopp (Leerlauf) zeigt das Modell keine Titel der vorherigen Sitzung mehr")
    func idleClearsTitles() {
        let harness = WP0014Harness()
        harness.show(harness.plan.runningBlock(session: MaatID()))
        #expect(harness.model.activeTitle == harness.plan.taskA.title)

        let idle = TimerState.idle(asOf: WP0014Fixtures.at(120))
        harness.show(idle)

        #expect(harness.model.state == idle)
        #expect(harness.model.activeTitle == nil)
        #expect(harness.model.blockTitle == nil)
        #expect(harness.model.elapsedSeconds(at: WP0014Fixtures.at(600)) == 0)
    }

    @Test("Ein neuer Snapshot mit geändertem Titel der aktiven Aufgabe aktualisiert activeTitle")
    func newSnapshotUpdatesActiveTitle() {
        let harness = WP0014Harness()
        harness.show(harness.plan.runningBlock(session: MaatID()))
        #expect(harness.model.activeTitle == harness.plan.taskA.title)

        var renamed = harness.plan
        renamed.taskA.title = "Übung 3 abgeben"
        harness.model.apply(renamed.snapshot)

        #expect(harness.model.activeTitle == "Übung 3 abgeben")
        #expect(harness.model.blockTitle == harness.plan.block.title)
    }

    // MARK: Checkliste

    @Test("checklist nennt die Aufgaben des laufenden Blocks")
    func checklistListsBlockTasks() {
        let harness = WP0014Harness()
        harness.show(harness.plan.runningBlock(session: MaatID()))

        let expected = [harness.plan.taskA.id, harness.plan.taskB.id, harness.plan.taskC.id]
        #expect(harness.model.checklist.map(\.id) == expected)
        #expect(harness.model.checklist.map(\.title) == [harness.plan.taskA.title, harness.plan.taskB.title, harness.plan.taskC.title])
    }

    @Test("checklist folgt einem neuen Snapshot des Blocks")
    func checklistFollowsSnapshot() {
        let harness = WP0014Harness()
        harness.show(harness.plan.runningBlock(session: MaatID()))

        var changed = harness.plan
        changed.block.checklist = [changed.taskA.id, changed.taskC.id]
        changed.taskB.blocks = []
        harness.model.apply(changed.snapshot)

        #expect(harness.model.checklist.map(\.id) == [harness.plan.taskA.id, harness.plan.taskC.id])
    }

    @Test("checklist ist leer bei einer Sitzung ohne Block")
    func checklistEmptyWithoutBlock() {
        let harness = WP0014Harness()
        harness.show(harness.plan.runningBlock(session: MaatID()))
        #expect(!harness.model.checklist.isEmpty)

        harness.show(harness.plan.runningSolo(session: MaatID()))
        #expect(harness.model.checklist.isEmpty)
    }

    // MARK: Schätzung, Gebuchtes, Rest

    @Test("remainingMinutes: Schätzung 60, gebucht 35 Minuten → 25; Gebuchtes und Schätzung der aktiven Aufgabe")
    func remainingIsEstimateMinusBooked() {
        let harness = WP0014Harness()
        // Pausiert: Die 35 Minuten dieser Sitzung sind im Gebuchten bereits enthalten.
        harness.show(harness.plan.pausedBlock(session: MaatID(), worked: 2_100))

        #expect(harness.model.estimateMinutes == 60)
        #expect(harness.model.bookedSeconds == 2_100)
        #expect(harness.model.remainingMinutes(at: WP0014Fixtures.t0) == 25)
        #expect(harness.model.remainingMinutes(at: WP0014Fixtures.at(3_600)) == 25)
    }

    @Test("remainingMinutes: bei Überschreitung 0, nie negativ")
    func remainingNeverNegative() {
        let harness = WP0014Harness(plan: WP0014Plan(estimateA: 60, bookedA: 4_200))
        harness.show(harness.plan.pausedBlock(session: MaatID(), worked: 4_200))
        #expect(harness.model.remainingMinutes(at: WP0014Fixtures.t0) == 0)

        harness.show(harness.plan.runningBlock(session: MaatID(), worked: 4_200, asOf: WP0014Fixtures.t0))
        let later = harness.model.remainingMinutes(at: WP0014Fixtures.at(7_200))
        #expect(later == 0)
    }

    @Test("remainingMinutes: ohne Schätzung nil")
    func remainingNilWithoutEstimate() {
        let harness = WP0014Harness()
        harness.show(harness.plan.pausedBlock(session: MaatID(), active: harness.plan.taskB.id, worked: 300))

        #expect(harness.model.activeTitle == harness.plan.taskB.title)
        #expect(harness.model.estimateMinutes == nil)
        #expect(harness.model.remainingMinutes(at: WP0014Fixtures.t0) == nil)
    }

    @Test("Schätzung und Gebuchtes folgen einem neuen Snapshot")
    func estimateFollowsSnapshot() {
        let harness = WP0014Harness()
        harness.show(harness.plan.pausedBlock(session: MaatID(), worked: 2_100))
        #expect(harness.model.remainingMinutes(at: WP0014Fixtures.t0) == 25)

        var changed = harness.plan
        changed.taskA.estimateMinutes = 95
        harness.model.apply(changed.snapshot)

        #expect(harness.model.estimateMinutes == 95)
        #expect(harness.model.remainingMinutes(at: WP0014Fixtures.t0) == 60)
    }
}
