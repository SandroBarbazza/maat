import Foundation
import MaatCore

/// Anzeigetexte für Kanban und Bereich: Zeiten, Fälligkeiten, Termine.
/// Kalender und Zeitzone der Uhr der Umgebung, Sprache de_CH; nie die Systemeinstellung.
@MainActor struct KanbanAreaFormat {
    static let locale = Locale(identifier: "de_CH")

    let calendar: Calendar
    private let dayFormatter: DateFormatter

    init(clock: any MaatClock) {
        var calendar = clock.calendar
        calendar.locale = Self.locale
        self.calendar = calendar
        let formatter = DateFormatter()
        formatter.locale = Self.locale
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "EEE, d. MMM"
        self.dayFormatter = formatter
    }

    /// Gebuchte Zeit in Stunden und Minuten, abgerundet auf ganze Minuten (L16):
    /// «1 Std. 05 Min.», «45 Min.», «0 Min.».
    static func duration(seconds: Int) -> String {
        let minutes = max(0, seconds) / 60
        let hours = minutes / 60
        let rest = minutes % 60
        guard hours > 0 else {
            return "\(rest) Min."
        }
        return "\(hours) Std. " + (rest < 10 ? "0" : "") + "\(rest) Min."
    }

    /// Tag, z. B. «Mo., 7. Dez.».
    func day(_ date: Date) -> String {
        dayFormatter.string(from: date)
    }

    /// 24-Stunden-Zeit aus den Kalenderkomponenten, z. B. «09:30».
    func time(_ date: Date) -> String {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        let hour = parts.hour ?? 0
        let minute = parts.minute ?? 0
        return (hour < 10 ? "0" : "") + String(hour) + ":" + (minute < 10 ? "0" : "") + String(minute)
    }

    /// Fälligkeit, z. B. «Mo., 7. Dez.» oder «Mo., 7. Dez., 14:00».
    func due(_ due: DueDate) -> String {
        due.hasTime ? day(due.date) + ", " + time(due.date) : day(due.date)
    }

    /// Termin, z. B. «Mo., 7. Dez., 14:00–15:30» oder «Mo., 7. Dez., ganztägig».
    func event(_ event: MaatCore.AppleEvent) -> String {
        if event.isAllDay {
            return day(event.start) + ", ganztägig"
        }
        if calendar.isDate(event.start, inSameDayAs: event.end) || event.end <= event.start {
            return day(event.start) + ", " + time(event.start) + "–" + time(event.end)
        }
        return day(event.start) + ", " + time(event.start) + " – " + day(event.end) + ", " + time(event.end)
    }

    /// Zeitpunkt eines Eintrags: Terminbeginn oder Fälligkeit; `nil` ohne Zeitangabe.
    func when(_ item: PlanItem) -> String? {
        if let event = item.event {
            return self.event(event)
        }
        if let due = item.reminder?.due {
            return self.due(due)
        }
        return nil
    }

    /// Offene Aufgabe mit Fälligkeit vor jetzt (mit Uhrzeit) bzw. vor heute (ohne Uhrzeit).
    func isOverdue(_ item: PlanItem, now: Date) -> Bool {
        guard let reminder = item.reminder, !reminder.isCompleted, let due = reminder.due else {
            return false
        }
        if due.hasTime {
            return due.date < now
        }
        return calendar.startOfDay(for: due.date) < calendar.startOfDay(for: now)
    }
}
