import Foundation

public enum AppleEntity: String, Sendable, Codable, CaseIterable {
    case event
    case reminder
}

public enum AccessState: String, Sendable, Codable {
    case notDetermined
    case denied
    case restricted
    case writeOnly
    case fullAccess
}

public struct AppleCalendar: Hashable, Sendable, Codable, Identifiable {
    public var id: String
    public var sourceID: String
    public var sourceTitle: String
    public var entity: AppleEntity
    public var title: String
    public var colorHex: String?
    public var allowsModifications: Bool

    public init(
        id: String,
        sourceID: String,
        sourceTitle: String,
        entity: AppleEntity,
        title: String,
        colorHex: String? = nil,
        allowsModifications: Bool
    ) {
        self.id = id
        self.sourceID = sourceID
        self.sourceTitle = sourceTitle
        self.entity = entity
        self.title = title
        self.colorHex = colorHex
        self.allowsModifications = allowsModifications
    }
}

public struct AppleItemKey: Hashable, Sendable, Codable {
    public var entity: AppleEntity
    public var localID: String
    public var externalID: String?
    public var calendarID: String
    public var sourceID: String
    /// Nur bei der Instanz eines Serientermins.
    public var occurrenceDate: Date?

    public init(
        entity: AppleEntity,
        localID: String,
        externalID: String? = nil,
        calendarID: String,
        sourceID: String,
        occurrenceDate: Date? = nil
    ) {
        self.entity = entity
        self.localID = localID
        self.externalID = externalID
        self.calendarID = calendarID
        self.sourceID = sourceID
        self.occurrenceDate = occurrenceDate
    }
}

public struct RecurrenceRule: Hashable, Sendable, Codable {
    public enum Frequency: String, Sendable, Codable, CaseIterable {
        case daily
        case weekly
        case monthly
        case yearly
    }

    public var frequency: Frequency
    /// Mindestens 1.
    public var interval: Int
    /// 1 = Sonntag … 7 = Samstag; `nil` = aus dem Startdatum.
    public var weekdays: [Int]?
    public var endDate: Date?
    public var occurrenceCount: Int?

    public init(
        frequency: Frequency,
        interval: Int,
        weekdays: [Int]? = nil,
        endDate: Date? = nil,
        occurrenceCount: Int? = nil
    ) {
        self.frequency = frequency
        self.interval = interval
        self.weekdays = weekdays
        self.endDate = endDate
        self.occurrenceCount = occurrenceCount
    }
}

/// Fälligkeit; ohne Uhrzeit steht `date` auf dem lokalen Tagesbeginn.
public struct DueDate: Hashable, Sendable, Codable {
    public var date: Date
    public var hasTime: Bool

    public init(date: Date, hasTime: Bool) {
        self.date = date
        self.hasTime = hasTime
    }
}

public struct AppleEvent: Hashable, Sendable, Codable {
    public var key: AppleItemKey
    public var title: String
    public var start: Date
    public var end: Date
    public var isAllDay: Bool
    public var location: String?
    public var notes: String?
    public var recurrence: RecurrenceRule?
    public var isDetached: Bool
    public var hasAlarms: Bool
    public var lastModified: Date?

    public init(
        key: AppleItemKey,
        title: String,
        start: Date,
        end: Date,
        isAllDay: Bool,
        location: String? = nil,
        notes: String? = nil,
        recurrence: RecurrenceRule? = nil,
        isDetached: Bool,
        hasAlarms: Bool,
        lastModified: Date? = nil
    ) {
        self.key = key
        self.title = title
        self.start = start
        self.end = end
        self.isAllDay = isAllDay
        self.location = location
        self.notes = notes
        self.recurrence = recurrence
        self.isDetached = isDetached
        self.hasAlarms = hasAlarms
        self.lastModified = lastModified
    }
}

public struct AppleReminder: Hashable, Sendable, Codable {
    public var key: AppleItemKey
    public var title: String
    public var due: DueDate?
    /// 0 keine, 1–9.
    public var priority: Int
    public var isCompleted: Bool
    public var completionDate: Date?
    public var notes: String?
    public var recurrence: RecurrenceRule?
    public var hasAlarms: Bool
    public var creationDate: Date?
    public var lastModified: Date?

    public init(
        key: AppleItemKey,
        title: String,
        due: DueDate? = nil,
        priority: Int,
        isCompleted: Bool,
        completionDate: Date? = nil,
        notes: String? = nil,
        recurrence: RecurrenceRule? = nil,
        hasAlarms: Bool,
        creationDate: Date? = nil,
        lastModified: Date? = nil
    ) {
        self.key = key
        self.title = title
        self.due = due
        self.priority = priority
        self.isCompleted = isCompleted
        self.completionDate = completionDate
        self.notes = notes
        self.recurrence = recurrence
        self.hasAlarms = hasAlarms
        self.creationDate = creationDate
        self.lastModified = lastModified
    }
}

public enum SeriesSpan: String, Sendable, Codable {
    case thisOccurrence
    case thisAndFuture
}
