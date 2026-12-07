import Foundation

/// Gemeinsame Formate der Werkzeugantworten (C12): Zeiten ISO 8601 mit Zeitzone, Tage `YYYY-MM-DD`
/// in lokaler Zeit.
enum ToolFormat {
    /// ISO 8601 mit Versatz der Zeitzone des Kalenders, z. B. `2026-12-08T09:00:00+01:00`.
    static func time(_ date: Date, calendar: Calendar) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = calendar.timeZone
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    /// Liest eine ISO-8601-Zeit mit Zeitzone (`Z` oder Versatz), optional mit Sekundenbruchteilen.
    /// Ohne Zeitzone oder in anderer Form: `nil`.
    static func parseTime(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        if let date = formatter.date(from: text) {
            return date
        }
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: text)
    }

    /// Fälligkeit: mit Uhrzeit als Zeit, sonst als Tag.
    static func due(_ due: DueDate, calendar: Calendar) -> String {
        due.hasTime ? time(due.date, calendar: calendar) : DayKey(due.date, calendar: calendar).iso
    }

    /// Fälligkeit aus einer Eingabe: `YYYY-MM-DD` (ohne Uhrzeit) oder ISO-Zeit (mit Uhrzeit).
    static func parseDue(_ text: String, calendar: Calendar) -> DueDate? {
        if let day = DayKey(iso: text) {
            return DueDate(date: day.start(in: calendar), hasTime: false)
        }
        if let date = parseTime(text) {
            return DueDate(date: date, hasTime: true)
        }
        return nil
    }

    static func kanban(_ column: KanbanColumn) -> String {
        switch column {
        case .open: return "open"
        case .inProgress: return "in_progress"
        case .blocked: return "blocked"
        case .done: return "done"
        }
    }

    static func kanban(named name: String) -> KanbanColumn? {
        switch name {
        case "open": return .open
        case "in_progress": return .inProgress
        case "blocked": return .blocked
        case "done": return .done
        default: return nil
        }
    }

    /// Anzahl lokaler Kalendertage von `from` bis `to`, beide eingeschlossen.
    static func dayCount(from: DayKey, to: DayKey, calendar: Calendar) -> Int {
        let days = calendar.dateComponents([.day], from: from.start(in: calendar), to: to.start(in: calendar)).day ?? 0
        return days + 1
    }
}
