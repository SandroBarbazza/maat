import Foundation

/// Reine Umplanung (L17, L35).
/// Stub (WP_0001): Plan mit der Anfrage, ohne Änderungen und Konflikte; Umsetzung WP_0006.
public enum RescheduleEngine {
    public static func plan(
        _ request: MoveRequest,
        in snapshot: PlanningSnapshot,
        settings: PlanningSettings,
        calendar: Calendar,
        ids: any IDGenerating
    ) -> ReschedulePlan {
        ReschedulePlan(request: request, changes: [], conflicts: [])
    }
}
