import Foundation

/// Reine Sichten auf einen `PlanningSnapshot`. Sie lesen nur `items` (aktive Planung); der Verlauf
/// erscheint nur in `overview`. Jede Liste ist deterministisch sortiert, letzter Entscheid die
/// Identität.
public enum Projections {
    /// - `timed`: zeitgebundene Termine, die den Tag schneiden, nach Beginn.
    /// - `allDay`: ganztägige Termine, die den Tag schneiden.
    /// - `due`: Erinnerungen mit Fälligkeit an diesem Tag.
    /// - `earmarked`: für den Tag vorgemerkte offene Erinnerungen, die nicht in `due` stehen.
    /// - `overdue`: offene Erinnerungen mit Fälligkeit vor dem Tag.
    public static func day(_ day: DayKey, in snapshot: PlanningSnapshot, calendar: Calendar) -> DayPlan {
        let interval = day.interval(in: calendar)
        let items = PlanOrdering.unique(snapshot.items)

        var timed: [PlanItem] = []
        var allDay: [PlanItem] = []
        var due: [PlanItem] = []
        var earmarked: [PlanItem] = []
        var overdue: [PlanItem] = []

        for item in items {
            if let event = item.event {
                guard overlaps(start: event.start, end: event.end, interval) else { continue }
                if event.isAllDay {
                    allDay.append(item)
                } else {
                    timed.append(item)
                }
            } else if let reminder = item.reminder {
                let dueDay = reminder.due.map { DayKey($0.date, calendar: calendar) }
                if dueDay == day {
                    due.append(item)
                    continue
                }
                guard !reminder.isCompleted else { continue }
                if item.earmarks.contains(day) {
                    earmarked.append(item)
                }
                if let dueDay, dueDay < day {
                    overdue.append(item)
                }
            }
        }

        return DayPlan(
            day: day,
            timed: timed.sorted(by: PlanOrdering.precedes),
            allDay: allDay.sorted(by: PlanOrdering.precedes),
            due: due.sorted(by: PlanOrdering.precedes),
            earmarked: earmarked.sorted(by: PlanOrdering.precedes),
            overdue: overdue.sorted(by: PlanOrdering.precedes)
        )
    }

    /// Sieben Tage ab dem Montag der Woche des Tags (unabhängig vom Wochenbeginn des Kalenders);
    /// `deadlines` = Einträge mit `isDeadline`, deren Zeitpunkt in dieser Woche liegt, nach Zeit.
    public static func week(containing day: DayKey, in snapshot: PlanningSnapshot, calendar: Calendar) -> WeekPlan {
        let dayStart = day.start(in: calendar)
        let weekday = calendar.component(.weekday, from: dayStart)
        // 1 = Sonntag … 7 = Samstag; Tage seit Montag.
        let sinceMonday = (weekday + 5) % 7
        var days: [DayKey] = []
        for offset in 0..<7 {
            let date = calendar.date(byAdding: .day, value: offset - sinceMonday, to: dayStart)
                ?? dayStart.addingTimeInterval(TimeInterval((offset - sinceMonday) * 86_400))
            days.append(DayKey(date, calendar: calendar))
        }
        let dayPlans = days.map { Projections.day($0, in: snapshot, calendar: calendar) }

        let weekDays = Set(days)
        let deadlines = PlanOrdering.unique(snapshot.items).filter { item in
            guard item.isDeadline, let time = PlanOrdering.time(of: item) else { return false }
            return weekDays.contains(DayKey(time, calendar: calendar))
        }
        return WeekPlan(days: dayPlans, deadlines: deadlines.sorted(by: PlanOrdering.precedes))
    }

    /// Alle Erinnerungen ohne `isDeadline`, jede Identität einmal, gefiltert auf Bereiche
    /// (`nil` = alle); je Spalte nach Fälligkeit (ohne zuletzt), dann Titel.
    public static func kanban(areaIDs: Set<MaatID>?, in snapshot: PlanningSnapshot) -> KanbanBoard {
        var board = KanbanBoard(open: [], inProgress: [], blocked: [], done: [])
        let tasks = PlanOrdering.unique(snapshot.items).filter { item in
            guard item.reminder != nil, !item.isDeadline else { return false }
            guard let areaIDs else { return true }
            return !item.areaIDs.isDisjoint(with: areaIDs)
        }
        for item in tasks.sorted(by: PlanOrdering.precedes) {
            let column = item.kanban
                ?? KanbanRules.column(
                    isCompleted: item.reminder?.isCompleted ?? false,
                    hasOpenPrerequisite: !item.blockers.isEmpty,
                    startedAt: item.record?.startedAt
                )
            switch column {
            case .open: board.open.append(item)
            case .inProgress: board.inProgress.append(item)
            case .blocked: board.blocked.append(item)
            case .done: board.done.append(item)
            }
        }
        return board
    }

    /// Ein Bereich oder mehrere kombiniert; jede Identität einmal.
    /// Fristen nur unter `deadlines`; `openTaskCount` zählt nicht erledigte Erinnerungen unter
    /// `tasks`; `bookedSeconds` summiert über eindeutige Identitäten aus `items` und `history`.
    public static func overview(areaIDs: Set<MaatID>, in snapshot: PlanningSnapshot) -> AreaOverview {
        let members = PlanOrdering.unique(snapshot.items).filter { !$0.areaIDs.isDisjoint(with: areaIDs) }
        let pastMembers = PlanOrdering.unique(snapshot.history).filter { !$0.areaIDs.isDisjoint(with: areaIDs) }

        let deadlines = members.filter(\.isDeadline).sorted(by: PlanOrdering.precedes)
        let events = members.filter { !$0.isDeadline && $0.entity == .event }.sorted(by: PlanOrdering.precedes)
        let tasks = members.filter { !$0.isDeadline && $0.entity == .reminder }.sorted(by: PlanOrdering.precedes)
        let openTaskCount = tasks.filter { !($0.reminder?.isCompleted ?? false) }.count

        var seen = Set<PlanItemID>()
        var booked = 0
        for item in members + pastMembers where seen.insert(item.id).inserted {
            booked += item.bookedSeconds
        }

        return AreaOverview(
            areaIDs: areaIDs,
            events: events,
            tasks: tasks,
            deadlines: deadlines,
            openTaskCount: openTaskCount,
            bookedSeconds: booked,
            history: pastMembers.sorted(by: PlanOrdering.precedes)
        )
    }

    /// Schnitt mit dem Tag; ein Termin ohne Dauer zählt an seinem Beginn.
    private static func overlaps(start: Date, end: Date, _ interval: DateInterval) -> Bool {
        if end <= start {
            return start >= interval.start && start < interval.end
        }
        return start < interval.end && end > interval.start
    }
}
