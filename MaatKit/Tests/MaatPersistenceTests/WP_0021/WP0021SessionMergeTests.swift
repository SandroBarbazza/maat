import Foundation
import Testing
import MaatCore
import MaatFakes
import MaatPersistence

/// v1/WP_0021, Punkte 5–7: Sitzungen und Sitzungsereignisse, beide Speicher.
@Suite("WP_0021 Zusammenführung von Sitzungen", .timeLimit(.minutes(1)))
struct WP0021SessionMergeTests {
    private static let now = WP0021Env.base.addingTimeInterval(WP0021Env.minutes(180))

    private static func sortedEvents(_ store: WP0021Store) async throws -> [SessionEvent] {
        try await WP0021Env.sessionEvents(store).sorted { $0.id.raw.uuidString < $1.id.raw.uuidString }
    }

    @Test("Punkt 5: Start auf A, Pause und Fortsetzen auf B, Stopp auf A – dieselbe Zeit auf beiden Geräten", arguments: WP0021Setup.all)
    func sessionAcrossDevices(setup: WP0021Setup) async throws {
        let pair = try setup.pair()
        let deviceA = await pair.a.deviceID()
        let deviceB = await pair.b.deviceID()
        let session = WP0021Env.workSession(1)
        let start = WP0021Env.event(1, session: 1, .start, at: 0, device: deviceA)
        try await pair.a.apply([.upsert(session), .upsert(start)])
        let toB = try await pair.b.merge(try await WP0021Env.fullJournal(pair.a))
        #expect(toB.applied == 2)

        let pause = WP0021Env.event(2, session: 1, .pause, at: WP0021Env.minutes(25), device: deviceB)
        let resume = WP0021Env.event(3, session: 1, .resume, at: WP0021Env.minutes(40), device: deviceB)
        try await pair.b.apply([.upsert(pause)])
        try await pair.b.apply([.upsert(resume)])
        let toA = try await pair.a.merge(try await WP0021Env.fullJournal(pair.b))
        #expect(toA.applied == 2)

        let stop = WP0021Env.event(4, session: 1, .stop, at: WP0021Env.minutes(70), device: deviceA)
        try await pair.a.apply([.upsert(stop)])
        let toBAgain = try await pair.b.merge(try await WP0021Env.fullJournal(pair.a))
        #expect(toBAgain.applied == 1)

        let eventsA = try await Self.sortedEvents(pair.a)
        let eventsB = try await Self.sortedEvents(pair.b)
        #expect(eventsA == eventsB)
        #expect(eventsA.count == 4)
        let expected = [WP0021Env.task(1): 55 * 60]
        #expect(TimeLedger.bookedSeconds(byTask: eventsA, now: Self.now) == expected)
        #expect(TimeLedger.bookedSeconds(byTask: eventsB, now: Self.now) == expected)
        #expect(TimeLedger.segments(eventsA, now: Self.now) == TimeLedger.segments(eventsB, now: Self.now))

        let (intoA, intoB) = try await WP0021Env.exchange(pair.a, pair.b)
        #expect(intoA.applied == 0)
        #expect(intoB.applied == 0)
        #expect(TimeLedger.bookedSeconds(byTask: try await WP0021Env.sessionEvents(pair.a), now: Self.now) == expected)
        #expect(TimeLedger.bookedSeconds(byTask: try await WP0021Env.sessionEvents(pair.b), now: Self.now) == expected)
    }

    @Test("Punkt 6: Zwei offline erfasste Stopps derselben Sitzung – der frühere gilt genau einmal", arguments: WP0021Setup.all)
    func twoOfflineStops(setup: WP0021Setup) async throws {
        let pair = try setup.pair()
        let deviceA = await pair.a.deviceID()
        let deviceB = await pair.b.deviceID()
        let start = WP0021Env.event(1, session: 1, .start, at: 0, device: deviceA)
        try await pair.a.apply([.upsert(WP0021Env.workSession(1)), .upsert(start)])
        _ = try await pair.b.merge(try await WP0021Env.fullJournal(pair.a))

        let stopA = WP0021Env.event(2, session: 1, .stop, at: WP0021Env.minutes(30), device: deviceA)
        let stopB = WP0021Env.event(3, session: 1, .stop, at: WP0021Env.minutes(45), device: deviceB)
        try await pair.a.apply([.upsert(stopA)])
        try await pair.b.apply([.upsert(stopB)])

        let (intoA, intoB) = try await WP0021Env.exchange(pair.a, pair.b)
        #expect(intoA.applied == 1)
        #expect(intoB.applied == 1)

        let eventsA = try await Self.sortedEvents(pair.a)
        let eventsB = try await Self.sortedEvents(pair.b)
        #expect(eventsA == eventsB)
        #expect(eventsA.count == 3)
        let expected = [WP0021Env.task(1): 30 * 60]
        #expect(TimeLedger.bookedSeconds(byTask: eventsA, now: Self.now) == expected)
        #expect(TimeLedger.bookedSeconds(byTask: eventsB, now: Self.now) == expected)
        #expect(TimeLedger.segments(eventsA, now: Self.now).count == 1)
        #expect(TimeLedger.segments(eventsB, now: Self.now).count == 1)
    }

    @Test("Punkt 7: Kein Zeitverlust – nur einem Gerät bekannte Ereignisse kommen an, fremde Löschungen und Änderungen von Sitzungsdaten nicht", arguments: WP0021Setup.all)
    func noTimeLoss(setup: WP0021Setup) async throws {
        let pair = try setup.pair()
        let deviceA = await pair.a.deviceID()
        let deviceB = await pair.b.deviceID()
        let sessionOne = WP0021Env.workSession(1)
        let startOne = WP0021Env.event(1, session: 1, .start, at: 0, device: deviceA)
        let stopOne = WP0021Env.event(2, session: 1, .stop, at: WP0021Env.minutes(20), device: deviceA)
        try await pair.a.apply([.upsert(sessionOne), .upsert(startOne), .upsert(stopOne)])
        _ = try await pair.b.merge(try await WP0021Env.fullJournal(pair.a))

        // B löscht und ändert Sitzungsdaten von A und erfasst eine eigene Sitzung.
        try await pair.b.apply([.delete(.sessionEvent, stopOne.id)])
        try await pair.b.apply([.delete(.workSession, sessionOne.id)])
        var movedStart = startOne
        movedStart.at = WP0021Env.base.addingTimeInterval(WP0021Env.minutes(5))
        try await pair.b.apply([.upsert(movedStart)])
        let sessionTwo = WP0021Env.workSession(2)
        let startTwo = WP0021Env.event(3, session: 2, .start, at: WP0021Env.minutes(30), device: deviceB)
        let stopTwo = WP0021Env.event(4, session: 2, .stop, at: WP0021Env.minutes(50), device: deviceB)
        try await pair.b.apply([.upsert(sessionTwo), .upsert(startTwo), .upsert(stopTwo)])

        // A erfasst eine Sitzung, die B nicht kennt.
        let sessionThree = WP0021Env.workSession(3)
        let startThree = WP0021Env.event(5, session: 3, .start, at: WP0021Env.minutes(60), device: deviceA)
        let stopThree = WP0021Env.event(6, session: 3, .stop, at: WP0021Env.minutes(65), device: deviceA)
        try await pair.a.apply([.upsert(sessionThree), .upsert(startThree), .upsert(stopThree)])

        let (intoA, _) = try await WP0021Env.exchange(pair.a, pair.b)

        #expect(intoA.applied == 3)
        #expect(try await pair.a.get(WorkSession.self, id: sessionOne.id) == sessionOne)
        #expect(try await pair.a.get(SessionEvent.self, id: startOne.id) == startOne)
        #expect(try await pair.a.get(SessionEvent.self, id: stopOne.id) == stopOne)
        #expect(try await pair.a.get(WorkSession.self, id: sessionTwo.id) == sessionTwo)
        #expect(try await pair.a.get(SessionEvent.self, id: startTwo.id) == startTwo)
        #expect(try await pair.a.get(SessionEvent.self, id: stopTwo.id) == stopTwo)
        #expect(try await pair.b.get(WorkSession.self, id: sessionThree.id) == sessionThree)
        #expect(try await pair.b.get(SessionEvent.self, id: startThree.id) == startThree)
        #expect(try await pair.b.get(SessionEvent.self, id: stopThree.id) == stopThree)

        let eventsA = try await WP0021Env.sessionEvents(pair.a)
        #expect(eventsA.count == 6)
        #expect(TimeLedger.bookedSeconds(byTask: eventsA, now: Self.now) == [WP0021Env.task(1): 45 * 60])
    }
}
