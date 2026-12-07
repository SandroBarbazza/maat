import Foundation

/// Reine Rechnung für Serien «ab Erledigung» (L15).
public enum RecurrenceMath {
    /// Lokaler Tag der Erledigung im übergebenen Kalender plus Intervall (Tage, Wochen, Monate, Jahre
    /// nach Kalender; Monatsende und 29. Februar werden gekürzt). Hat `previous` eine Uhrzeit, trägt
    /// das Ergebnis dieselbe lokale Uhrzeit (auch über einen Sommerzeitwechsel), sonst steht es ohne
    /// Uhrzeit auf dem Tagesbeginn. Auch eine Erledigung vor der Fälligkeit zählt ab dem Erledigungstag.
    public static func nextDue(
        afterCompletion completion: Date,
        previous: DueDate,
        interval: RecurrenceInterval,
        calendar: Calendar
    ) -> DueDate {
        let completionDay = calendar.startOfDay(for: completion)
        let value = max(1, interval.value)
        let step: DateComponents
        switch interval.unit {
        case .daily:
            step = DateComponents(day: value)
        case .weekly:
            step = DateComponents(day: 7 * value)
        case .monthly:
            step = DateComponents(month: value)
        case .yearly:
            step = DateComponents(year: value)
        }
        guard let shifted = calendar.date(byAdding: step, to: completionDay, wrappingComponents: false) else {
            return DueDate(date: completionDay, hasTime: false)
        }
        let day = calendar.dateComponents([.year, .month, .day], from: shifted)
        let dayStart = calendar.date(from: day).map { calendar.startOfDay(for: $0) } ?? calendar.startOfDay(for: shifted)
        guard previous.hasTime else {
            return DueDate(date: dayStart, hasTime: false)
        }
        let time = calendar.dateComponents([.hour, .minute, .second], from: previous.date)
        var target = DateComponents()
        target.year = day.year
        target.month = day.month
        target.day = day.day
        target.hour = time.hour
        target.minute = time.minute
        target.second = time.second
        guard let date = calendar.date(from: target) else {
            return DueDate(date: dayStart, hasTime: false)
        }
        return DueDate(date: date, hasTime: true)
    }
}
