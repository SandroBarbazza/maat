import Foundation

/// Gemeinsame reine Hilfen der Umplanung (L17, L35). Keine Uhr, kein Port, kein Zufall.
enum RescheduleMath {
    /// Minuten eines Tages; das Tagesfenster wird auf einen Kalendertag begrenzt.
    static let minutesPerDay = 1440

    /// Echte Überschneidung: Berührung (Ende gleich Beginn) zählt nicht.
    static func overlaps(_ lhs: DateInterval, _ rhs: DateInterval) -> Bool {
        lhs.start < rhs.end && rhs.start < lhs.end
    }

    /// Intervall ohne Abbruch: `nil` bei negativer oder nicht endlicher Dauer.
    static func interval(start: Date, duration: TimeInterval) -> DateInterval? {
        guard duration.isFinite, duration >= 0, start.timeIntervalSinceReferenceDate.isFinite else {
            return nil
        }
        return DateInterval(start: start, duration: duration)
    }

    /// Intervall ohne Abbruch: `nil`, wenn das Ende vor dem Beginn liegt.
    static func interval(start: Date, end: Date) -> DateInterval? {
        interval(start: start, duration: end.timeIntervalSince(start))
    }

    /// Ganze Minuten (abgerundet), ohne Überlauf.
    static func wholeMinutes(_ seconds: TimeInterval) -> Int {
        guard seconds.isFinite else {
            return seconds > 0 ? Int.max : Int.min
        }
        let minutes = (seconds / 60).rounded(.down)
        if minutes >= Double(Int.max) {
            return Int.max
        }
        if minutes <= Double(Int.min) {
            return Int.min
        }
        return Int(minutes)
    }

    /// Addition ohne Überlauf.
    static func saturatingAdd(_ lhs: Int, _ rhs: Int) -> Int {
        let (sum, overflow) = lhs.addingReportingOverflow(rhs)
        if overflow {
            return rhs > 0 ? Int.max : Int.min
        }
        return sum
    }

    /// Lokale Wanduhrzeit `minutes` (ab 00:00) des Tages, in dem `day` liegt.
    /// Auch an Tagen mit Zeitumstellung zählt die Wanduhr, nicht die verstrichene Zeit.
    static func wallClock(minutes: Int, ofDayContaining day: Date, calendar: Calendar) -> Date? {
        guard minutes >= 0 else {
            return nil
        }
        let dayOffset = minutes / minutesPerDay
        let rest = minutes % minutesPerDay
        let dayStart = calendar.startOfDay(for: day)
        let base: Date
        if dayOffset == 0 {
            base = dayStart
        } else {
            guard let shifted = calendar.date(byAdding: .day, value: dayOffset, to: dayStart) else {
                return nil
            }
            base = shifted
        }
        let parts = calendar.dateComponents([.year, .month, .day], from: base)
        var components = DateComponents()
        components.year = parts.year
        components.month = parts.month
        components.day = parts.day
        components.hour = rest / 60
        components.minute = rest % 60
        components.second = 0
        return calendar.date(from: components)
    }

    /// Wirksames Tagesfenster in Minuten, auf einen Kalendertag begrenzt; `nil`, wenn leer.
    static func windowMinutes(_ settings: PlanningSettings) -> (start: Int, end: Int)? {
        let start = max(0, settings.dayStartMinutes)
        let end = min(minutesPerDay, settings.dayEndMinutes)
        guard end > start else {
            return nil
        }
        return (start, end)
    }

    /// Tagesfenster des Tages, in dem `day` liegt.
    static func dayWindow(ofDayContaining day: Date, settings: PlanningSettings, calendar: Calendar) -> DateInterval? {
        guard let minutes = windowMinutes(settings),
              let start = wallClock(minutes: minutes.start, ofDayContaining: day, calendar: calendar),
              let end = wallClock(minutes: minutes.end, ofDayContaining: day, calendar: calendar)
        else {
            return nil
        }
        return interval(start: start, end: end)
    }

    /// Liegt `interval` ganz im Tagesfenster des Tages seines Beginns? Ende am Fensterende zählt als innen.
    static func isInsideDayWindow(_ interval: DateInterval, settings: PlanningSettings, calendar: Calendar) -> Bool {
        guard let window = dayWindow(ofDayContaining: interval.start, settings: settings, calendar: calendar) else {
            return false
        }
        return interval.start >= window.start && interval.end <= window.end
    }

    /// Ein belegter Nachbar für die Prüfung der Übergangszeit.
    struct Occupant {
        var interval: DateInterval
        var title: String
    }

    /// Knapper Nachbar: der belegte Nachbar, der am nächsten vor dem Beginn endet, und der, der am
    /// nächsten nach dem Ende beginnt; knapp, wenn der Abstand strikt unter `preferredGapMinutes` liegt
    /// (Berührung = Abstand 0). Sind beide knapp, gilt der kleinere Abstand, bei Gleichstand der frühere.
    /// Überschneidende Einträge sind keine Nachbarn. Gleichstand innerhalb einer Seite: Titel, dann Reihenfolge.
    static func tightNeighbor(
        of interval: DateInterval,
        among occupants: [Occupant],
        preferredGapMinutes: Int
    ) -> (title: String, gapMinutes: Int)? {
        var before: Occupant?
        var after: Occupant?
        for occupant in occupants {
            if occupant.interval.end <= interval.start, !overlaps(occupant.interval, interval) {
                if let current = before {
                    if occupant.interval.end > current.interval.end
                        || (occupant.interval.end == current.interval.end && occupant.title < current.title) {
                        before = occupant
                    }
                } else {
                    before = occupant
                }
            } else if occupant.interval.start >= interval.end, !overlaps(occupant.interval, interval) {
                if let current = after {
                    if occupant.interval.start < current.interval.start
                        || (occupant.interval.start == current.interval.start && occupant.title < current.title) {
                        after = occupant
                    }
                } else {
                    after = occupant
                }
            }
        }
        var tightBefore: (title: String, gapMinutes: Int)?
        if let before {
            let gap = wholeMinutes(interval.start.timeIntervalSince(before.interval.end))
            if gap < preferredGapMinutes {
                tightBefore = (before.title, gap)
            }
        }
        var tightAfter: (title: String, gapMinutes: Int)?
        if let after {
            let gap = wholeMinutes(after.interval.start.timeIntervalSince(interval.end))
            if gap < preferredGapMinutes {
                tightAfter = (after.title, gap)
            }
        }
        switch (tightBefore, tightAfter) {
        case let (.some(lhs), .some(rhs)):
            return rhs.gapMinutes < lhs.gapMinutes ? rhs : lhs
        case let (.some(lhs), .none):
            return lhs
        case let (.none, .some(rhs)):
            return rhs
        case (.none, .none):
            return nil
        }
    }

    /// Stabiler Sortierschlüssel einer Planidentität (für Gleichstände).
    static func sortKey(_ id: PlanItemID) -> String {
        switch id {
        case .record(let recordID):
            return "r|" + recordID.description
        case .apple(let key):
            let occurrence = key.occurrenceDate.map { String($0.timeIntervalSinceReferenceDate) } ?? "-"
            return "a|" + key.entity.rawValue + "|" + key.localID + "|" + key.calendarID + "|" + occurrence
        }
    }
}
