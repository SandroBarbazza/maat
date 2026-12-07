import Foundation

public struct EventDraft: Sendable, Equatable, Codable {
    public var calendarID: String?
    public var title: String
    public var start: Date
    public var end: Date
    public var isAllDay: Bool
    public var location: String?
    public var notes: String?
    public var recurrence: RecurrenceRule?

    public init(
        calendarID: String? = nil,
        title: String,
        start: Date,
        end: Date,
        isAllDay: Bool,
        location: String? = nil,
        notes: String? = nil,
        recurrence: RecurrenceRule? = nil
    ) {
        self.calendarID = calendarID
        self.title = title
        self.start = start
        self.end = end
        self.isAllDay = isAllDay
        self.location = location
        self.notes = notes
        self.recurrence = recurrence
    }
}

public struct EventPatch: Sendable, Equatable, Codable {
    public var title: FieldChange<String>
    public var start: FieldChange<Date>
    public var end: FieldChange<Date>
    public var isAllDay: FieldChange<Bool>
    public var location: FieldChange<String?>
    public var notes: FieldChange<String?>
    public var calendarID: FieldChange<String>
    public var recurrence: FieldChange<RecurrenceRule?>

    /// Alle Felder `.keep`.
    public init() {
        self.title = .keep
        self.start = .keep
        self.end = .keep
        self.isAllDay = .keep
        self.location = .keep
        self.notes = .keep
        self.calendarID = .keep
        self.recurrence = .keep
    }
}

public struct ReminderDraft: Sendable, Equatable, Codable {
    public var calendarID: String?
    public var title: String
    public var due: DueDate?
    public var priority: Int
    public var notes: String?
    public var recurrence: RecurrenceRule?

    public init(
        calendarID: String? = nil,
        title: String,
        due: DueDate? = nil,
        priority: Int,
        notes: String? = nil,
        recurrence: RecurrenceRule? = nil
    ) {
        self.calendarID = calendarID
        self.title = title
        self.due = due
        self.priority = priority
        self.notes = notes
        self.recurrence = recurrence
    }
}

public struct ReminderPatch: Sendable, Equatable, Codable {
    public var title: FieldChange<String>
    public var due: FieldChange<DueDate?>
    public var priority: FieldChange<Int>
    public var notes: FieldChange<String?>
    public var calendarID: FieldChange<String>
    public var recurrence: FieldChange<RecurrenceRule?>
    public var isCompleted: FieldChange<Bool>
    public var completionDate: FieldChange<Date?>

    /// Alle Felder `.keep`.
    public init() {
        self.title = .keep
        self.due = .keep
        self.priority = .keep
        self.notes = .keep
        self.calendarID = .keep
        self.recurrence = .keep
        self.isCompleted = .keep
        self.completionDate = .keep
    }
}

public struct ReminderQuery: Sendable, Equatable {
    public var calendarIDs: Set<String>?
    public var includeIncomplete: Bool
    /// `nil` = keine erledigten.
    public var completedSince: Date?

    public init(calendarIDs: Set<String>? = nil, includeIncomplete: Bool, completedSince: Date? = nil) {
        self.calendarIDs = calendarIDs
        self.includeIncomplete = includeIncomplete
        self.completedSince = completedSince
    }
}
