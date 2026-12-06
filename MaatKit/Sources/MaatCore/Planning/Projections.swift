import Foundation

/// Reine Sichten auf einen `PlanningSnapshot`.
/// Stub (WP_0001): liefert leere Ergebnisse; Umsetzung WP_0005.
public enum Projections {
    public static func day(_ day: DayKey, in snapshot: PlanningSnapshot, calendar: Calendar) -> DayPlan {
        DayPlan(day: day, timed: [], allDay: [], due: [], earmarked: [], overdue: [])
    }

    public static func week(containing day: DayKey, in snapshot: PlanningSnapshot, calendar: Calendar) -> WeekPlan {
        WeekPlan(days: [], deadlines: [])
    }

    public static func kanban(areaIDs: Set<MaatID>?, in snapshot: PlanningSnapshot) -> KanbanBoard {
        KanbanBoard(open: [], inProgress: [], blocked: [], done: [])
    }

    /// Ein Bereich oder mehrere kombiniert; jede Identität einmal.
    public static func overview(areaIDs: Set<MaatID>, in snapshot: PlanningSnapshot) -> AreaOverview {
        AreaOverview(
            areaIDs: areaIDs,
            events: [],
            tasks: [],
            deadlines: [],
            openTaskCount: 0,
            bookedSeconds: 0,
            history: []
        )
    }
}
