import Foundation

/// Reine Kanban-Regel (L14): erledigt → `done`; sonst offene Voraussetzung und nicht begonnen →
/// `blocked`; sonst begonnen → `inProgress`; sonst `open`.
public enum KanbanRules {
    public static func column(isCompleted: Bool, hasOpenPrerequisite: Bool, startedAt: Date?) -> KanbanColumn {
        if isCompleted {
            return .done
        }
        if hasOpenPrerequisite && startedAt == nil {
            return .blocked
        }
        if startedAt != nil {
            return .inProgress
        }
        return .open
    }
}
