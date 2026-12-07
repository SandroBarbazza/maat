import Foundation
import MaatCore

/// Termin, wie ihn die Brücke aus dem Apple-Bestand liest.
public struct RawEvent: Sendable, Equatable {
    public var itemID: String
    public var externalID: String?
    public var calendarID: String
    public var sourceID: String
    public var title: String?
    public var start: Date
    public var end: Date
    public var isAllDay: Bool
    public var location: String?
    public var notes: String?
    public var recurrence: RecurrenceRule?
    public var occurrenceDate: Date?
    public var isDetached: Bool
    public var hasAlarms: Bool
    public var lastModified: Date?

    public init(
        itemID: String,
        externalID: String? = nil,
        calendarID: String,
        sourceID: String,
        title: String? = nil,
        start: Date,
        end: Date,
        isAllDay: Bool,
        location: String? = nil,
        notes: String? = nil,
        recurrence: RecurrenceRule? = nil,
        occurrenceDate: Date? = nil,
        isDetached: Bool,
        hasAlarms: Bool,
        lastModified: Date? = nil
    ) {
        self.itemID = itemID
        self.externalID = externalID
        self.calendarID = calendarID
        self.sourceID = sourceID
        self.title = title
        self.start = start
        self.end = end
        self.isAllDay = isAllDay
        self.location = location
        self.notes = notes
        self.recurrence = recurrence
        self.occurrenceDate = occurrenceDate
        self.isDetached = isDetached
        self.hasAlarms = hasAlarms
        self.lastModified = lastModified
    }
}

/// Erinnerung, wie sie die Brücke aus dem Apple-Bestand liest.
public struct RawReminder: Sendable, Equatable {
    public var itemID: String
    public var externalID: String?
    public var calendarID: String
    public var sourceID: String
    public var title: String?
    public var dueComponents: DateComponents?
    public var priority: Int
    public var isCompleted: Bool
    public var completionDate: Date?
    public var notes: String?
    public var recurrence: RecurrenceRule?
    public var hasAlarms: Bool
    public var creationDate: Date?
    public var lastModified: Date?

    public init(
        itemID: String,
        externalID: String? = nil,
        calendarID: String,
        sourceID: String,
        title: String? = nil,
        dueComponents: DateComponents? = nil,
        priority: Int,
        isCompleted: Bool,
        completionDate: Date? = nil,
        notes: String? = nil,
        recurrence: RecurrenceRule? = nil,
        hasAlarms: Bool,
        creationDate: Date? = nil,
        lastModified: Date? = nil
    ) {
        self.itemID = itemID
        self.externalID = externalID
        self.calendarID = calendarID
        self.sourceID = sourceID
        self.title = title
        self.dueComponents = dueComponents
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

/// Änderungen an einem Termin. `nil` = Feld nicht anfassen; bei doppelt optionalen Feldern
/// bedeutet `.some(nil)` ausdrückliches Leeren.
public struct RawEventChanges: Sendable, Equatable {
    public var title: String?
    public var start: Date?
    public var end: Date?
    public var isAllDay: Bool?
    public var location: String??
    public var notes: String??
    public var calendarID: String?
    public var recurrence: RecurrenceRule??

    public init(
        title: String? = nil,
        start: Date? = nil,
        end: Date? = nil,
        isAllDay: Bool? = nil,
        location: String?? = nil,
        notes: String?? = nil,
        calendarID: String? = nil,
        recurrence: RecurrenceRule?? = nil
    ) {
        self.title = title
        self.start = start
        self.end = end
        self.isAllDay = isAllDay
        self.location = location
        self.notes = notes
        self.calendarID = calendarID
        self.recurrence = recurrence
    }
}

/// Änderungen an einer Erinnerung. `nil` = Feld nicht anfassen; bei doppelt optionalen Feldern
/// bedeutet `.some(nil)` ausdrückliches Leeren.
public struct RawReminderChanges: Sendable, Equatable {
    public var title: String?
    public var dueComponents: DateComponents??
    public var priority: Int?
    public var notes: String??
    public var calendarID: String?
    public var recurrence: RecurrenceRule??
    public var isCompleted: Bool?
    public var completionDate: Date??

    public init(
        title: String? = nil,
        dueComponents: DateComponents?? = nil,
        priority: Int? = nil,
        notes: String?? = nil,
        calendarID: String? = nil,
        recurrence: RecurrenceRule?? = nil,
        isCompleted: Bool? = nil,
        completionDate: Date?? = nil
    ) {
        self.title = title
        self.dueComponents = dueComponents
        self.priority = priority
        self.notes = notes
        self.calendarID = calendarID
        self.recurrence = recurrence
        self.isCompleted = isCompleted
        self.completionDate = completionDate
    }
}

/// Fehler der Brücke. Texte enthalten nie Inhalte eines Eintrags.
public enum BridgeError: Error, Equatable, Sendable {
    case notFound
    case readOnly
    case failed(String)
}

/// Dünne Schicht über EventKit. Alle Entscheidungen liegen in `EventKitAppleData`.
public protocol EventStoreBridge: Sendable {
    func authorization(_ entity: AppleEntity) -> AccessState
    func requestFullAccess(_ entity: AppleEntity) async throws -> Bool
    func reset()
    func calendars(_ entity: AppleEntity) -> [AppleCalendar]
    func defaultCalendarID(_ entity: AppleEntity) -> String?
    func events(from: Date, to: Date, calendarIDs: [String]?) -> [RawEvent]
    func reminders(calendarIDs: [String]?, includeIncomplete: Bool, completedFrom: Date?) async -> [RawReminder]
    func event(itemID: String, occurrenceDate: Date?) -> RawEvent?
    func reminder(itemID: String) -> RawReminder?
    func itemIDs(externalID: String, entity: AppleEntity) -> [String]
    /// `itemID` nil = neu.
    func saveEvent(itemID: String?, occurrenceDate: Date?, changes: RawEventChanges, futureEvents: Bool) throws -> RawEvent
    func removeEvent(itemID: String, occurrenceDate: Date?, futureEvents: Bool) throws
    func saveReminder(itemID: String?, changes: RawReminderChanges) throws -> RawReminder
    func removeReminder(itemID: String) throws
    func changeNotifications() -> AsyncStream<Void>
}
