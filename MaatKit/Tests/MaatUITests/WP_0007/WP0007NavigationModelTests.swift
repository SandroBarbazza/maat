import Foundation
import Testing
import MaatCore
import MaatFakes
import MaatUI

private enum WP0007Calendars {
    static var zurich: Calendar { TestClock.zurich }

    /// Zeitzone mit Zeitumstellung um Mitternacht (2026-09-06 00:00 existiert nicht).
    static var santiago: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Santiago") ?? TimeZone(secondsFromGMT: -4 * 3600) ?? .current
        calendar.firstWeekday = 2
        return calendar
    }
}

@Suite("WP_0007 NavigationModel", .timeLimit(.minutes(1)))
@MainActor
struct WP0007NavigationModelTests {
    private static let today = DayKey(year: 2026, month: 12, day: 7)

    @Test("show setzt die Route")
    func showSetsRoute() {
        let navigation = NavigationModel(today: Self.today)
        let area = MaatID()
        navigation.show(.week)
        #expect(navigation.route == .week)
        navigation.show(.kanban)
        #expect(navigation.route == .kanban)
        navigation.show(.area(area))
        #expect(navigation.route == .area(area))
        navigation.show(.settings)
        #expect(navigation.route == .settings)
        navigation.show(.today)
        #expect(navigation.route == .today)
    }

    @Test("present setzt das Sheet, dismissSheet leert es")
    func presentAndDismiss() {
        let navigation = NavigationModel(today: Self.today)
        let proposalID = MaatID()
        navigation.present(.proposal(proposalID))
        #expect(navigation.sheet == .proposal(proposalID))
        navigation.dismissSheet()
        #expect(navigation.sheet == nil)

        let editor = SheetRequest.editor(.newTask(NewTaskSeed()))
        navigation.present(editor)
        #expect(navigation.sheet == editor)
        navigation.dismissSheet()
        #expect(navigation.sheet == nil)
    }

    @Test("toggleChat wechselt die Sichtbarkeit")
    func toggleChat() {
        let navigation = NavigationModel(today: Self.today)
        let initial = navigation.isChatVisible
        navigation.toggleChat()
        #expect(navigation.isChatVisible == !initial)
        navigation.toggleChat()
        #expect(navigation.isChatVisible == initial)
    }

    @Test("goToToday setzt focusDay")
    func goToToday() {
        let navigation = NavigationModel(today: Self.today)
        navigation.focusDay = DayKey(year: 2027, month: 3, day: 1)
        let newToday = DayKey(year: 2027, month: 1, day: 15)
        navigation.goToToday(newToday)
        #expect(navigation.focusDay == newToday)
    }

    private static let dayShifts: [(from: DayKey, by: Int, to: DayKey)] = [
        (DayKey(year: 2026, month: 12, day: 7), 1, DayKey(year: 2026, month: 12, day: 8)),
        (DayKey(year: 2026, month: 1, day: 31), 1, DayKey(year: 2026, month: 2, day: 1)),
        (DayKey(year: 2026, month: 12, day: 31), 1, DayKey(year: 2027, month: 1, day: 1)),
        (DayKey(year: 2027, month: 1, day: 1), -1, DayKey(year: 2026, month: 12, day: 31)),
        (DayKey(year: 2028, month: 2, day: 28), 1, DayKey(year: 2028, month: 2, day: 29)),
        (DayKey(year: 2026, month: 3, day: 28), 1, DayKey(year: 2026, month: 3, day: 29)),
        (DayKey(year: 2026, month: 3, day: 29), 1, DayKey(year: 2026, month: 3, day: 30)),
        (DayKey(year: 2026, month: 10, day: 24), 1, DayKey(year: 2026, month: 10, day: 25)),
        (DayKey(year: 2026, month: 10, day: 25), 1, DayKey(year: 2026, month: 10, day: 26)),
        (DayKey(year: 2026, month: 10, day: 26), -1, DayKey(year: 2026, month: 10, day: 25)),
        (DayKey(year: 2026, month: 3, day: 30), -1, DayKey(year: 2026, month: 3, day: 29)),
    ]

    @Test("shiftDay rechnet im Kalender: Monats- und Jahresgrenze, Schalttag, Zeitumstellung (Zürich)")
    func shiftDayZurich() {
        for shift in Self.dayShifts {
            let navigation = NavigationModel(today: Self.today)
            navigation.focusDay = shift.from
            navigation.shiftDay(by: shift.by, calendar: WP0007Calendars.zurich)
            #expect(navigation.focusDay == shift.to, "\(shift.from.iso) \(shift.by > 0 ? "+" : "")\(shift.by)")
        }
    }

    @Test("shiftDay über eine Zeitumstellung um Mitternacht (Santiago)")
    func shiftDayMidnightTransition() {
        let cases: [(DayKey, Int, DayKey)] = [
            (DayKey(year: 2026, month: 9, day: 5), 1, DayKey(year: 2026, month: 9, day: 6)),
            (DayKey(year: 2026, month: 9, day: 6), 1, DayKey(year: 2026, month: 9, day: 7)),
            (DayKey(year: 2026, month: 9, day: 7), -1, DayKey(year: 2026, month: 9, day: 6)),
            (DayKey(year: 2026, month: 9, day: 6), -1, DayKey(year: 2026, month: 9, day: 5)),
            (DayKey(year: 2026, month: 4, day: 4), 1, DayKey(year: 2026, month: 4, day: 5)),
            (DayKey(year: 2026, month: 4, day: 5), -1, DayKey(year: 2026, month: 4, day: 4)),
        ]
        for (from, by, to) in cases {
            let navigation = NavigationModel(today: Self.today)
            navigation.focusDay = from
            navigation.shiftDay(by: by, calendar: WP0007Calendars.santiago)
            #expect(navigation.focusDay == to, "\(from.iso) \(by)")
        }
    }

    @Test("shiftWeek rechnet im Kalender: Monats- und Jahresgrenze, Zeitumstellung")
    func shiftWeek() {
        let cases: [(DayKey, Int, DayKey)] = [
            (DayKey(year: 2026, month: 12, day: 7), -1, DayKey(year: 2026, month: 11, day: 30)),
            (DayKey(year: 2027, month: 1, day: 3), -1, DayKey(year: 2026, month: 12, day: 27)),
            (DayKey(year: 2026, month: 12, day: 28), 1, DayKey(year: 2027, month: 1, day: 4)),
            (DayKey(year: 2026, month: 4, day: 2), -1, DayKey(year: 2026, month: 3, day: 26)),
            (DayKey(year: 2026, month: 10, day: 29), -1, DayKey(year: 2026, month: 10, day: 22)),
            (DayKey(year: 2026, month: 10, day: 22), 1, DayKey(year: 2026, month: 10, day: 29)),
            (DayKey(year: 2026, month: 3, day: 26), 2, DayKey(year: 2026, month: 4, day: 9)),
        ]
        for (from, by, to) in cases {
            let navigation = NavigationModel(today: Self.today)
            navigation.focusDay = from
            navigation.shiftWeek(by: by, calendar: WP0007Calendars.zurich)
            #expect(navigation.focusDay == to, "\(from.iso) \(by) Wochen")
        }
        let navigation = NavigationModel(today: Self.today)
        navigation.focusDay = DayKey(year: 2026, month: 9, day: 10)
        navigation.shiftWeek(by: -1, calendar: WP0007Calendars.santiago)
        #expect(navigation.focusDay == DayKey(year: 2026, month: 9, day: 3))
    }
}
