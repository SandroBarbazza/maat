import Foundation
import MaatCore
import MaatFakes
import MaatUI

/// Synthetische Bausteine für die Tests von WP_0010 (Heute und Woche). Nur erfundene Inhalte.
/// Alle Zeitpunkte lokal in Europe/Zurich (Kalender der Testuhr).
enum WP0010Fixtures {
    static var calendar: Calendar { TestClock.zurich }

    /// Lokaler Zeitpunkt in Europe/Zurich.
    static func at(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        UIFixtures.date(year, month, day, hour, minute)
    }

    static func day(_ year: Int, _ month: Int, _ day: Int) -> DayKey {
        DayKey(year: year, month: month, day: day)
    }

    /// Montag, 7. Dezember 2026 (Tag von `UIFixtures.referenceDate`).
    static let monday = DayKey(year: 2026, month: 12, day: 7)

    // MARK: Einträge

    /// Zeitgebundener Termin ab `start` mit `minutes` Dauer.
    static func event(
        _ title: String,
        _ start: Date,
        minutes: Int,
        calendarID: String = "kalender-1",
        isWorkBlock: Bool = false,
        isReadOnly: Bool = false
    ) -> PlanItem {
        UIFixtures.eventItem(
            title, start: start, end: start.addingTimeInterval(TimeInterval(minutes * 60)),
            calendarID: calendarID, isReadOnly: isReadOnly, isWorkBlock: isWorkBlock
        )
    }

    /// Zeitgebundener Termin von `start` bis `end`.
    static func event(_ title: String, from start: Date, to end: Date, isWorkBlock: Bool = false) -> PlanItem {
        UIFixtures.eventItem(title, start: start, end: end, isWorkBlock: isWorkBlock)
    }

    /// Ganztägiger Termin an `day` (Ende wie bei EventKit eine Sekunde vor Mitternacht).
    static func allDayEvent(_ title: String, on day: DayKey) -> PlanItem {
        let interval = day.interval(in: calendar)
        return UIFixtures.eventItem(
            title, start: interval.start, end: interval.end.addingTimeInterval(-1), isAllDay: true
        )
    }

    /// Fälligkeit ohne Uhrzeit (lokaler Tagesbeginn).
    static func due(_ day: DayKey) -> DueDate {
        DueDate(date: day.start(in: calendar), hasTime: false)
    }

    /// Aufgabe (Erinnerung ohne maat-Daten), optional fällig.
    static func task(
        _ title: String,
        due: DueDate? = nil,
        isCompleted: Bool = false,
        isReadOnly: Bool = false,
        isDeadline: Bool = false
    ) -> PlanItem {
        var item = UIFixtures.taskItem(title, due: due, isCompleted: isCompleted, isDeadline: isDeadline)
        item.isReadOnly = isReadOnly
        return item
    }

    /// Aufgabe mit maat-Daten (Kennung `.record`), vorgemerkt an `earmark`, optional fällig.
    static func earmarkedTask(_ title: String, earmark: DayKey, due: DueDate?) -> PlanItem {
        let key = UIFixtures.appleKey(.reminder, calendarID: "liste-1")
        var item = UIFixtures.planItem(
            title, id: .record(MaatID()), entity: .reminder, calendarID: "liste-1", kanban: .open, earmarks: [earmark]
        )
        item.reminder = AppleReminder(
            key: key, title: title, due: due, priority: 0, isCompleted: false, hasAlarms: false
        )
        return item
    }

    /// Kopie mit neuem Titel (wie nach einer Umbenennung in Apple), gleiche Kennung.
    static func renamed(_ item: PlanItem, to title: String) -> PlanItem {
        var copy = item
        copy.title = title
        copy.reminder?.title = title
        copy.event?.title = title
        return copy
    }

    // MARK: Stand

    /// Planungsstand mit Vollzugriff; Fenster 14 Tage vor bis 42 Tage nach `around`.
    static func snapshot(_ items: [PlanItem], around: Date = UIFixtures.referenceDate) -> PlanningSnapshot {
        UIFixtures.snapshot(
            generatedAt: around,
            window: DateInterval(start: around.addingTimeInterval(-14 * 86_400), end: around.addingTimeInterval(42 * 86_400)),
            items: items
        )
    }

    /// Planungsstand mit ausdrücklichem Fenster.
    static func snapshot(_ items: [PlanItem], window: DateInterval, around: Date = UIFixtures.referenceDate) -> PlanningSnapshot {
        UIFixtures.snapshot(generatedAt: around, window: window, items: items)
    }

    // MARK: Auswertung

    /// Alle Kennungen eines Tagesplans über alle Listen, mit Wiederholungen.
    static func allIDs(_ plan: DayPlan) -> [PlanItemID] {
        (plan.timed + plan.allDay + plan.due + plan.earmarked + plan.overdue).map(\.id)
    }

    /// Der erste Eintrag mit `id` in einem Tagesplan.
    static func find(_ id: PlanItemID, in plan: DayPlan) -> PlanItem? {
        (plan.timed + plan.allDay + plan.due + plan.earmarked + plan.overdue).first { $0.id == id }
    }

    static func isEmpty(_ plan: DayPlan) -> Bool {
        allIDs(plan).isEmpty
    }

    /// Das Intervall der Woche (Montag 00:00 bis folgender Montag 00:00, lokal), die mit `monday` beginnt.
    static func weekInterval(startingMonday monday: DayKey) -> DateInterval {
        let start = monday.start(in: calendar)
        let end = calendar.date(byAdding: .day, value: 7, to: start).map { calendar.startOfDay(for: $0) }
            ?? start.addingTimeInterval(7 * 86_400)
        return DateInterval(start: start, end: end)
    }

    // MARK: Umgebung

    /// Doubles mit Testuhr auf `now`.
    @MainActor
    static func world(at now: Date = UIFixtures.referenceDate) -> UITestEnvironment {
        UITestEnvironment(clock: TestClock(now))
    }
}
