import Foundation
import Testing
import MaatCore
import MaatFakes

/// `RecurrenceMath.nextDue`: lokaler Tag der Erledigung plus Intervall nach Kalender (L15).
@Suite("WP0011 RecurrenceMath.nextDue")
struct WP0011RecurrenceMathTests {
    private let calendar = WP0011Time.calendar

    private func next(_ completion: Date, _ previous: DueDate, _ value: Int, _ unit: RecurrenceRule.Frequency, calendar: Calendar? = nil) -> DueDate {
        RecurrenceMath.nextDue(
            afterCompletion: completion,
            previous: previous,
            interval: RecurrenceInterval(value: value, unit: unit),
            calendar: calendar ?? self.calendar
        )
    }

    @Test("Erledigung am Mittwoch, eine Woche: folgender Mittwoch, ohne Uhrzeit")
    func oneWeekFromWednesday() throws {
        let result = next(try WP0011Time.at(2026, 12, 9, 17, 0), try WP0011Time.dayDue(2026, 12, 7), 1, .weekly)
        #expect(result == (try WP0011Time.dayDue(2026, 12, 16)))
    }

    @Test("Zwei Wochen ab Erledigung")
    func twoWeeks() throws {
        let result = next(try WP0011Time.at(2026, 12, 9, 17, 0), try WP0011Time.dayDue(2026, 12, 7), 2, .weekly)
        #expect(result == (try WP0011Time.dayDue(2026, 12, 23)))
    }

    @Test("Tage ab Erledigung")
    func days() throws {
        let result = next(try WP0011Time.at(2026, 12, 9, 17, 0), try WP0011Time.dayDue(2026, 12, 7), 3, .daily)
        #expect(result == (try WP0011Time.dayDue(2026, 12, 12)))
    }

    @Test("Ein Monat ab dem 31. Januar: Monatsende wird gekürzt")
    func monthEndClamped() throws {
        let result = next(try WP0011Time.at(2027, 1, 31, 10, 0), try WP0011Time.dayDue(2027, 1, 30), 1, .monthly)
        #expect(result == (try WP0011Time.dayDue(2027, 2, 28)))
        let leap = next(try WP0011Time.at(2028, 1, 31, 10, 0), try WP0011Time.dayDue(2028, 1, 30), 1, .monthly)
        #expect(leap == (try WP0011Time.dayDue(2028, 2, 29)))
    }

    @Test("Ein Jahr ab dem 29. Februar: gekürzt auf den 28. Februar")
    func yearClamped() throws {
        let result = next(try WP0011Time.at(2028, 2, 29, 10, 0), try WP0011Time.dayDue(2028, 2, 28), 1, .yearly)
        #expect(result == (try WP0011Time.dayDue(2029, 2, 28)))
    }

    @Test("Mit Uhrzeit: dieselbe Uhrzeit wie bisher, nicht die der Erledigung")
    func timeOfDayKept() throws {
        let result = next(try WP0011Time.at(2026, 12, 9, 18, 45), try WP0011Time.timedDue(2026, 12, 7, 7, 30), 1, .weekly)
        #expect(result == (try WP0011Time.timedDue(2026, 12, 16, 7, 30)))
    }

    @Test("Ohne Uhrzeit bleibt ohne Uhrzeit: lokaler Tagesbeginn")
    func withoutTimeStaysWithout() throws {
        let result = next(try WP0011Time.at(2026, 12, 9, 18, 45), try WP0011Time.dayDue(2026, 12, 7), 1, .weekly)
        #expect(result.hasTime == false)
        #expect(result.date == calendar.startOfDay(for: try WP0011Time.at(2026, 12, 16, 12, 0)))
    }

    @Test("Erledigung kurz vor Mitternacht zählt zum lokalen Tag")
    func justBeforeMidnight() throws {
        let result = next(try WP0011Time.at(2026, 12, 9, 23, 50), try WP0011Time.dayDue(2026, 12, 7), 1, .weekly)
        #expect(result == (try WP0011Time.dayDue(2026, 12, 16)))
    }

    @Test("Erledigung kurz nach Mitternacht zählt zum lokalen, nicht zum UTC-Tag")
    func justAfterMidnightLocal() throws {
        // 00:30 in Zürich ist in UTC noch der Vortag.
        let result = next(try WP0011Time.at(2026, 12, 10, 0, 30), try WP0011Time.dayDue(2026, 12, 7), 1, .weekly)
        #expect(result == (try WP0011Time.dayDue(2026, 12, 17)))
    }

    @Test("Erledigung vor der Fälligkeit: gerechnet ab dem Erledigungstag")
    func completedEarly() throws {
        let result = next(try WP0011Time.at(2026, 12, 9, 9, 0), try WP0011Time.dayDue(2026, 12, 14), 1, .weekly)
        #expect(result == (try WP0011Time.dayDue(2026, 12, 16)))
    }

    @Test("Sommerzeitwechsel: Uhrzeit bleibt lokal gleich (ein Tag)")
    func dstOneDay() throws {
        // In Zürich endet die Sommerzeit am 25. Oktober 2026.
        let result = next(try WP0011Time.at(2026, 10, 24, 12, 0), try WP0011Time.timedDue(2026, 10, 21, 8, 0), 1, .daily)
        #expect(result == (try WP0011Time.timedDue(2026, 10, 25, 8, 0)))
        let parts = calendar.dateComponents([.day, .hour, .minute], from: result.date)
        #expect(parts.day == 25 && parts.hour == 8 && parts.minute == 0)
    }

    @Test("Sommerzeitwechsel: Woche über den Wechsel, ohne Uhrzeit Tagesbeginn")
    func dstOneWeek() throws {
        let timed = next(try WP0011Time.at(2026, 10, 21, 20, 0), try WP0011Time.timedDue(2026, 10, 19, 8, 0), 1, .weekly)
        #expect(timed == (try WP0011Time.timedDue(2026, 10, 28, 8, 0)))
        let dayOnly = next(try WP0011Time.at(2026, 10, 21, 20, 0), try WP0011Time.dayDue(2026, 10, 19), 1, .weekly)
        #expect(dayOnly == (try WP0011Time.dayDue(2026, 10, 28)))
    }

    @Test("Gerechnet im übergebenen Kalender und seiner Zeitzone")
    func usesGivenCalendar() throws {
        var newYork = Calendar(identifier: .gregorian)
        newYork.timeZone = try #require(TimeZone(identifier: "America/New_York"))
        // 22:00 am Mittwoch in New York ist Donnerstag früh in Zürich.
        let completion = try WP0011Time.local(2026, 12, 9, 22, 0, in: newYork)
        let previous = DueDate(date: try WP0011Time.local(2026, 12, 7, 0, 0, in: newYork), hasTime: false)
        let result = next(completion, previous, 1, .weekly, calendar: newYork)
        #expect(result == DueDate(date: try WP0011Time.local(2026, 12, 16, 0, 0, in: newYork), hasTime: false))
    }
}
