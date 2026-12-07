import Foundation
import MaatCore

/// Gemeinsame, reine Rechnungen von «Heute» und «Woche». Alle Zeiten rechnen im Kalender der Uhr
/// der Umgebung, nie in UTC und nie mit `TimeZone.current`.
enum PlanDisplay {
    // MARK: Jetzt, Als Nächstes, Überschneidungen

    /// Zeitgebundener Termin (nicht ganztägig) mit Beginn und Ende, sonst `nil`.
    static func timedSpan(of item: PlanItem) -> (start: Date, end: Date)? {
        guard let event = item.event, !event.isAllDay else {
            return nil
        }
        return (event.start, event.end)
    }

    /// Laufender Eintrag: Beginn ≤ jetzt < Ende; bei mehreren der mit dem frühesten Beginn,
    /// bei gleichem Beginn der zuerst gelistete.
    static func current(in items: [PlanItem], now: Date) -> PlanItem? {
        var best: (item: PlanItem, start: Date)?
        for item in items {
            guard let span = timedSpan(of: item), span.start <= now, now < span.end else {
                continue
            }
            if let found = best, found.start <= span.start {
                continue
            }
            best = (item, span.start)
        }
        return best?.item
    }

    /// Nächster Eintrag: frühester Beginn echt nach jetzt.
    static func next(in items: [PlanItem], now: Date) -> PlanItem? {
        var best: (item: PlanItem, start: Date)?
        for item in items {
            guard let span = timedSpan(of: item), span.start > now else {
                continue
            }
            if let found = best, found.start <= span.start {
                continue
            }
            best = (item, span.start)
        }
        return best?.item
    }

    /// Läuft der Eintrag zum Zeitpunkt `now`?
    static func isRunning(_ item: PlanItem, now: Date) -> Bool {
        guard let span = timedSpan(of: item) else {
            return false
        }
        return span.start <= now && now < span.end
    }

    /// Zeitgebundene Einträge, die einen anderen echt schneiden. Sich berührende Enden zählen
    /// nicht, ebenso wenig ganztägige Einträge, Erinnerungen und Einträge ohne Dauer.
    static func overlapping(_ items: [PlanItem]) -> Set<PlanItemID> {
        var seen = Set<PlanItemID>()
        var spans: [(id: PlanItemID, start: Date, end: Date)] = []
        for item in items where seen.insert(item.id).inserted {
            guard let span = timedSpan(of: item), span.end > span.start else {
                continue
            }
            spans.append((item.id, span.start, span.end))
        }
        spans.sort { $0.start < $1.start }

        var result = Set<PlanItemID>()
        for index in spans.indices {
            var other = index + 1
            while other < spans.count, spans[other].start < spans[index].end {
                result.insert(spans[index].id)
                result.insert(spans[other].id)
                other += 1
            }
        }
        return result
    }

    // MARK: Handlungen

    static func lookup(_ id: PlanItemID, in snapshot: PlanningSnapshot?) -> PlanItem? {
        snapshot?.items.first { $0.id == id }
    }

    /// Umplanung mit genau einem Block auf den gewünschten Beginn. Das Ende behält die bisherige
    /// Dauer eines zeitgebundenen Termins, sonst bleibt es offen.
    static func moveRequest(_ id: PlanItemID, toStart start: Date, snapshot: PlanningSnapshot?) -> SheetRequest {
        var end: Date?
        if let item = lookup(id, in: snapshot), let span = timedSpan(of: item), span.end > span.start {
            end = start.addingTimeInterval(span.end.timeIntervalSince(span.start))
        }
        let move = BlockMove(item: id, newStart: start, newEnd: end)
        return .reschedule(MoveRequest(moves: [move]))
    }

    /// Neuer Termin; Zeiten nur aus einer Geste des Nutzers. Ohne Beginn bleibt alles leer,
    /// ohne positive Dauer bleibt das Ende leer.
    static func newEventRequest(start: Date?, minutes: Int?) -> SheetRequest {
        var end: Date?
        if let start, let minutes, minutes > 0 {
            end = start.addingTimeInterval(Double(minutes) * 60)
        }
        let seed = NewEventSeed(start: start, end: start == nil ? nil : end, isWorkBlock: false, tasks: [])
        return .editor(.newEvent(seed))
    }

    // MARK: Zeiträume

    /// Montag der Woche des Tages, wie in den Projektionen.
    static func weekDays(containing day: DayKey, calendar: Calendar) -> [DayKey] {
        Projections.week(containing: day, in: .empty, calendar: calendar).days.map(\.day)
    }

    /// Montag 00:00 bis folgender Montag 00:00 im Kalender der Uhr.
    static func weekInterval(containing day: DayKey, calendar: Calendar) -> DateInterval {
        let days = weekDays(containing: day, calendar: calendar)
        guard let first = days.first, let last = days.last else {
            return day.interval(in: calendar)
        }
        let start = first.interval(in: calendar).start
        let end = last.interval(in: calendar).end
        guard end > start else {
            return day.interval(in: calendar)
        }
        return DateInterval(start: start, end: end)
    }

    /// Liegt `interval` vollständig im geladenen Fenster?
    static func covers(_ window: DateInterval, _ interval: DateInterval) -> Bool {
        window.start <= interval.start && interval.end <= window.end
    }

    /// Zeitpunkt eines Eintrags: Termin Beginn, Erinnerung Fälligkeit.
    static func time(of item: PlanItem) -> Date? {
        if let event = item.event {
            return event.start
        }
        if let reminder = item.reminder {
            return reminder.due?.date
        }
        return item.record?.lastKnown.date
    }

    // MARK: Zeitachse

    /// Minute der Wanduhr am Tag (0…1440); Zeitpunkte vor dem Tag ergeben 0, danach 1440.
    static func wallMinute(_ date: Date, on day: DayKey, calendar: Calendar) -> Int {
        let interval = day.interval(in: calendar)
        if date <= interval.start {
            return 0
        }
        if date >= interval.end {
            return minutesPerDay
        }
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        let minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        return min(max(minute, 0), minutesPerDay)
    }

    /// Zeitpunkt einer Minute der Wanduhr am Tag. Fehlt die Uhrzeit wegen einer Zeitumstellung,
    /// gilt die nächste gültige.
    static func date(atWallMinute minute: Int, on day: DayKey, calendar: Calendar) -> Date {
        let interval = day.interval(in: calendar)
        guard minute > 0 else {
            return interval.start
        }
        guard minute < minutesPerDay else {
            return interval.end
        }
        let hour = minute / 60
        let rest = minute % 60
        if let date = calendar.date(bySettingHour: hour, minute: rest, second: 0, of: interval.start),
           date >= interval.start, date < interval.end {
            return date
        }
        return interval.start.addingTimeInterval(Double(minute) * 60)
    }

    /// Neuer Beginn nach einer Ziehbewegung, eingerastet auf 5 Minuten. `nil`, wenn sich nichts
    /// ändert oder der Eintrag kein zeitgebundener Termin ist.
    static func movedStart(of item: PlanItem, byMinutes minutes: Double, days: Int, calendar: Calendar) -> Date? {
        guard let span = timedSpan(of: item), minutes.isFinite else {
            return nil
        }
        let halfStep = Double(snapMinutes) / 2
        guard abs(minutes) >= halfStep || days != 0 else {
            return nil
        }
        var target = span.start
        if abs(minutes) >= halfStep {
            let raw = span.start.addingTimeInterval(minutes * 60).timeIntervalSinceReferenceDate
            let step = Double(snapMinutes) * 60
            target = Date(timeIntervalSinceReferenceDate: (raw / step).rounded() * step)
        }
        if days != 0 {
            guard let shifted = calendar.date(byAdding: .day, value: days, to: target) else {
                return nil
            }
            target = shifted
        }
        return target == span.start ? nil : target
    }

    /// Minute abgerundet bzw. aufgerundet auf das Raster.
    static func snapDown(_ minute: Int) -> Int {
        (minute / snapMinutes) * snapMinutes
    }

    static func snapUp(_ minute: Int) -> Int {
        ((minute + snapMinutes - 1) / snapMinutes) * snapMinutes
    }

    static let minutesPerDay = 24 * 60
    static let snapMinutes = 5
    /// Vorgabe der Zeitachse 06:00–22:00; frühere oder spätere Einträge erweitern sie.
    static let defaultAxisStart = 6 * 60
    static let defaultAxisEnd = 22 * 60
    /// Mindestdauer eines Eintrags in der Darstellung, damit kurze Einträge lesbar bleiben.
    static let minimumDisplayMinutes = 25

    /// Sichtbarer Bereich der Zeitachse in ganzen Stunden für die zeitgebundenen Einträge der Tage.
    static func axisRange(_ days: [(day: DayKey, items: [PlanItem])], calendar: Calendar) -> ClosedRange<Int> {
        var lower = defaultAxisStart
        var upper = defaultAxisEnd
        for entry in days {
            for item in entry.items {
                guard let span = timedSpan(of: item) else {
                    continue
                }
                let start = wallMinute(span.start, on: entry.day, calendar: calendar)
                let end = max(wallMinute(span.end, on: entry.day, calendar: calendar), start + minimumDisplayMinutes)
                lower = min(lower, (start / 60) * 60)
                upper = max(upper, min(((end + 59) / 60) * 60, minutesPerDay))
            }
        }
        lower = max(0, lower)
        upper = min(minutesPerDay, max(upper, lower + 60))
        return lower...upper
    }

    /// Platz eines Eintrags in der Zeitachse eines Tages: Minuten der Wanduhr und Spalte bei
    /// Überschneidungen.
    struct Slot: Identifiable {
        var item: PlanItem
        var startMinute: Int
        var endMinute: Int
        var lane: Int
        var laneCount: Int

        var id: PlanItemID { item.id }
    }

    /// Verteilt die zeitgebundenen Einträge eines Tages auf Spalten: Einträge, die sich in der
    /// Darstellung schneiden, stehen nebeneinander.
    static func slots(_ items: [PlanItem], on day: DayKey, calendar: Calendar) -> [Slot] {
        var seen = Set<PlanItemID>()
        var entries: [Slot] = []
        for item in items where seen.insert(item.id).inserted {
            guard let span = timedSpan(of: item) else {
                continue
            }
            let start = wallMinute(span.start, on: day, calendar: calendar)
            let end = max(wallMinute(span.end, on: day, calendar: calendar), start)
            entries.append(Slot(item: item, startMinute: start, endMinute: end, lane: 0, laneCount: 1))
        }
        // Stabil nach Beginn; die Reihenfolge der Projektion entscheidet bei Gleichstand.
        let ordered = entries.enumerated().sorted { lhs, rhs in
            if lhs.element.startMinute != rhs.element.startMinute {
                return lhs.element.startMinute < rhs.element.startMinute
            }
            return lhs.offset < rhs.offset
        }.map(\.element)

        var result: [Slot] = []
        var cluster: [Slot] = []
        var laneEnds: [Int] = []
        var clusterEnd = Int.min

        func closeCluster() {
            let count = max(laneEnds.count, 1)
            for var slot in cluster {
                slot.laneCount = count
                result.append(slot)
            }
            cluster = []
            laneEnds = []
        }

        for var slot in ordered {
            let visualEnd = max(slot.endMinute, slot.startMinute + minimumDisplayMinutes)
            if !cluster.isEmpty, slot.startMinute >= clusterEnd {
                closeCluster()
            }
            if let lane = laneEnds.firstIndex(where: { $0 <= slot.startMinute }) {
                slot.lane = lane
                laneEnds[lane] = visualEnd
            } else {
                slot.lane = laneEnds.count
                laneEnds.append(visualEnd)
            }
            clusterEnd = cluster.isEmpty ? visualEnd : max(clusterEnd, visualEnd)
            cluster.append(slot)
        }
        closeCluster()
        return result
    }
}
