import Foundation
import Testing
import MaatCore
import MaatFakes

/// `TimeLedger.state`: Phase, gearbeitete Zeit und Überziehen einer Sitzung.
@Suite("WP_0009 TimeLedger: Zustand")
struct WP0009TimeLedgerStateTests {
    private typealias E = WP0009Events
    private let s1 = WP0009IDs.session(1)
    private let taskA = WP0009IDs.task(1)
    private let taskB = WP0009IDs.task(2)
    private let blockID = WP0009IDs.block(1)
    private func at(_ hour: Int, _ minute: Int, _ second: Int = 0) -> Date { WP0009Time.at(hour, minute, second) }

    private func session(block: MaatID? = nil, planned: Int? = nil) -> WorkSession {
        WorkSession(id: s1, blockItemID: block, plannedMinutes: planned, createdAt: at(9, 0))
    }

    @Test("Laufende Sitzung: running, Sitzung, aktive Aufgabe, gearbeitete Zeit bis now")
    func running() {
        let events = [E.make(1, s1, .start, taskA, at(9, 0))]
        let now = at(9, 20)
        let state = TimeLedger.state(session: session(), events: events, blockEnd: nil, now: now)
        #expect(state.phase == .running)
        #expect(state.sessionID == s1)
        #expect(state.activeTask == .record(taskA))
        #expect(state.block == nil)
        #expect(state.workedSeconds == 1200)
        #expect(state.asOf == now)
        #expect(state.isOverrun == false)
    }

    @Test("Pausierte Sitzung: paused, Pause zählt nicht")
    func paused() {
        let events = [
            E.make(1, s1, .start, taskA, at(9, 0)),
            E.make(2, s1, .pause, taskA, at(9, 20)),
        ]
        let state = TimeLedger.state(session: session(), events: events, blockEnd: nil, now: at(9, 40))
        #expect(state.phase == .paused)
        #expect(state.sessionID == s1)
        #expect(state.workedSeconds == 1200)
    }

    @Test("Nach Fortsetzen läuft die Zeit auf derselben Aufgabe weiter")
    func resumedKeepsTask() {
        let events = [
            E.make(1, s1, .start, taskA, at(9, 0)),
            E.make(2, s1, .pause, taskA, at(9, 20)),
            E.make(3, s1, .resume, taskA, at(9, 30)),
        ]
        let state = TimeLedger.state(session: session(), events: events, blockEnd: nil, now: at(9, 45))
        #expect(state.phase == .running)
        #expect(state.activeTask == .record(taskA))
        #expect(state.workedSeconds == 2100)
    }

    @Test("Gestoppte Sitzung ergibt idle")
    func stoppedIsIdle() {
        let events = [
            E.make(1, s1, .start, taskA, at(9, 0)),
            E.make(2, s1, .stop, taskA, at(9, 20)),
        ]
        let state = TimeLedger.state(session: session(), events: events, blockEnd: nil, now: at(9, 40))
        #expect(state.phase == .idle)
    }

    @Test("Ohne Sitzung idle ohne gearbeitete Zeit")
    func noSessionIsIdle() {
        let state = TimeLedger.state(session: nil, events: [], blockEnd: nil, now: at(9, 40))
        #expect(state.phase == .idle)
        #expect(state.workedSeconds == 0)
        #expect(state.isOverrun == false)
    }

    @Test("Blocksitzung: Block, Blockende und geplante Minuten stehen im Zustand")
    func blockAndPlannedMinutes() {
        let events = [E.make(1, s1, .start, nil, at(9, 0))]
        let state = TimeLedger.state(
            session: session(block: blockID, planned: 50), events: events, blockEnd: at(10, 0), now: at(9, 10)
        )
        #expect(state.phase == .running)
        #expect(state.block == .record(blockID))
        #expect(state.activeTask == nil)
        #expect(state.plannedMinutes == 50)
        #expect(state.blockEnd == at(10, 0))
        #expect(state.workedSeconds == 600)
        #expect(state.isOverrun == false)
    }

    @Test("Wechsel im Block setzt die aktive Aufgabe, ohne die Sitzung zu beenden")
    func switchKeepsSession() {
        let events = [
            E.make(1, s1, .start, taskA, at(9, 0)),
            E.make(2, s1, .switchTask, taskB, at(9, 35)),
        ]
        let state = TimeLedger.state(session: session(block: blockID), events: events, blockEnd: at(11, 0), now: at(9, 50))
        #expect(state.phase == .running)
        #expect(state.sessionID == s1)
        #expect(state.activeTask == .record(taskB))
        #expect(state.workedSeconds == 3000)
    }

    @Test("isOverrun bei Erreichen des Blockendes, vorher nicht")
    func overrunAtBlockEnd() {
        let events = [E.make(1, s1, .start, taskA, at(9, 0))]
        let sessionRecord = session(block: blockID)
        let before = TimeLedger.state(session: sessionRecord, events: events, blockEnd: at(10, 0), now: at(9, 59, 59))
        let reached = TimeLedger.state(session: sessionRecord, events: events, blockEnd: at(10, 0), now: at(10, 0))
        let after = TimeLedger.state(session: sessionRecord, events: events, blockEnd: at(10, 0), now: at(10, 5))
        #expect(before.isOverrun == false)
        #expect(reached.isOverrun == true)
        #expect(after.isOverrun == true)
    }

    @Test("isOverrun bei Erreichen der geplanten Minuten, gemessen an gearbeiteter Zeit")
    func overrunAtPlannedMinutes() {
        let continuous = [E.make(1, s1, .start, taskA, at(9, 0))]
        let planned = session(planned: 25)
        #expect(TimeLedger.state(session: planned, events: continuous, blockEnd: nil, now: at(9, 24, 59)).isOverrun == false)
        #expect(TimeLedger.state(session: planned, events: continuous, blockEnd: nil, now: at(9, 25)).isOverrun == true)

        let withPause = continuous + [
            E.make(2, s1, .pause, taskA, at(9, 10)),
            E.make(3, s1, .resume, taskA, at(9, 20)),
        ]
        let early = TimeLedger.state(session: planned, events: withPause, blockEnd: nil, now: at(9, 34, 59))
        let reached = TimeLedger.state(session: planned, events: withPause, blockEnd: nil, now: at(9, 35))
        #expect(early.workedSeconds == 1499)
        #expect(early.isOverrun == false)
        #expect(reached.isOverrun == true)
    }

    @Test("Ohne Blockende und ohne geplante Minuten kein Überziehen")
    func noOverrunWithoutLimits() {
        let events = [E.make(1, s1, .start, taskA, at(9, 0))]
        let state = TimeLedger.state(session: session(), events: events, blockEnd: nil, now: at(18, 0))
        #expect(state.phase == .running)
        #expect(state.isOverrun == false)
        #expect(state.workedSeconds == 32400)
    }

    @Test("Zustand ist unabhängig von Reihenfolge und Duplikaten")
    func stateIsDeterministic() {
        let events = [
            E.make(1, s1, .start, taskA, at(9, 0)),
            E.make(2, s1, .pause, taskA, at(9, 20)),
            E.make(3, s1, .resume, taskA, at(9, 30)),
            E.make(4, s1, .switchTask, taskB, at(9, 40)),
            E.make(5, s1, .pause, taskB, at(9, 50)),
        ]
        let now = at(10, 10)
        let reference = TimeLedger.state(session: session(block: blockID), events: events, blockEnd: at(11, 0), now: now)
        #expect(reference.phase == .paused)
        #expect(reference.workedSeconds == 2400)
        for (index, permutation) in WP0009Order.permutations(events + [events[1], events[3]]).enumerated() {
            let state = TimeLedger.state(session: session(block: blockID), events: permutation, blockEnd: at(11, 0), now: now)
            #expect(state == reference, "Umordnung \(index)")
        }
    }

    @Test("Ein früher Stopp eines anderen Geräts beendet die Sitzung")
    func lateArrivingEarlyStop() {
        let events = [
            E.make(1, s1, .start, taskA, at(9, 0)),
            E.make(2, s1, .pause, taskA, at(9, 30)),
            E.make(3, s1, .resume, taskA, at(9, 40)),
            E.make(4, s1, .stop, taskA, at(9, 35), device: "wp9-anderes-geraet"),
        ]
        let state = TimeLedger.state(session: session(), events: events, blockEnd: nil, now: at(10, 0))
        #expect(state.phase == .idle)
        #expect(TimeLedger.bookedSeconds(byTask: events, now: at(10, 0)) == [taskA: 1800])
    }
}
