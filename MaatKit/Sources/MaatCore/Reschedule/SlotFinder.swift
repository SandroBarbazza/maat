import Foundation

/// Reine Suche nach Ersatzterminen (L17).
///
/// - Suchbereich: der Kalendertag von `reference` und `searchDays` Kalendertage davor und danach.
/// - Kandidaten beginnen auf Wanduhr-Minuten, die Vielfache von `gridMinutes` sind, nicht vor
///   `earliest`, und liegen ganz im Tagesfenster ihres Tages (Ende am Fensterende ist zulässig).
/// - Geeignet ist ein Kandidat, der kein belegtes Intervall schneidet; Berührung ist erlaubt.
/// - Rang: Abstand des Beginns zu `reference` in ganzen Minuten plus 30 Strafminuten, wenn der Abstand
///   zum nächsten belegten Nachbarn davor oder danach unter `preferredGapMinutes` liegt.
/// - Ergebnis nach `score`, dann Beginn; höchstens `limit`. Unbrauchbare Einstellungen ergeben `[]`.
public enum SlotFinder {
    /// Strafminuten für einen knappen Übergang (L17).
    static let tightPenaltyMinutes = 30
    /// Obergrenze der Suchtage, damit keine Schleife ausufert.
    static let maxSearchDays = 3660

    public static func slots(
        duration: TimeInterval,
        near reference: Date,
        earliest: Date,
        busy: [BusyInterval],
        settings: PlanningSettings,
        calendar: Calendar,
        limit: Int
    ) -> [SlotCandidate] {
        let grid = settings.gridMinutes
        guard limit > 0,
              grid > 0,
              settings.searchDays >= 0,
              duration.isFinite,
              duration > 0,
              reference.timeIntervalSinceReferenceDate.isFinite,
              earliest.timeIntervalSinceReferenceDate.isFinite,
              let window = RescheduleMath.windowMinutes(settings),
              duration <= Double(window.end - window.start) * 60
        else {
            return []
        }
        let searchDays = min(settings.searchDays, maxSearchDays)
        let occupants = busy.map { RescheduleMath.Occupant(interval: $0.interval, title: $0.title) }
        let referenceDay = calendar.startOfDay(for: reference)
        let firstMinute = window.start % grid == 0 ? window.start : (window.start / grid + 1) * grid

        var seenStarts = Set<Date>()
        var candidates: [SlotCandidate] = []
        for offset in -searchDays...searchDays {
            guard let day = calendar.date(byAdding: .day, value: offset, to: referenceDay),
                  let dayWindow = RescheduleMath.dayWindow(ofDayContaining: day, settings: settings, calendar: calendar),
                  dayWindow.end > earliest
            else {
                continue
            }
            var minute = firstMinute
            while minute < window.end {
                if let start = RescheduleMath.wallClock(minutes: minute, ofDayContaining: day, calendar: calendar) {
                    let end = start.addingTimeInterval(duration)
                    if end > dayWindow.end {
                        break
                    }
                    if start >= earliest,
                       start >= dayWindow.start,
                       !seenStarts.contains(start),
                       let candidate = evaluate(
                           start: start,
                           duration: duration,
                           reference: reference,
                           occupants: occupants,
                           preferredGapMinutes: settings.preferredGapMinutes
                       ) {
                        seenStarts.insert(start)
                        candidates.append(candidate)
                    }
                }
                let (next, overflow) = minute.addingReportingOverflow(grid)
                if overflow {
                    break
                }
                minute = next
            }
        }
        candidates.sort { lhs, rhs in
            if lhs.score != rhs.score {
                return lhs.score < rhs.score
            }
            return lhs.interval.start < rhs.interval.start
        }
        return Array(candidates.prefix(limit))
    }

    /// Bewertet einen Kandidaten; `nil`, wenn er ein belegtes Intervall schneidet.
    private static func evaluate(
        start: Date,
        duration: TimeInterval,
        reference: Date,
        occupants: [RescheduleMath.Occupant],
        preferredGapMinutes: Int
    ) -> SlotCandidate? {
        guard let interval = RescheduleMath.interval(start: start, duration: duration) else {
            return nil
        }
        for occupant in occupants where RescheduleMath.overlaps(occupant.interval, interval) {
            return nil
        }
        let distance = RescheduleMath.wholeMinutes(abs(start.timeIntervalSince(reference)))
        guard let tight = RescheduleMath.tightNeighbor(
            of: interval,
            among: occupants,
            preferredGapMinutes: preferredGapMinutes
        ) else {
            return SlotCandidate(interval: interval, distanceMinutes: distance, score: distance)
        }
        return SlotCandidate(
            interval: interval,
            distanceMinutes: distance,
            tightNeighbor: tight.title,
            gapMinutes: tight.gapMinutes,
            score: RescheduleMath.saturatingAdd(distance, tightPenaltyMinutes)
        )
    }
}
