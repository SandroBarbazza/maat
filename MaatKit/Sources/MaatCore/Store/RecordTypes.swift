import Foundation

public enum LinkState: Sendable, Codable, Equatable {
    case linked
    case unavailable(since: Date)
    case ambiguous(since: Date)
    case deleted(at: Date)
}

/// Zuletzt bekannter Stand eines Apple-Eintrags.
public struct ItemFingerprint: Codable, Sendable, Equatable {
    public var title: String
    public var calendarID: String
    public var date: Date?
    public var isCompleted: Bool
    public var completionDate: Date?

    public init(
        title: String,
        calendarID: String,
        date: Date? = nil,
        isCompleted: Bool,
        completionDate: Date? = nil
    ) {
        self.title = title
        self.calendarID = calendarID
        self.date = date
        self.isCompleted = isCompleted
        self.completionDate = completionDate
    }
}

public struct RecurrenceInterval: Codable, Sendable, Equatable {
    public var value: Int
    public var unit: RecurrenceRule.Frequency

    public init(value: Int, unit: RecurrenceRule.Frequency) {
        self.value = value
        self.unit = unit
    }
}

public enum TaskRecurrence: Codable, Sendable, Equatable {
    case calendar(RecurrenceRule)
    case afterCompletion(RecurrenceInterval)
}

public struct PendingFollowUp: Codable, Sendable, Equatable {
    public var predecessorItemID: MaatID
    public var due: DueDate
    public var title: String
    public var listID: String
    public var plannedAt: Date

    public init(predecessorItemID: MaatID, due: DueDate, title: String, listID: String, plannedAt: Date) {
        self.predecessorItemID = predecessorItemID
        self.due = due
        self.title = title
        self.listID = listID
        self.plannedAt = plannedAt
    }
}

public enum SessionEventKind: String, Codable, Sendable {
    case start
    case pause
    case resume
    case stop
    case switchTask
}
