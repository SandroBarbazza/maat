import Foundation
import Testing
import MaatCore
import MaatFakes
import MaatUI

@Suite("WP_0014 TimerBarModel: Abonnement von Timerzustand und Planungsstand", .timeLimit(.minutes(1)))
@MainActor
struct WP0014SubscriptionTests {
    @Test("start() abonniert timer.updates() und reading.updates(); Abbruch beendet beide Abonnements")
    func startSubscribesAndEndsOnCancel() async {
        let harness = WP0014Harness(applySnapshot: false)
        let task = Task { await harness.model.start() }

        #expect(await harness.world.timer.states.waitForSubscribers(1))
        #expect(await harness.world.reading.snapshots.waitForSubscribers(1))

        task.cancel()
        await task.value

        #expect(await eventually { harness.world.timer.states.activeSubscribers == 0 })
        #expect(await eventually { harness.world.reading.snapshots.activeSubscribers == 0 })
    }

    @Test("Nach Neustart: der vom Dienst gemeldete Zustand und der Planungsstand ergeben Titel und Zeit")
    func restartThroughSubscription() async {
        let harness = WP0014Harness(applySnapshot: false)
        let running = WP0014Fixtures.state(
            .running, session: MaatID(), block: harness.plan.block.id, active: harness.plan.taskA.id,
            startedAt: WP0014Fixtures.at(-2_700), worked: 2_100, asOf: WP0014Fixtures.t0,
            planned: 50, blockEnd: harness.plan.blockEnd
        )
        // Dienst und Ströme melden denselben Stand, damit ein zusätzliches Lesen beim Start nichts verfälscht.
        harness.world.timer.stateValue = running
        let task = Task { await harness.model.start() }
        #expect(await harness.world.timer.states.waitForSubscribers(1))
        #expect(await harness.world.reading.snapshots.waitForSubscribers(1))

        harness.world.reading.snapshots.yield(harness.plan.snapshot)
        harness.world.timer.states.yield(running)

        #expect(await eventually {
            harness.model.state == running
                && harness.model.activeTitle == harness.plan.taskA.title
                && harness.model.blockTitle == harness.plan.block.title
        })
        #expect(harness.model.elapsedSeconds(at: WP0014Fixtures.t0) == 2_100)
        #expect(harness.model.elapsedSeconds(at: WP0014Fixtures.at(60)) == 2_160)
        #expect(harness.model.checklist.map(\.id) == [harness.plan.taskA.id, harness.plan.taskB.id, harness.plan.taskC.id])

        task.cancel()
        await task.value
    }

    @Test("Zustandswechsel aus timer.updates() werden übernommen; die Sekunden laufen lokal ohne Abfrage des Dienstes")
    func followsStateChanges() async {
        let harness = WP0014Harness()
        let session = MaatID()
        let running = harness.plan.runningBlock(session: session, worked: 600, asOf: WP0014Fixtures.t0)
        harness.world.timer.stateValue = running
        let task = Task { await harness.model.start() }
        #expect(await harness.world.timer.states.waitForSubscribers(1))
        #expect(await harness.world.reading.snapshots.waitForSubscribers(1))
        harness.world.timer.states.yield(running)
        #expect(await eventually { harness.model.state == running })

        let paused = harness.plan.pausedBlock(session: session, worked: 660, asOf: WP0014Fixtures.at(60))
        harness.world.timer.stateValue = paused
        harness.world.timer.states.yield(paused)
        #expect(await eventually { harness.model.state == paused })
        #expect(harness.model.elapsedSeconds(at: WP0014Fixtures.at(600)) == 660)

        let resumed = harness.plan.runningBlock(
            session: session, active: harness.plan.taskB.id, worked: 660, asOf: WP0014Fixtures.at(300)
        )
        harness.world.timer.stateValue = resumed
        harness.world.timer.states.yield(resumed)
        #expect(await eventually { harness.model.state == resumed })
        #expect(harness.model.activeTitle == harness.plan.taskB.title)

        await settle()
        harness.world.timer.resetCalls()
        #expect(harness.model.elapsedSeconds(at: WP0014Fixtures.at(310)) == 670)
        #expect(harness.model.elapsedSeconds(at: WP0014Fixtures.at(400)) == 760)
        await settle()
        #expect(harness.world.timer.calls.isEmpty)

        task.cancel()
        await task.value
    }

    @Test("Ein neuer Snapshot aus reading.updates() mit geändertem Titel aktualisiert activeTitle")
    func followsSnapshots() async {
        let harness = WP0014Harness()
        let running = harness.plan.runningBlock(session: MaatID())
        harness.world.timer.stateValue = running
        let task = Task { await harness.model.start() }
        #expect(await harness.world.timer.states.waitForSubscribers(1))
        #expect(await harness.world.reading.snapshots.waitForSubscribers(1))
        harness.world.timer.states.yield(running)
        harness.world.reading.snapshots.yield(harness.plan.snapshot)
        #expect(await eventually { harness.model.activeTitle == harness.plan.taskA.title })

        var renamed = harness.plan
        renamed.taskA.title = "Übung 3 abgeben"
        harness.world.reading.snapshotValue = renamed.snapshot
        harness.world.reading.snapshots.yield(renamed.snapshot)

        #expect(await eventually { harness.model.activeTitle == "Übung 3 abgeben" })

        task.cancel()
        await task.value
    }

    @Test("Nach dem Abbruch ändern weitere Meldungen nichts mehr")
    func nothingAfterCancel() async {
        let harness = WP0014Harness()
        let running = harness.plan.runningBlock(session: MaatID())
        harness.world.timer.stateValue = running
        let task = Task { await harness.model.start() }
        #expect(await harness.world.timer.states.waitForSubscribers(1))
        #expect(await harness.world.reading.snapshots.waitForSubscribers(1))
        harness.world.timer.states.yield(running)
        harness.world.reading.snapshots.yield(harness.plan.snapshot)
        #expect(await eventually {
            harness.model.state == running && harness.model.activeTitle == harness.plan.taskA.title
        })

        task.cancel()
        await task.value

        var renamed = harness.plan
        renamed.taskA.title = "Nach dem Abbruch"
        harness.world.timer.states.yield(.idle(asOf: WP0014Fixtures.at(900)))
        harness.world.reading.snapshots.yield(renamed.snapshot)
        await settle()

        #expect(harness.model.state == running)
        #expect(harness.model.activeTitle == harness.plan.taskA.title)
    }
}
