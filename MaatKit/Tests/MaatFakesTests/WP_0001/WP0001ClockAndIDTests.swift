import Foundation
import Testing
import MaatCore
import MaatFakes

@Suite("WP_0001 C16 TestClock")
struct WP0001TestClockTests {
    private static let base = Date(timeIntervalSince1970: 1_796_626_800)   // 2026-12-07 07:00 UTC

    @Test("Liefert den gesetzten Zeitpunkt")
    func returnsInitialAndSetTime() {
        let clock = TestClock(Self.base)
        #expect(clock.now() == Self.base)
        #expect(clock.now() == Self.base)
        let later = Self.base.addingTimeInterval(86_400)
        clock.set(later)
        #expect(clock.now() == later)
    }

    @Test("advance verschiebt den Zeitpunkt")
    func advanceMovesTime() {
        let clock = TestClock(Self.base)
        clock.advance(90)
        #expect(clock.now() == Self.base.addingTimeInterval(90))
        clock.advance(3_600)
        #expect(clock.now() == Self.base.addingTimeInterval(3_690))
        clock.set(Self.base)
        clock.advance(0.5)
        #expect(clock.now() == Self.base.addingTimeInterval(0.5))
    }

    @Test("zurich: gregorianisch, Europe/Zurich, Wochenbeginn Montag, de_CH")
    func zurichCalendar() {
        let calendar = TestClock.zurich
        #expect(calendar.identifier == .gregorian)
        #expect(calendar.timeZone.identifier == "Europe/Zurich")
        #expect(calendar.firstWeekday == 2)
        #expect(calendar.locale?.identifier == "de_CH")
    }

    @Test("Vorgabe-Kalender ist zurich, ein übergebener Kalender wird übernommen")
    func calendarParameter() throws {
        #expect(TestClock(Self.base).calendar == TestClock.zurich)
        var custom = Calendar(identifier: .gregorian)
        custom.timeZone = try #require(TimeZone(identifier: "America/New_York"))
        custom.firstWeekday = 1
        let clock = TestClock(Self.base, calendar: custom)
        #expect(clock.calendar == custom)
        #expect(clock.calendar.timeZone.identifier == "America/New_York")
    }

    @Test("Erfüllt MaatClock")
    func conformsToMaatClock() {
        let clock: any MaatClock = TestClock(Self.base)
        #expect(clock.now() == Self.base)
        #expect(clock.calendar.timeZone.identifier == "Europe/Zurich")
    }
}

@Suite("WP_0001 C16 SequentialIDGenerator")
struct WP0001SequentialIDGeneratorTests {
    @Test("Zwei Generatoren liefern dieselbe Folge")
    func deterministicSequence() {
        let first = SequentialIDGenerator()
        let second = SequentialIDGenerator()
        let a = (0..<50).map { _ in first.next() }
        let b = (0..<50).map { _ in second.next() }
        #expect(a == b)
    }

    @Test("Innerhalb einer Folge keine Wiederholung")
    func noRepetition() {
        let generator: any IDGenerating = SequentialIDGenerator()
        let ids = (0..<1_000).map { _ in generator.next() }
        #expect(Set(ids).count == ids.count)
    }
}
