import Foundation
import MaatCore

/// Texte von «Heute» und «Woche». Datumsangaben mit dem Kalender und der Zeitzone der Uhr und
/// der Sprache de_CH, nie mit den Systemeinstellungen.
enum PlanText {
    static let locale = Locale(identifier: "de_CH")

    /// Kalender der Uhr mit Sprache de_CH.
    static func displayCalendar(_ base: Calendar) -> Calendar {
        var calendar = base
        calendar.locale = locale
        return calendar
    }

    /// 24-Stunden-Zeit aus den Kalenderkomponenten, z. B. «07:05».
    static func time(_ date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return clock(hour: parts.hour ?? 0, minute: parts.minute ?? 0)
    }

    /// Minute der Wanduhr als Uhrzeit, z. B. 360 → «06:00», 1440 → «24:00».
    static func minuteLabel(_ minute: Int) -> String {
        clock(hour: minute / 60, minute: minute % 60)
    }

    /// Zum Beispiel «Montag, 7. Dezember 2026».
    static func dayTitle(_ day: DayKey, calendar: Calendar) -> String {
        format(day, "EEEE, d. MMMM y", calendar: calendar)
    }

    /// Zum Beispiel «Mo».
    static func weekdayShort(_ day: DayKey, calendar: Calendar) -> String {
        let text = format(day, "EEE", calendar: calendar)
        return text.hasSuffix(".") ? String(text.dropLast()) : text
    }

    /// Zum Beispiel «7.12.».
    static func dayShort(_ day: DayKey) -> String {
        String(day.day) + "." + String(day.month) + "."
    }

    /// Zum Beispiel «Mo, 30. Nov.».
    static func dayMedium(_ date: Date, calendar: Calendar) -> String {
        let formatter = formatter(calendar: calendar)
        formatter.dateFormat = "EEE, d. MMM"
        return formatter.string(from: date)
    }

    /// Zum Beispiel «7. – 13. Dezember 2026» oder «28. Dezember 2026 – 3. Januar 2027».
    static func weekTitle(_ days: [DayKey], calendar: Calendar) -> String {
        guard let first = days.first, let last = days.last else {
            return "Woche"
        }
        if first.year == last.year, first.month == last.month {
            return String(first.day) + ". – " + format(last, "d. MMMM y", calendar: calendar)
        }
        if first.year == last.year {
            return format(first, "d. MMMM", calendar: calendar) + " – " + format(last, "d. MMMM y", calendar: calendar)
        }
        return format(first, "d. MMMM y", calendar: calendar) + " – " + format(last, "d. MMMM y", calendar: calendar)
    }

    /// Zeitspanne eines Termins, gesehen vom Tag `day`; Zeitpunkte an anderen Tagen mit Datum.
    static func timeRange(_ item: PlanItem, on day: DayKey, calendar: Calendar) -> String {
        guard let span = PlanDisplay.timedSpan(of: item) else {
            return ""
        }
        let start = moment(span.start, on: day, calendar: calendar)
        guard span.end > span.start else {
            return start
        }
        return start + "–" + moment(span.end, on: day, calendar: calendar)
    }

    /// Fälligkeit einer Erinnerung, gesehen vom Tag `day`: Uhrzeit am selben Tag, sonst Datum.
    static func due(_ item: PlanItem, on day: DayKey, calendar: Calendar) -> String? {
        guard let due = item.reminder?.due else {
            return nil
        }
        if DayKey(due.date, calendar: calendar) == day {
            return due.hasTime ? "Fällig " + time(due.date, calendar: calendar) : "Ohne Uhrzeit"
        }
        var text = "Fällig " + dayMedium(due.date, calendar: calendar)
        if due.hasTime {
            text += ", " + time(due.date, calendar: calendar)
        }
        return text
    }

    /// Titel für die Anzeige; leere Titel werden benannt.
    static func title(_ item: PlanItem) -> String {
        let trimmed = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Ohne Titel" : item.title
    }

    // MARK: Hilfen

    private static func moment(_ date: Date, on day: DayKey, calendar: Calendar) -> String {
        let text = time(date, calendar: calendar)
        let other = DayKey(date, calendar: calendar)
        guard other != day else {
            return text
        }
        return String(other.day) + "." + String(other.month) + ". " + text
    }

    private static func clock(hour: Int, minute: Int) -> String {
        (hour < 10 ? "0" : "") + String(hour) + ":" + (minute < 10 ? "0" : "") + String(minute)
    }

    private static func format(_ day: DayKey, _ pattern: String, calendar: Calendar) -> String {
        let formatter = formatter(calendar: calendar)
        formatter.dateFormat = pattern
        // Tagesmitte, damit Tage ohne Mitternacht (Zeitumstellung) sicher getroffen werden.
        let date = day.interval(in: calendar).start.addingTimeInterval(12 * 3600)
        return formatter.string(from: date)
    }

    private static func formatter(calendar: Calendar) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = displayCalendar(calendar)
        formatter.timeZone = calendar.timeZone
        return formatter
    }
}
