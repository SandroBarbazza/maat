import Foundation

/// Reine Rechnung für Serien «ab Erledigung» (L15).
/// Stub (WP_0001): gibt `previous` zurück; Umsetzung WP_0011.
public enum RecurrenceMath {
    public static func nextDue(
        afterCompletion completion: Date,
        previous: DueDate,
        interval: RecurrenceInterval,
        calendar: Calendar
    ) -> DueDate {
        previous
    }
}
