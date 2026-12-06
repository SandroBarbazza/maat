import Foundation
import MaatCore

/// Zählt die Vorkommen einer `RecurrenceRule` ab einem Anker auf, wie die In-Memory-Welt
/// sie für Terminserien und Erinnerungsserien braucht.
///
/// Regeln:
/// - Der Anker ist immer das erste Vorkommen (Index 0), wie der Stamm in EventKit.
/// - Täglich, wöchentlich, monatlich, jährlich mit Intervall; die Uhrzeit des Ankers bleibt
///   (Kalenderarithmetik in Tagen, Monaten, Jahren, damit Zeitumstellungen die Uhrzeit nicht verschieben).
/// - Wöchentlich: Wochentage aus der Regel (1 = Sonntag … 7 = Samstag), sonst der Wochentag des Ankers;
///   Wochen zählen ab der Woche des Ankers mit dem Wochenbeginn des Kalenders.
/// - Täglich mit Wochentagen: nur diese Wochentage.
/// - Monatlich und jährlich: gleicher Tag im Monat (bzw. gleicher Monat und Tag); fehlt der Tag
///   (31., 29. Februar), entfällt das Vorkommen.
/// - `occurrenceCount` zählt ab dem Anker einschliesslich; `endDate` gilt tagesgenau einschliesslich
///   (ein Vorkommen am Tag des Enddatums zählt noch).
/// - Höchstens ein Vorkommen je Kalendertag.
struct RecurrenceExpansion {
    let calendar: Calendar

    /// Obergrenze der Schritte, damit keine Aufzählung hängen kann.
    static let stepLimit = 200_000
    /// Obergrenze für das Intervall in der Arithmetik (verhindert Überläufe).
    static let intervalLimit = 10_000

    /// Ruft `body` je Vorkommen in aufsteigender Reihenfolge auf, bis `body` `false` liefert
    /// oder die Regel endet.
    func enumerate(_ rule: RecurrenceRule, anchor: Date, _ body: (_ index: Int, _ start: Date) -> Bool) {
        let interval = min(max(1, rule.interval), Self.intervalLimit)
        let endDay = rule.endDate.map { DayKey($0, calendar: calendar) }
        let limitCount = rule.occurrenceCount
        var index = 0

        func emit(_ date: Date) -> Bool {
            if let limitCount, index >= limitCount { return false }
            if let endDay, DayKey(date, calendar: calendar) > endDay { return false }
            let proceed = body(index, date)
            index += 1
            return proceed
        }

        guard emit(anchor) else { return }

        switch rule.frequency {
        case .daily:
            let filter = Self.validWeekdays(rule.weekdays)
            for step in 1...Self.stepLimit {
                guard let date = calendar.date(byAdding: .day, value: step * interval, to: anchor),
                      Self.isPlausible(date) else { return }
                if let filter, !filter.contains(calendar.component(.weekday, from: date)) { continue }
                guard emit(date) else { return }
            }
        case .weekly:
            let anchorWeekday = calendar.component(.weekday, from: anchor)
            let weekdays = Self.validWeekdays(rule.weekdays) ?? [anchorWeekday]
            let offsetInWeek = (anchorWeekday - calendar.firstWeekday + 7) % 7
            for step in 1...Self.stepLimit {
                let week = (offsetInWeek + step) / 7
                guard week % interval == 0 else { continue }
                guard let date = calendar.date(byAdding: .day, value: step, to: anchor),
                      Self.isPlausible(date) else { return }
                guard weekdays.contains(calendar.component(.weekday, from: date)) else { continue }
                guard emit(date) else { return }
            }
        case .monthly, .yearly:
            let unit: Calendar.Component = rule.frequency == .monthly ? .month : .year
            let anchorParts = calendar.dateComponents([.month, .day], from: anchor)
            for step in 1...Self.stepLimit {
                guard let date = calendar.date(byAdding: unit, value: step * interval, to: anchor),
                      Self.isPlausible(date) else { return }
                let parts = calendar.dateComponents([.month, .day], from: date)
                if parts.day != anchorParts.day { continue }
                if unit == .year, parts.month != anchorParts.month { continue }
                guard emit(date) else { return }
            }
        }
    }

    /// Index des Vorkommens, das genau um `date` beginnt, sonst `nil`.
    func index(of date: Date, rule: RecurrenceRule, anchor: Date) -> Int? {
        var found: Int?
        enumerate(rule, anchor: anchor) { index, start in
            if start == date {
                found = index
                return false
            }
            return start < date
        }
        return found
    }

    /// Beginn des letzten Vorkommens vor `date`, sonst `nil`.
    func occurrence(before date: Date, rule: RecurrenceRule, anchor: Date) -> Date? {
        var previous: Date?
        enumerate(rule, anchor: anchor) { _, start in
            guard start < date else { return false }
            previous = start
            return true
        }
        return previous
    }

    /// Erstes Vorkommen nach dem Anker, dessen lokaler Tag strikt nach `day` liegt.
    func firstOccurrence(afterDay day: DayKey, rule: RecurrenceRule, anchor: Date) -> (index: Int, start: Date)? {
        var result: (index: Int, start: Date)?
        enumerate(rule, anchor: anchor) { index, start in
            guard index > 0 else { return true }
            if DayKey(start, calendar: calendar) > day {
                result = (index, start)
                return false
            }
            return true
        }
        return result
    }

    private static func validWeekdays(_ weekdays: [Int]?) -> Set<Int>? {
        guard let weekdays else { return nil }
        let valid = Set(weekdays.filter { (1...7).contains($0) })
        return valid.isEmpty ? nil : valid
    }

    /// Schützt vor Datumswerten, mit denen Foundation nicht mehr sinnvoll rechnet.
    private static func isPlausible(_ date: Date) -> Bool {
        abs(date.timeIntervalSinceReferenceDate) < 3.0e11
    }
}
