import Foundation

/// Reine Kanban-Regel (L14).
/// Stub (WP_0001): liefert `.open`; Umsetzung WP_0005.
public enum KanbanRules {
    public static func column(isCompleted: Bool, hasOpenPrerequisite: Bool, startedAt: Date?) -> KanbanColumn {
        .open
    }
}
