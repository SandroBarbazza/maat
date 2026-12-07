import Foundation
import Testing
import MaatCore
import MaatFakes
import MaatUI

@Suite("WP_0014 TimerBarModel: Blockende, Hinweis und Verlängern", .timeLimit(.minutes(1)))
@MainActor
struct WP0014OverrunTests {
    @Test("Ohne isOverrun und vor Blockende und geplanter Dauer erscheint kein Hinweis")
    func noPromptBeforeOverrun() {
        let harness = WP0014Harness()
        harness.show(harness.plan.runningBlock(session: MaatID(), worked: 600, asOf: WP0014Fixtures.t0))
        #expect(harness.model.showsOverrunPrompt == false)
    }

    @Test("showsOverrunPrompt wird bei isOverrun gesetzt")
    func promptOnOverrun() {
        let harness = WP0014Harness()
        harness.show(harness.plan.runningBlock(
            session: MaatID(), worked: 3_600, asOf: harness.plan.blockEnd, overrun: true
        ))
        #expect(harness.model.showsOverrunPrompt)
    }

    @Test("showsOverrunPrompt auch bei abgelaufener Dauer einer spontanen Sitzung (isOverrun)")
    func promptOnOverrunOfSoloSession() {
        let harness = WP0014Harness()
        harness.show(harness.plan.runningSolo(session: MaatID(), worked: 1_500, overrun: true))
        #expect(harness.model.showsOverrunPrompt)
    }

    @Test("Der Hinweis stoppt nichts, pausiert nichts, erledigt nichts und verlängert nicht von selbst")
    func promptActsOnNothing() async {
        let harness = WP0014Harness()
        let overrun = harness.plan.runningBlock(
            session: MaatID(), worked: 3_600, asOf: harness.plan.blockEnd, overrun: true
        )
        harness.show(overrun)
        harness.world.clock.set(harness.plan.blockEnd.addingTimeInterval(1_800))
        _ = harness.model.elapsedSeconds(at: harness.plan.blockEnd.addingTimeInterval(1_800))
        _ = harness.model.remainingMinutes(at: harness.plan.blockEnd.addingTimeInterval(1_800))
        await settle()

        #expect(harness.model.showsOverrunPrompt)
        #expect(harness.timerControlCalls.isEmpty)
        #expect(harness.world.writing.calls.isEmpty)
        #expect(harness.world.rescheduling.calls.isEmpty)
        #expect(harness.navigation.sheet == nil)
        #expect(harness.model.state == overrun)
        #expect(harness.model.elapsedSeconds(at: harness.plan.blockEnd.addingTimeInterval(60)) == 3_660)
    }

    @Test("Blockende und Ablauf der Dauer über den Zustandsstrom rufen weder stop noch setCompleted")
    func overrunFromStreamActsOnNothing() async {
        let harness = WP0014Harness()
        let session = MaatID()
        let running = harness.plan.runningBlock(session: session, worked: 600, asOf: WP0014Fixtures.t0)
        harness.world.timer.stateValue = running
        let task = Task { await harness.model.start() }
        #expect(await harness.world.timer.states.waitForSubscribers(1))
        harness.world.timer.states.yield(running)

        let overrun = harness.plan.runningBlock(
            session: session, worked: 3_600, asOf: harness.plan.blockEnd, overrun: true
        )
        harness.world.timer.stateValue = overrun
        harness.world.clock.set(harness.plan.blockEnd)
        harness.world.timer.states.yield(overrun)
        #expect(await eventually { harness.model.showsOverrunPrompt })

        harness.world.clock.set(harness.plan.blockEnd.addingTimeInterval(1_800))
        await settle()

        #expect(harness.world.timer.count(.stop) == 0)
        #expect(harness.world.writing.count(.setCompleted) == 0)
        #expect(harness.timerControlCalls.isEmpty)
        #expect(harness.world.writing.calls.isEmpty)
        #expect(harness.model.state.phase == .running)

        task.cancel()
        await task.value
    }

    @Test("dismissOverrun blendet den Hinweis aus, ohne einen Dienst aufzurufen")
    func dismissHidesWithoutCalls() async {
        let harness = WP0014Harness()
        harness.show(harness.plan.runningBlock(
            session: MaatID(), worked: 3_600, asOf: harness.plan.blockEnd, overrun: true
        ))
        #expect(harness.model.showsOverrunPrompt)
        let callsBefore = harness.world.totalCallCount

        harness.model.dismissOverrun()
        await settle()

        #expect(harness.model.showsOverrunPrompt == false)
        #expect(harness.world.totalCallCount == callsBefore)
        #expect(harness.navigation.sheet == nil)
    }

    @Test("Nach dismissOverrun bleibt der Hinweis für diese Sitzung aus, auch bei weiteren Meldungen mit isOverrun")
    func dismissHoldsForSession() {
        let harness = WP0014Harness()
        let session = MaatID()
        harness.show(harness.plan.runningBlock(
            session: session, worked: 3_600, asOf: harness.plan.blockEnd, overrun: true
        ))
        harness.model.dismissOverrun()

        harness.show(harness.plan.pausedBlock(
            session: session, worked: 3_700, asOf: harness.plan.blockEnd.addingTimeInterval(100), overrun: true
        ))
        #expect(harness.model.showsOverrunPrompt == false)

        harness.show(harness.plan.runningBlock(
            session: session, active: harness.plan.taskB.id, worked: 3_700,
            asOf: harness.plan.blockEnd.addingTimeInterval(400), overrun: true
        ))
        #expect(harness.model.showsOverrunPrompt == false)
    }

    @Test("Bei einer neuen Sitzung ist der Hinweis wieder möglich")
    func newSessionCanPromptAgain() {
        let harness = WP0014Harness()
        harness.show(harness.plan.runningBlock(
            session: MaatID(), worked: 3_600, asOf: harness.plan.blockEnd, overrun: true
        ))
        harness.model.dismissOverrun()
        #expect(harness.model.showsOverrunPrompt == false)

        harness.show(.idle(asOf: harness.plan.blockEnd.addingTimeInterval(60)))
        harness.show(harness.plan.runningSolo(
            session: MaatID(), worked: 1_500, asOf: harness.plan.blockEnd.addingTimeInterval(1_600), overrun: true
        ))
        #expect(harness.model.showsOverrunPrompt)
    }

    // MARK: extend

    @Test("extend ruft extendBlock mit dem gewählten Ende; .extended: Hinweis weg, kein Sheet, nichts geschrieben")
    func extendExtended() async {
        let harness = WP0014Harness()
        harness.show(harness.plan.runningBlock(
            session: MaatID(), worked: 3_600, asOf: harness.plan.blockEnd, overrun: true
        ))
        #expect(harness.model.showsOverrunPrompt)
        let end = harness.plan.blockEnd.addingTimeInterval(1_200)
        harness.world.timer.extendAnswer = .extended(until: end)

        await harness.model.extend(until: end)

        #expect(harness.timerControlCalls == [.extendBlock(until: end)])
        #expect(harness.model.showsOverrunPrompt == false)
        #expect(harness.navigation.sheet == nil)
        #expect(harness.world.rescheduling.count(.apply) == 0)
        #expect(harness.world.writing.calls.isEmpty)
        #expect(harness.model.errorMessage == nil)
    }

    @Test("extend mit .needsReschedule(plan): navigation.sheet == .plan(plan), rescheduling.apply wird nicht aufgerufen, nichts geschrieben")
    func extendNeedsReschedule() async {
        let harness = WP0014Harness()
        harness.show(harness.plan.runningBlock(
            session: MaatID(), worked: 3_600, asOf: harness.plan.blockEnd, overrun: true
        ))
        let end = harness.plan.blockEnd.addingTimeInterval(1_800)
        let reschedule = harness.plan.reschedulePlan(until: end)
        harness.world.timer.extendAnswer = .needsReschedule(reschedule)

        await harness.model.extend(until: end)
        await settle()

        #expect(harness.navigation.sheet == .plan(reschedule))
        #expect(harness.world.timer.count(.extendBlock) == 1)
        #expect(harness.world.rescheduling.count(.apply) == 0)
        #expect(harness.world.writing.calls.isEmpty)
        #expect(harness.timerControlCalls == [.extendBlock(until: end)])
    }

    @Test("extend mit Fehler: errorMessage, kein Sheet, der Hinweis bleibt")
    func extendFailure() async {
        let harness = WP0014Harness()
        harness.show(harness.plan.runningBlock(
            session: MaatID(), worked: 3_600, asOf: harness.plan.blockEnd, overrun: true
        ))
        harness.world.timer.fail(.extendBlock, with: MaatError.invalidInput("Testfehler"))
        let end = harness.plan.blockEnd.addingTimeInterval(1_200)

        await harness.model.extend(until: end)

        #expect(harness.world.timer.count(.extendBlock) == 1)
        #expect(harness.model.errorMessage?.isEmpty == false)
        #expect(harness.navigation.sheet == nil)
        #expect(harness.model.showsOverrunPrompt)
        #expect(harness.world.rescheduling.calls.isEmpty)
        #expect(harness.world.writing.calls.isEmpty)
    }
}
