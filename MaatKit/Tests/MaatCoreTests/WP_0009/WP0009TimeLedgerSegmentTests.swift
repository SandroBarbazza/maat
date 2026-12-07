import Foundation
import Testing
import MaatCore
import MaatFakes

/// `TimeLedger.segments` und `bookedSeconds` (L16): reine Faltung der Ereignisse.
@Suite("WP_0009 TimeLedger: Segmente und Buchung")
struct WP0009TimeLedgerSegmentTests {
    private typealias E = WP0009Events
    private let s1 = WP0009IDs.session(1)
    private let s2 = WP0009IDs.session(2)
    private let taskA = WP0009IDs.task(1)
    private let taskB = WP0009IDs.task(2)
    private let taskC = WP0009IDs.task(3)
    private func at(_ hour: Int, _ minute: Int, _ second: Int = 0) -> Date { WP0009Time.at(hour, minute, second) }

    @Test("Start und Stopp ergeben ein Segment auf der Aufgabe")
    func startAndStop() {
        let events = [
            E.make(1, s1, .start, taskA, at(9, 0)),
            E.make(2, s1, .stop, taskA, at(9, 35)),
        ]
        let now = at(12, 0)
        #expect(E.normalized(TimeLedger.segments(events, now: now)) == [E.segment(s1, taskA, at(9, 0), at(9, 35))])
        #expect(TimeLedger.bookedSeconds(byTask: events, now: now) == [taskA: 2100])
    }

    @Test("Ein offenes Segment endet bei now")
    func openSegmentEndsAtNow() {
        let events = [E.make(1, s1, .start, taskA, at(9, 0))]
        let now = at(9, 20)
        #expect(E.normalized(TimeLedger.segments(events, now: now)) == [E.segment(s1, taskA, at(9, 0), at(9, 20))])
        #expect(TimeLedger.bookedSeconds(byTask: events, now: now) == [taskA: 1200])
    }

    @Test("Pause zählt nicht; nach Fortsetzen läuft dieselbe Aufgabe weiter")
    func pauseDoesNotCount() {
        let events = [
            E.make(1, s1, .start, taskA, at(9, 0)),
            E.make(2, s1, .pause, taskA, at(9, 20)),
            E.make(3, s1, .resume, taskA, at(9, 30)),
            E.make(4, s1, .stop, taskA, at(9, 45)),
        ]
        let now = at(12, 0)
        #expect(E.normalized(TimeLedger.segments(events, now: now)) == [
            E.segment(s1, taskA, at(9, 0), at(9, 20)),
            E.segment(s1, taskA, at(9, 30), at(9, 45)),
        ])
        #expect(TimeLedger.bookedSeconds(byTask: events, now: now) == [taskA: 2100])
    }

    @Test("Wechsel im Block teilt die Segmente (P9: 35 und 15 Minuten)")
    func switchSplitsSegments() {
        let events = [
            E.make(1, s1, .start, taskA, at(9, 0)),
            E.make(2, s1, .switchTask, taskB, at(9, 35)),
            E.make(3, s1, .stop, taskB, at(9, 50)),
        ]
        let now = at(12, 0)
        #expect(E.normalized(TimeLedger.segments(events, now: now)) == [
            E.segment(s1, taskA, at(9, 0), at(9, 35)),
            E.segment(s1, taskB, at(9, 35), at(9, 50)),
        ])
        #expect(TimeLedger.bookedSeconds(byTask: events, now: now) == [taskA: 2100, taskB: 900])
    }

    @Test("Zeit ohne Aufgabe ergibt Segmente ohne Aufgabe und keine Aufgabenbuchung")
    func segmentsWithoutTask() {
        let events = [
            E.make(1, s1, .start, nil, at(9, 0)),
            E.make(2, s1, .switchTask, taskA, at(9, 10)),
            E.make(3, s1, .switchTask, nil, at(9, 30)),
            E.make(4, s1, .stop, nil, at(9, 35)),
        ]
        let now = at(12, 0)
        #expect(E.normalized(TimeLedger.segments(events, now: now)) == [
            E.segment(s1, nil, at(9, 0), at(9, 10)),
            E.segment(s1, taskA, at(9, 10), at(9, 30)),
            E.segment(s1, nil, at(9, 30), at(9, 35)),
        ])
        #expect(TimeLedger.bookedSeconds(byTask: events, now: now) == [taskA: 1200])
    }

    @Test("Pause ohne laufendes Segment und Fortsetzen ohne Pause bleiben ohne Wirkung")
    func ineffectivePauseAndResume() {
        let events = [
            E.make(1, s1, .start, taskA, at(9, 0)),
            E.make(2, s1, .resume, taskA, at(9, 5)),
            E.make(3, s1, .pause, taskA, at(9, 10)),
            E.make(4, s1, .pause, taskA, at(9, 15)),
            E.make(5, s1, .resume, taskA, at(9, 20)),
            E.make(6, s1, .stop, taskA, at(9, 30)),
        ]
        let now = at(12, 0)
        #expect(E.normalized(TimeLedger.segments(events, now: now)) == [
            E.segment(s1, taskA, at(9, 0), at(9, 10)),
            E.segment(s1, taskA, at(9, 20), at(9, 30)),
        ])
        #expect(TimeLedger.bookedSeconds(byTask: events, now: now) == [taskA: 1200])
    }

    @Test("Nach dem ersten Stopp zählt nichts mehr")
    func nothingCountsAfterFirstStop() {
        let events = [
            E.make(1, s1, .start, taskA, at(9, 0)),
            E.make(2, s1, .stop, taskA, at(9, 30)),
            E.make(3, s1, .resume, taskA, at(9, 40)),
            E.make(4, s1, .switchTask, taskB, at(9, 41)),
            E.make(5, s1, .stop, taskB, at(9, 50)),
        ]
        let now = at(12, 0)
        #expect(E.normalized(TimeLedger.segments(events, now: now)) == [E.segment(s1, taskA, at(9, 0), at(9, 30))])
        let booked = TimeLedger.bookedSeconds(byTask: events, now: now)
        #expect(booked[taskA] == 1800)
        #expect((booked[taskB] ?? 0) == 0)
    }

    @Test("Von zwei Stopps gilt der früheste, auch wenn er später eintrifft")
    func earliestStopWins() {
        let events = [
            E.make(1, s1, .start, taskA, at(9, 0)),
            E.make(3, s1, .stop, taskA, at(9, 50)),
            E.make(2, s1, .stop, taskA, at(9, 30), device: "wp9-anderes-geraet"),
        ]
        let now = at(12, 0)
        #expect(E.normalized(TimeLedger.segments(events, now: now)) == [E.segment(s1, taskA, at(9, 0), at(9, 30))])
        #expect(TimeLedger.bookedSeconds(byTask: events, now: now) == [taskA: 1800])
    }

    @Test("Doppelte Ereignisse (gleiche ID) zählen einmal")
    func duplicatesCountOnce() {
        let events = [
            E.make(1, s1, .start, taskA, at(9, 0)),
            E.make(2, s1, .pause, taskA, at(9, 20)),
            E.make(3, s1, .resume, taskA, at(9, 30)),
            E.make(4, s1, .switchTask, taskB, at(9, 40)),
            E.make(5, s1, .stop, taskB, at(9, 50)),
        ]
        let duplicated = events + events + [events[0], events[3]]
        let now = at(12, 0)
        let expected = E.normalized(TimeLedger.segments(events, now: now))
        #expect(expected == [
            E.segment(s1, taskA, at(9, 0), at(9, 20)),
            E.segment(s1, taskA, at(9, 30), at(9, 40)),
            E.segment(s1, taskB, at(9, 40), at(9, 50)),
        ])
        #expect(E.normalized(TimeLedger.segments(duplicated, now: now)) == expected)
        #expect(TimeLedger.bookedSeconds(byTask: duplicated, now: now) == [taskA: 1800, taskB: 600])
    }

    @Test("Ein doppelter Start bei laufender Sitzung bucht nichts doppelt")
    func duplicatedOpenSessionCountsOnce() {
        let start = E.make(1, s1, .start, taskA, at(9, 0))
        let now = at(9, 25)
        #expect(TimeLedger.bookedSeconds(byTask: [start, start, start], now: now) == [taskA: 1500])
        #expect(E.normalized(TimeLedger.segments([start, start], now: now)) == [E.segment(s1, taskA, at(9, 0), at(9, 25))])
    }

    @Test("Beliebige Eingabereihenfolge ergibt dieselben Segmente und Summen")
    func orderDoesNotMatter() {
        let events = [
            E.make(1, s1, .start, taskA, at(9, 0)),
            E.make(2, s1, .pause, taskA, at(9, 20)),
            E.make(3, s1, .resume, taskA, at(9, 30)),
            E.make(4, s1, .switchTask, taskB, at(9, 40)),
            E.make(5, s1, .stop, taskB, at(9, 50)),
            E.make(6, s2, .start, nil, at(10, 0)),
            E.make(7, s2, .switchTask, taskC, at(10, 5)),
            E.make(8, s2, .pause, taskC, at(10, 25)),
            E.make(9, s2, .stop, taskC, at(10, 40)),
            E.make(10, s2, .stop, taskC, at(10, 45)),
            E.make(3, s1, .resume, taskA, at(9, 30)),
        ]
        let now = at(12, 0)
        let expectedSegments = [
            E.segment(s1, taskA, at(9, 0), at(9, 20)),
            E.segment(s1, taskA, at(9, 30), at(9, 40)),
            E.segment(s1, taskB, at(9, 40), at(9, 50)),
            E.segment(s2, nil, at(10, 0), at(10, 5)),
            E.segment(s2, taskC, at(10, 5), at(10, 25)),
        ]
        let expectedBooked = [taskA: 1800, taskB: 600, taskC: 1200]
        #expect(E.normalized(TimeLedger.segments(events, now: now)) == expectedSegments)
        #expect(TimeLedger.bookedSeconds(byTask: events, now: now) == expectedBooked)
        for (index, permutation) in WP0009Order.permutations(events).enumerated() {
            #expect(E.normalized(TimeLedger.segments(permutation, now: now)) == expectedSegments, "Umordnung \(index)")
            #expect(TimeLedger.bookedSeconds(byTask: permutation, now: now) == expectedBooked, "Umordnung \(index)")
        }
    }

    @Test("Gleichstand: resume vor pause, die Sitzung bleibt pausiert", arguments: [false, true])
    func tieResumeBeforePause(pauseHasLowerID: Bool) {
        let pause = E.make(pauseHasLowerID ? 2 : 3, s1, .pause, taskA, at(9, 20))
        let resume = E.make(pauseHasLowerID ? 3 : 2, s1, .resume, taskA, at(9, 20))
        let events = [E.make(1, s1, .start, taskA, at(9, 0)), pause, resume]
        let now = at(9, 40)
        #expect(E.normalized(TimeLedger.segments(events, now: now)) == [E.segment(s1, taskA, at(9, 0), at(9, 20))])
        #expect(TimeLedger.bookedSeconds(byTask: events, now: now) == [taskA: 1200])
    }

    @Test("Gleichstand: start vor switchTask, die gewechselte Aufgabe erhält die Zeit")
    func tieStartBeforeSwitch() {
        let events = [
            E.make(2, s1, .start, taskA, at(9, 0)),
            E.make(1, s1, .switchTask, taskB, at(9, 0)),
        ]
        let now = at(9, 30)
        #expect(E.normalized(TimeLedger.segments(events, now: now)) == [E.segment(s1, taskB, at(9, 0), at(9, 30))])
        let booked = TimeLedger.bookedSeconds(byTask: events, now: now)
        #expect(booked[taskB] == 1800)
        #expect((booked[taskA] ?? 0) == 0)
    }

    @Test("Gleichstand: switchTask vor pause, nach Fortsetzen läuft die neue Aufgabe")
    func tieSwitchBeforePause() {
        let events = [
            E.make(1, s1, .start, taskA, at(9, 0)),
            E.make(2, s1, .pause, taskB, at(9, 20)),
            E.make(3, s1, .switchTask, taskB, at(9, 20)),
            E.make(4, s1, .resume, taskB, at(9, 40)),
            E.make(5, s1, .stop, taskB, at(9, 50)),
        ]
        let now = at(12, 0)
        #expect(E.normalized(TimeLedger.segments(events, now: now)) == [
            E.segment(s1, taskA, at(9, 0), at(9, 20)),
            E.segment(s1, taskB, at(9, 40), at(9, 50)),
        ])
        #expect(TimeLedger.bookedSeconds(byTask: events, now: now) == [taskA: 1200, taskB: 600])
    }

    @Test("Gleichstand gleicher Art: aufsteigende ID, das letzte Ereignis bestimmt die Aufgabe")
    func tieSameKindByID() {
        let events = [
            E.make(1, s1, .start, taskA, at(9, 0)),
            E.make(5, s1, .switchTask, taskB, at(9, 20)),
            E.make(4, s1, .switchTask, taskC, at(9, 20)),
        ]
        let now = at(9, 30)
        let booked = TimeLedger.bookedSeconds(byTask: events, now: now)
        #expect(booked[taskA] == 1200)
        #expect(booked[taskB] == 600)
        #expect((booked[taskC] ?? 0) == 0)
    }

    @Test("Mehrere Sitzungen: Buchung je Aufgabe über alle Sitzungen, ein Stopp betrifft nur seine Sitzung")
    func multipleSessions() {
        let events = [
            E.make(1, s1, .start, taskA, at(9, 0)),
            E.make(2, s1, .stop, taskA, at(9, 20)),
            E.make(3, s2, .start, taskB, at(9, 20)),
            E.make(4, s2, .switchTask, taskA, at(9, 30)),
        ]
        let now = at(9, 45)
        #expect(E.normalized(TimeLedger.segments(events, now: now)) == [
            E.segment(s1, taskA, at(9, 0), at(9, 20)),
            E.segment(s2, taskB, at(9, 20), at(9, 30)),
            E.segment(s2, taskA, at(9, 30), at(9, 45)),
        ])
        #expect(TimeLedger.bookedSeconds(byTask: events, now: now) == [taskA: 2100, taskB: 600])
    }

    @Test("Sekundengenau: 35 Minuten und 59 Sekunden ergeben 2159 Sekunden")
    func secondPrecision() {
        let events = [
            E.make(1, s1, .start, taskA, at(9, 0, 0)),
            E.make(2, s1, .stop, taskA, at(9, 35, 59)),
        ]
        #expect(TimeLedger.bookedSeconds(byTask: events, now: at(12, 0)) == [taskA: 2159])
    }
}
