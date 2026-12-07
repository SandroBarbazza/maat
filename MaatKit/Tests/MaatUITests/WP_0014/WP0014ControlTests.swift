import Foundation
import Testing
import MaatCore
import MaatFakes
import MaatUI

@Suite("WP_0014 TimerBarModel: Starten, Pausieren, Fortsetzen, Stoppen, Wechseln, Rest setzen", .timeLimit(.minutes(1)))
@MainActor
struct WP0014ControlTests {
    // MARK: startOn

    @Test("plannedMinutes ist frei wählbar, Vorgabe 25")
    func plannedMinutesDefault() {
        let harness = WP0014Harness()
        #expect(harness.model.plannedMinutes == 25)
        harness.model.plannedMinutes = 50
        #expect(harness.model.plannedMinutes == 50)
    }

    @Test("startOn einer Aufgabe ohne geplante Dauer ruft start(.task(id), plannedMinutes: nil)")
    func startOnTaskWithoutPlannedMinutes() async {
        let harness = WP0014Harness()
        harness.show(.idle(asOf: WP0014Fixtures.t0))

        await harness.model.startOn(harness.plan.solo.id, usePlannedMinutes: false)

        #expect(harness.timerControlCalls == [.start(.task(harness.plan.solo.id), plannedMinutes: nil)])
        #expect(harness.model.errorMessage == nil)
    }

    @Test("startOn einer Aufgabe mit geplanter Dauer übergibt die Vorgabe 25")
    func startOnTaskWithDefaultPlannedMinutes() async {
        let harness = WP0014Harness()
        harness.show(.idle(asOf: WP0014Fixtures.t0))

        await harness.model.startOn(harness.plan.taskA.id, usePlannedMinutes: true)

        #expect(harness.timerControlCalls == [.start(.task(harness.plan.taskA.id), plannedMinutes: 25)])
    }

    @Test("Frei wählbare Dauer: plannedMinutes = 50 wird übergeben")
    func startOnTaskWithChosenPlannedMinutes() async {
        let harness = WP0014Harness()
        harness.show(.idle(asOf: WP0014Fixtures.t0))
        harness.model.plannedMinutes = 50

        await harness.model.startOn(harness.plan.solo.id, usePlannedMinutes: true)

        #expect(harness.timerControlCalls == [.start(.task(harness.plan.solo.id), plannedMinutes: 50)])
    }

    @Test("Gewählte Dauer ohne usePlannedMinutes wird nicht übergeben")
    func chosenPlannedMinutesOnlyWhenAsked() async {
        let harness = WP0014Harness()
        harness.show(.idle(asOf: WP0014Fixtures.t0))
        harness.model.plannedMinutes = 50

        await harness.model.startOn(harness.plan.solo.id, usePlannedMinutes: false)

        #expect(harness.timerControlCalls == [.start(.task(harness.plan.solo.id), plannedMinutes: nil)])
    }

    @Test("startOn eines Arbeitsblocks ruft start(.block(id, activeTask: nil), …); Dauer nur bei usePlannedMinutes")
    func startOnWorkBlock() async {
        let harness = WP0014Harness()
        harness.show(.idle(asOf: WP0014Fixtures.t0))
        harness.model.plannedMinutes = 50

        await harness.model.startOn(harness.plan.block.id, usePlannedMinutes: false)
        await harness.model.startOn(harness.plan.block.id, usePlannedMinutes: true)

        #expect(harness.timerControlCalls == [
            .start(.block(harness.plan.block.id, activeTask: nil), plannedMinutes: nil),
            .start(.block(harness.plan.block.id, activeTask: nil), plannedMinutes: 50),
        ])
    }

    @Test("startOn: ein Fehler des Dienstes erscheint als errorMessage; die Anzeige bleibt beim tatsächlichen Zustand")
    func startOnFailure() async {
        let harness = WP0014Harness()
        let idle = TimerState.idle(asOf: WP0014Fixtures.t0)
        harness.show(idle)
        harness.world.timer.fail(.start, with: MaatError.invalidInput("Testfehler"))

        await harness.model.startOn(harness.plan.solo.id, usePlannedMinutes: true)

        #expect(harness.world.timer.count(.start) == 1)
        #expect(harness.model.errorMessage?.isEmpty == false)
        #expect(harness.model.state == idle)
        #expect(harness.model.elapsedSeconds(at: WP0014Fixtures.at(300)) == 0)
        #expect(harness.model.activeTitle == nil)
    }

    // MARK: pause, resume, stop

    @Test("pause ruft den Dienst genau einmal")
    func pauseCallsService() async {
        let harness = WP0014Harness()
        harness.show(harness.plan.runningBlock(session: MaatID()))

        await harness.model.pause()

        #expect(harness.timerControlCalls == [.pause])
        #expect(harness.model.errorMessage == nil)
    }

    @Test("resume ruft den Dienst genau einmal")
    func resumeCallsService() async {
        let harness = WP0014Harness()
        harness.show(harness.plan.pausedBlock(session: MaatID()))

        await harness.model.resume()

        #expect(harness.timerControlCalls == [.resume])
        #expect(harness.model.errorMessage == nil)
    }

    @Test("stop ruft den Dienst genau einmal und erledigt nichts")
    func stopCallsService() async {
        let harness = WP0014Harness()
        harness.show(harness.plan.runningBlock(session: MaatID()))

        await harness.model.stop()

        #expect(harness.timerControlCalls == [.stop])
        #expect(harness.world.writing.count(.setCompleted) == 0)
        #expect(harness.model.errorMessage == nil)
    }

    @Test("pause mit Fehler invalidInput: errorMessage, die Anzeige bleibt laufend wie gemeldet")
    func pauseFailure() async {
        let harness = WP0014Harness()
        let running = harness.plan.runningBlock(session: MaatID(), worked: 600, asOf: WP0014Fixtures.t0)
        harness.show(running)
        harness.world.timer.fail(.pause, with: MaatError.invalidInput("Testfehler"))

        await harness.model.pause()

        #expect(harness.world.timer.count(.pause) == 1)
        #expect(harness.model.errorMessage?.isEmpty == false)
        #expect(harness.model.state == running)
        #expect(harness.model.elapsedSeconds(at: WP0014Fixtures.at(60)) == 660)
    }

    @Test("resume mit Fehler invalidInput: errorMessage, die Anzeige bleibt pausiert wie gemeldet")
    func resumeFailure() async {
        let harness = WP0014Harness()
        let paused = harness.plan.pausedBlock(session: MaatID(), worked: 600, asOf: WP0014Fixtures.t0)
        harness.show(paused)
        harness.world.timer.fail(.resume, with: MaatError.invalidInput("Testfehler"))

        await harness.model.resume()

        #expect(harness.world.timer.count(.resume) == 1)
        #expect(harness.model.errorMessage?.isEmpty == false)
        #expect(harness.model.state == paused)
        #expect(harness.model.elapsedSeconds(at: WP0014Fixtures.at(60)) == 600)
    }

    @Test("stop mit Fehler invalidInput: errorMessage, die Sitzung wird weiter angezeigt")
    func stopFailure() async {
        let harness = WP0014Harness()
        let running = harness.plan.runningBlock(session: MaatID(), worked: 600, asOf: WP0014Fixtures.t0)
        harness.show(running)
        harness.world.timer.fail(.stop, with: MaatError.invalidInput("Testfehler"))

        await harness.model.stop()

        #expect(harness.world.timer.count(.stop) == 1)
        #expect(harness.model.errorMessage?.isEmpty == false)
        #expect(harness.model.state == running)
        #expect(harness.model.activeTitle == harness.plan.taskA.title)
        #expect(harness.model.blockTitle == harness.plan.block.title)
    }

    // MARK: switchTo

    @Test("switchTo ruft timer.switchTask mit der gewählten Aufgabe")
    func switchToTask() async {
        let harness = WP0014Harness()
        harness.show(harness.plan.runningBlock(session: MaatID()))

        await harness.model.switchTo(harness.plan.taskB.id)

        #expect(harness.timerControlCalls == [.switchTask(harness.plan.taskB.id)])
        #expect(harness.model.errorMessage == nil)
    }

    @Test("switchTo(nil) für «Ohne Aufgabe» ruft timer.switchTask(nil)")
    func switchToWithoutTask() async {
        let harness = WP0014Harness()
        harness.show(harness.plan.runningBlock(session: MaatID()))

        await harness.model.switchTo(nil)

        #expect(harness.timerControlCalls == [.switchTask(nil)])
    }

    @Test("switchTo mit Fehler: errorMessage, aktive Aufgabe bleibt wie gemeldet")
    func switchToFailure() async {
        let harness = WP0014Harness()
        let running = harness.plan.runningBlock(session: MaatID())
        harness.show(running)
        harness.world.timer.fail(.switchTask, with: MaatError.invalidInput("Testfehler"))

        await harness.model.switchTo(harness.plan.taskC.id)

        #expect(harness.world.timer.count(.switchTask) == 1)
        #expect(harness.model.errorMessage?.isEmpty == false)
        #expect(harness.model.state == running)
        #expect(harness.model.activeTitle == harness.plan.taskA.title)
    }

    // MARK: setRemaining

    @Test("setRemaining(60) ruft writing.setRemaining auf der aktiven Aufgabe des Blocks, sonst nichts")
    func setRemainingOnActiveBlockTask() async {
        let harness = WP0014Harness()
        harness.show(harness.plan.runningBlock(session: MaatID()))

        await harness.model.setRemaining(minutes: 60)

        #expect(harness.world.writing.calls == [.setRemaining(harness.plan.taskA.id, minutes: 60)])
        #expect(harness.timerControlCalls.isEmpty)
        #expect(harness.model.errorMessage == nil)
    }

    @Test("setRemaining bei spontaner Sitzung trifft die Aufgabe der Sitzung")
    func setRemainingOnSoloTask() async {
        let harness = WP0014Harness()
        harness.show(harness.plan.runningSolo(session: MaatID()))

        await harness.model.setRemaining(minutes: 60)

        #expect(harness.world.writing.calls == [.setRemaining(harness.plan.solo.id, minutes: 60)])
    }

    @Test("setRemaining ohne aktive Aufgabe (Block ohne Aufgabe) ruft nichts, auch nicht auf dem Block")
    func setRemainingWithoutActiveTaskInBlock() async {
        let harness = WP0014Harness()
        harness.show(harness.plan.runningBlock(session: MaatID(), withoutTask: true))

        await harness.model.setRemaining(minutes: 60)
        await settle()

        #expect(harness.world.writing.calls.isEmpty)
        #expect(harness.timerControlCalls.isEmpty)
    }

    @Test("setRemaining im Leerlauf ruft nichts")
    func setRemainingWhileIdle() async {
        let harness = WP0014Harness()
        harness.show(.idle(asOf: WP0014Fixtures.t0))

        await harness.model.setRemaining(minutes: 60)
        await settle()

        #expect(harness.world.writing.calls.isEmpty)
    }

    @Test("setRemaining mit Fehler: errorMessage")
    func setRemainingFailure() async {
        let harness = WP0014Harness()
        harness.show(harness.plan.runningBlock(session: MaatID()))
        harness.world.writing.fail(.setRemaining, with: MaatError.saveFailed("Testfehler"))

        await harness.model.setRemaining(minutes: 60)

        #expect(harness.world.writing.count(.setRemaining) == 1)
        #expect(harness.model.errorMessage?.isEmpty == false)
    }
}
