import Foundation
import Testing
import MaatCore
import MaatApple

// Gemeinsame Hilfen der Tests von v1/WP_0003. Nur synthetische Daten; kein EventKit.

// MARK: Zeit und Kalender

/// Zeitpunkt aus einer ISO-8601-Zeichenkette in UTC. Ungültige Eingaben ergeben 1970,
/// damit ein Tippfehler den Test scheitern lässt statt den Prozess abzubrechen.
func wp0003Date(_ iso: String) -> Date {
    ISO8601DateFormatter().date(from: iso) ?? Date(timeIntervalSince1970: 0)
}

func wp0003Calendar(_ identifier: String) -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: identifier) ?? TimeZone(secondsFromGMT: 0) ?? calendar.timeZone
    calendar.locale = Locale(identifier: "de_CH")
    calendar.firstWeekday = 2
    return calendar
}

// MARK: Aufzeichnung der Brückenaufrufe

enum WP0003Call: Sendable {
    case authorization(AppleEntity)
    case requestFullAccess(AppleEntity)
    case reset
    case calendars(AppleEntity)
    case defaultCalendarID(AppleEntity)
    case events(from: Date, to: Date, calendarIDs: [String]?)
    case reminders(calendarIDs: [String]?, includeIncomplete: Bool, completedFrom: Date?)
    case event(itemID: String, occurrenceDate: Date?)
    case reminder(itemID: String)
    case itemIDs(externalID: String, entity: AppleEntity)
    case saveEvent(itemID: String?, occurrenceDate: Date?, changes: RawEventChanges, futureEvents: Bool)
    case removeEvent(itemID: String, occurrenceDate: Date?, futureEvents: Bool)
    case saveReminder(itemID: String?, changes: RawReminderChanges)
    case removeReminder(itemID: String)
    case changeNotifications

    /// Aufrufe, die Daten lesen oder schreiben (Zugriffsabfragen und Meldestrom zählen nicht).
    var isDataCall: Bool {
        switch self {
        case .authorization, .requestFullAccess, .reset, .changeNotifications:
            return false
        default:
            return true
        }
    }

    var isWriteCall: Bool {
        switch self {
        case .saveEvent, .removeEvent, .saveReminder, .removeReminder:
            return true
        default:
            return false
        }
    }

    var name: String {
        switch self {
        case .authorization: return "authorization"
        case .requestFullAccess: return "requestFullAccess"
        case .reset: return "reset"
        case .calendars: return "calendars"
        case .defaultCalendarID: return "defaultCalendarID"
        case .events: return "events"
        case .reminders: return "reminders"
        case .event: return "event"
        case .reminder: return "reminder"
        case .itemIDs: return "itemIDs"
        case .saveEvent: return "saveEvent"
        case .removeEvent: return "removeEvent"
        case .saveReminder: return "saveReminder"
        case .removeReminder: return "removeReminder"
        case .changeNotifications: return "changeNotifications"
        }
    }
}

struct WP0003EventQuery: Sendable {
    var from: Date
    var to: Date
    var calendarIDs: [String]?
}

struct WP0003ReminderFetch: Sendable {
    var calendarIDs: [String]?
    var includeIncomplete: Bool
    var completedFrom: Date?
}

struct WP0003SavedEvent: Sendable {
    var itemID: String?
    var occurrenceDate: Date?
    var changes: RawEventChanges
    var futureEvents: Bool
}

struct WP0003RemovedEvent: Sendable, Equatable {
    var itemID: String
    var occurrenceDate: Date?
    var futureEvents: Bool
}

struct WP0003SavedReminder: Sendable {
    var itemID: String?
    var changes: RawReminderChanges
}

// MARK: Double der Brücke

/// Double für `EventStoreBridge`: zeichnet jeden Aufruf mit Argumenten auf und liefert
/// vorgegebene Werte. Thread-sicher über eine Sperre.
final class WP0003Bridge: EventStoreBridge, @unchecked Sendable {
    private let lock = NSLock()

    private var authorizationState: [AppleEntity: AccessState] = [.event: .fullAccess, .reminder: .fullAccess]
    private var requestOutcome: [AppleEntity: Result<Bool, any Error>] = [:]
    private var stateAfterRequest: [AppleEntity: AccessState] = [:]
    private var calendarList: [AppleEntity: [AppleCalendar]] = [:]
    private var defaultIDs: [AppleEntity: String] = [:]
    private var storedEvents: [RawEvent] = []
    private var storedReminders: [RawReminder] = []
    private var externalIndex: [AppleEntity: [String: [String]]] = [:]
    private var writeFailure: BridgeError?
    private var continuations: [AsyncStream<Void>.Continuation] = []
    private var log: [WP0003Call] = []
    private var createdCount = 0

    init() {}

    // MARK: Steuerung

    func setAuthorization(_ state: AccessState, for entity: AppleEntity) {
        lock.withLock { authorizationState[entity] = state }
    }

    /// Ergebnis der nächsten Zugriffsanfrage und der Stand danach.
    func scriptRequest(_ entity: AppleEntity, outcome: Result<Bool, any Error>, stateAfter: AccessState) {
        lock.withLock {
            requestOutcome[entity] = outcome
            stateAfterRequest[entity] = stateAfter
        }
    }

    func setCalendars(_ calendars: [AppleCalendar], for entity: AppleEntity) {
        lock.withLock { calendarList[entity] = calendars }
    }

    func setDefaultCalendarID(_ id: String?, for entity: AppleEntity) {
        lock.withLock { defaultIDs[entity] = id }
    }

    func addEvents(_ events: [RawEvent]) {
        lock.withLock { storedEvents.append(contentsOf: events) }
    }

    func addReminders(_ reminders: [RawReminder]) {
        lock.withLock { storedReminders.append(contentsOf: reminders) }
    }

    func setItemIDs(_ ids: [String], externalID: String, entity: AppleEntity) {
        lock.withLock { externalIndex[entity, default: [:]][externalID] = ids }
    }

    /// Jeder folgende Schreib- und Löschaufruf wirft diesen Fehler.
    func failWrites(with error: BridgeError?) {
        lock.withLock { writeFailure = error }
    }

    /// Schickt eine Meldung an jeden bisher bezogenen Meldestrom.
    func emitChange() {
        let targets = lock.withLock { continuations }
        for continuation in targets {
            continuation.yield(())
        }
    }

    var notificationSubscriberCount: Int {
        lock.withLock { continuations.count }
    }

    // MARK: Auswertung

    var calls: [WP0003Call] {
        lock.withLock { log }
    }

    var dataCalls: [WP0003Call] {
        calls.filter(\.isDataCall)
    }

    var writeCalls: [WP0003Call] {
        calls.filter(\.isWriteCall)
    }

    var callNames: [String] {
        calls.map(\.name)
    }

    var eventQueries: [WP0003EventQuery] {
        calls.compactMap {
            if case let .events(from, to, ids) = $0 { return WP0003EventQuery(from: from, to: to, calendarIDs: ids) }
            return nil
        }
    }

    var reminderFetches: [WP0003ReminderFetch] {
        calls.compactMap {
            if case let .reminders(ids, open, from) = $0 {
                return WP0003ReminderFetch(calendarIDs: ids, includeIncomplete: open, completedFrom: from)
            }
            return nil
        }
    }

    var savedEvents: [WP0003SavedEvent] {
        calls.compactMap {
            if case let .saveEvent(id, occurrence, changes, future) = $0 {
                return WP0003SavedEvent(itemID: id, occurrenceDate: occurrence, changes: changes, futureEvents: future)
            }
            return nil
        }
    }

    var removedEvents: [WP0003RemovedEvent] {
        calls.compactMap {
            if case let .removeEvent(id, occurrence, future) = $0 {
                return WP0003RemovedEvent(itemID: id, occurrenceDate: occurrence, futureEvents: future)
            }
            return nil
        }
    }

    var savedReminders: [WP0003SavedReminder] {
        calls.compactMap {
            if case let .saveReminder(id, changes) = $0 { return WP0003SavedReminder(itemID: id, changes: changes) }
            return nil
        }
    }

    var removedReminderIDs: [String] {
        calls.compactMap {
            if case let .removeReminder(id) = $0 { return id }
            return nil
        }
    }

    var eventLookups: [(itemID: String, occurrenceDate: Date?)] {
        calls.compactMap {
            if case let .event(id, occurrence) = $0 { return (id, occurrence) }
            return nil
        }
    }

    var reminderLookups: [String] {
        calls.compactMap {
            if case let .reminder(id) = $0 { return id }
            return nil
        }
    }

    // MARK: EventStoreBridge

    func authorization(_ entity: AppleEntity) -> AccessState {
        lock.withLock {
            log.append(.authorization(entity))
            return authorizationState[entity] ?? .notDetermined
        }
    }

    func requestFullAccess(_ entity: AppleEntity) async throws -> Bool {
        let outcome: Result<Bool, any Error> = lock.withLock {
            log.append(.requestFullAccess(entity))
            if let after = stateAfterRequest[entity] {
                authorizationState[entity] = after
            }
            return requestOutcome[entity] ?? .success(false)
        }
        return try outcome.get()
    }

    func reset() {
        lock.withLock { log.append(.reset) }
    }

    func calendars(_ entity: AppleEntity) -> [AppleCalendar] {
        lock.withLock {
            log.append(.calendars(entity))
            return calendarList[entity] ?? []
        }
    }

    func defaultCalendarID(_ entity: AppleEntity) -> String? {
        lock.withLock {
            log.append(.defaultCalendarID(entity))
            return defaultIDs[entity]
        }
    }

    func events(from: Date, to: Date, calendarIDs: [String]?) -> [RawEvent] {
        lock.withLock {
            log.append(.events(from: from, to: to, calendarIDs: calendarIDs))
            return storedEvents.filter { event in
                let overlaps = event.start < to && event.end > from
                let inCalendars = calendarIDs.map { $0.contains(event.calendarID) } ?? true
                return overlaps && inCalendars
            }
        }
    }

    func reminders(calendarIDs: [String]?, includeIncomplete: Bool, completedFrom: Date?) async -> [RawReminder] {
        lock.withLock {
            log.append(.reminders(calendarIDs: calendarIDs, includeIncomplete: includeIncomplete, completedFrom: completedFrom))
            return storedReminders.filter { reminder in
                let inCalendars = calendarIDs.map { $0.contains(reminder.calendarID) } ?? true
                guard inCalendars else { return false }
                if reminder.isCompleted {
                    guard let completedFrom else { return false }
                    return (reminder.completionDate ?? .distantPast) >= completedFrom
                }
                return includeIncomplete
            }
        }
    }

    func event(itemID: String, occurrenceDate: Date?) -> RawEvent? {
        lock.withLock {
            log.append(.event(itemID: itemID, occurrenceDate: occurrenceDate))
            return storedEvents.first { $0.itemID == itemID && (occurrenceDate == nil || $0.occurrenceDate == occurrenceDate) }
        }
    }

    func reminder(itemID: String) -> RawReminder? {
        lock.withLock {
            log.append(.reminder(itemID: itemID))
            return storedReminders.first { $0.itemID == itemID }
        }
    }

    func itemIDs(externalID: String, entity: AppleEntity) -> [String] {
        lock.withLock {
            log.append(.itemIDs(externalID: externalID, entity: entity))
            return externalIndex[entity]?[externalID] ?? []
        }
    }

    func saveEvent(itemID: String?, occurrenceDate: Date?, changes: RawEventChanges, futureEvents: Bool) throws -> RawEvent {
        try lock.withLock {
            log.append(.saveEvent(itemID: itemID, occurrenceDate: occurrenceDate, changes: changes, futureEvents: futureEvents))
            if let writeFailure { throw writeFailure }
            var event: RawEvent
            var index: Int?
            if let itemID {
                index = storedEvents.firstIndex {
                    $0.itemID == itemID && (occurrenceDate == nil || $0.occurrenceDate == occurrenceDate)
                }
                guard let index else { throw BridgeError.notFound }
                event = storedEvents[index]
            } else {
                createdCount += 1
                let start = changes.start ?? Date(timeIntervalSince1970: 0)
                event = RawEvent(
                    itemID: "wp0003-new-event-\(createdCount)", externalID: "wp0003-new-event-ext-\(createdCount)",
                    calendarID: "", sourceID: "", title: nil, start: start, end: changes.end ?? start,
                    isAllDay: false, location: nil, notes: nil, recurrence: nil, occurrenceDate: nil,
                    isDetached: false, hasAlarms: false, lastModified: nil
                )
            }
            if let value = changes.title { event.title = value }
            if let value = changes.start { event.start = value }
            if let value = changes.end { event.end = value }
            if let value = changes.isAllDay { event.isAllDay = value }
            if let value = changes.location { event.location = value }
            if let value = changes.notes { event.notes = value }
            if let value = changes.calendarID {
                event.calendarID = value
                event.sourceID = calendarList[.event]?.first { $0.id == value }?.sourceID ?? event.sourceID
            }
            if let value = changes.recurrence { event.recurrence = value }
            if let index {
                storedEvents[index] = event
            } else {
                storedEvents.append(event)
            }
            return event
        }
    }

    func removeEvent(itemID: String, occurrenceDate: Date?, futureEvents: Bool) throws {
        try lock.withLock {
            log.append(.removeEvent(itemID: itemID, occurrenceDate: occurrenceDate, futureEvents: futureEvents))
            if let writeFailure { throw writeFailure }
            storedEvents.removeAll { $0.itemID == itemID && (occurrenceDate == nil || $0.occurrenceDate == occurrenceDate) }
        }
    }

    func saveReminder(itemID: String?, changes: RawReminderChanges) throws -> RawReminder {
        try lock.withLock {
            log.append(.saveReminder(itemID: itemID, changes: changes))
            if let writeFailure { throw writeFailure }
            var reminder: RawReminder
            var index: Int?
            if let itemID {
                index = storedReminders.firstIndex { $0.itemID == itemID }
                guard let index else { throw BridgeError.notFound }
                reminder = storedReminders[index]
            } else {
                createdCount += 1
                reminder = RawReminder(
                    itemID: "wp0003-new-reminder-\(createdCount)", externalID: "wp0003-new-reminder-ext-\(createdCount)",
                    calendarID: "", sourceID: "", title: nil, dueComponents: nil, priority: 0,
                    isCompleted: false, completionDate: nil, notes: nil, recurrence: nil,
                    hasAlarms: false, creationDate: nil, lastModified: nil
                )
            }
            if let value = changes.title { reminder.title = value }
            if let value = changes.dueComponents { reminder.dueComponents = value }
            if let value = changes.priority { reminder.priority = value }
            if let value = changes.notes { reminder.notes = value }
            if let value = changes.calendarID {
                reminder.calendarID = value
                reminder.sourceID = calendarList[.reminder]?.first { $0.id == value }?.sourceID ?? reminder.sourceID
            }
            if let value = changes.recurrence { reminder.recurrence = value }
            if let value = changes.isCompleted { reminder.isCompleted = value }
            if let value = changes.completionDate { reminder.completionDate = value }
            if let index {
                storedReminders[index] = reminder
            } else {
                storedReminders.append(reminder)
            }
            return reminder
        }
    }

    func removeReminder(itemID: String) throws {
        try lock.withLock {
            log.append(.removeReminder(itemID: itemID))
            if let writeFailure { throw writeFailure }
            storedReminders.removeAll { $0.itemID == itemID }
        }
    }

    func changeNotifications() -> AsyncStream<Void> {
        let (stream, continuation) = AsyncStream.makeStream(of: Void.self)
        lock.withLock {
            log.append(.changeNotifications)
            continuations.append(continuation)
        }
        return stream
    }
}

// MARK: Testwelt

/// Synthetische Kalender und Listen; je Art ein beschreibbarer Standard, ein zweiter
/// beschreibbarer und ein schreibgeschützter.
enum WP0003World {
    static let eventCalendars: [AppleCalendar] = [
        AppleCalendar(id: "cal-w", sourceID: "src-1", sourceTitle: "Quelle 1", entity: .event, title: "Kalender A", colorHex: "#336699", allowsModifications: true),
        AppleCalendar(id: "cal-w2", sourceID: "src-2", sourceTitle: "Quelle 2", entity: .event, title: "Kalender B", colorHex: nil, allowsModifications: true),
        AppleCalendar(id: "cal-ro", sourceID: "src-2", sourceTitle: "Quelle 2", entity: .event, title: "Kalender C", colorHex: "#AA0000", allowsModifications: false),
    ]

    static let reminderLists: [AppleCalendar] = [
        AppleCalendar(id: "list-w", sourceID: "src-1", sourceTitle: "Quelle 1", entity: .reminder, title: "Liste A", colorHex: "#00AA00", allowsModifications: true),
        AppleCalendar(id: "list-w2", sourceID: "src-2", sourceTitle: "Quelle 2", entity: .reminder, title: "Liste B", colorHex: nil, allowsModifications: true),
        AppleCalendar(id: "list-ro", sourceID: "src-2", sourceTitle: "Quelle 2", entity: .reminder, title: "Liste C", colorHex: nil, allowsModifications: false),
    ]

    /// Brücke mit Vollzugriff, Kalendern, Listen und Standards.
    static func bridge() -> WP0003Bridge {
        let bridge = WP0003Bridge()
        bridge.setCalendars(eventCalendars, for: .event)
        bridge.setCalendars(reminderLists, for: .reminder)
        bridge.setDefaultCalendarID("cal-w", for: .event)
        bridge.setDefaultCalendarID("list-w", for: .reminder)
        return bridge
    }

    static func adapter(_ bridge: WP0003Bridge, calendar: Calendar = wp0003Calendar("Europe/Zurich")) -> EventKitAppleData {
        EventKitAppleData(bridge: bridge, calendar: calendar)
    }

    static func rawEvent(
        _ itemID: String,
        externalID: String? = nil,
        calendarID: String = "cal-w",
        sourceID: String = "src-1",
        title: String? = "Termin",
        start: Date = wp0003Date("2026-05-04T08:00:00Z"),
        end: Date = wp0003Date("2026-05-04T09:00:00Z"),
        isAllDay: Bool = false,
        location: String? = nil,
        notes: String? = nil,
        recurrence: RecurrenceRule? = nil,
        occurrenceDate: Date? = nil,
        isDetached: Bool = false,
        hasAlarms: Bool = false,
        lastModified: Date? = nil
    ) -> RawEvent {
        RawEvent(
            itemID: itemID, externalID: externalID, calendarID: calendarID, sourceID: sourceID,
            title: title, start: start, end: end, isAllDay: isAllDay,
            location: location, notes: notes, recurrence: recurrence,
            occurrenceDate: occurrenceDate, isDetached: isDetached, hasAlarms: hasAlarms, lastModified: lastModified
        )
    }

    static func rawReminder(
        _ itemID: String,
        externalID: String? = nil,
        calendarID: String = "list-w",
        sourceID: String = "src-1",
        title: String? = "Aufgabe",
        dueComponents: DateComponents? = nil,
        priority: Int = 0,
        isCompleted: Bool = false,
        completionDate: Date? = nil,
        notes: String? = nil,
        recurrence: RecurrenceRule? = nil,
        hasAlarms: Bool = false,
        creationDate: Date? = nil,
        lastModified: Date? = nil
    ) -> RawReminder {
        RawReminder(
            itemID: itemID, externalID: externalID, calendarID: calendarID, sourceID: sourceID,
            title: title, dueComponents: dueComponents, priority: priority,
            isCompleted: isCompleted, completionDate: completionDate, notes: notes, recurrence: recurrence,
            hasAlarms: hasAlarms, creationDate: creationDate, lastModified: lastModified
        )
    }

    static func eventKey(
        _ localID: String,
        externalID: String? = nil,
        calendarID: String = "cal-w",
        sourceID: String = "src-1",
        occurrenceDate: Date? = nil
    ) -> AppleItemKey {
        AppleItemKey(entity: .event, localID: localID, externalID: externalID, calendarID: calendarID, sourceID: sourceID, occurrenceDate: occurrenceDate)
    }

    static func reminderKey(
        _ localID: String,
        externalID: String? = nil,
        calendarID: String = "list-w",
        sourceID: String = "src-1"
    ) -> AppleItemKey {
        AppleItemKey(entity: .reminder, localID: localID, externalID: externalID, calendarID: calendarID, sourceID: sourceID, occurrenceDate: nil)
    }
}

// MARK: Feldweise Sicht auf Änderungen

/// Vergleichbare Sicht auf `RawEventChanges`; `nil` = Feld nicht anfassen.
struct WP0003EventChangesView: Equatable, Sendable, CustomStringConvertible {
    var title: String?
    var start: Date?
    var end: Date?
    var isAllDay: Bool?
    var location: String??
    var notes: String??
    var calendarID: String?
    var recurrence: RecurrenceRule??

    init(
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

    init(_ changes: RawEventChanges) {
        self.title = changes.title
        self.start = changes.start
        self.end = changes.end
        self.isAllDay = changes.isAllDay
        self.location = changes.location
        self.notes = changes.notes
        self.calendarID = changes.calendarID
        self.recurrence = changes.recurrence
    }

    var description: String {
        "title=\(String(describing: title)) start=\(String(describing: start)) end=\(String(describing: end)) "
            + "isAllDay=\(String(describing: isAllDay)) location=\(String(describing: location)) "
            + "notes=\(String(describing: notes)) calendarID=\(String(describing: calendarID)) "
            + "recurrence=\(String(describing: recurrence))"
    }
}

/// Zustand eines doppelt optionalen Felds.
enum WP0003Touch: Equatable, Sendable {
    case untouched
    case cleared
    case set
}

func wp0003Touch<T>(_ value: T??) -> WP0003Touch {
    switch value {
    case .none: return .untouched
    case .some(.none): return .cleared
    case .some(.some): return .set
    }
}

/// Vergleichbare Sicht auf `RawReminderChanges`; die Fälligkeit nur als Art der Änderung,
/// ihre Komponenten prüfen die Tests einzeln.
struct WP0003ReminderChangesView: Equatable, Sendable, CustomStringConvertible {
    var title: String?
    var due: WP0003Touch
    var priority: Int?
    var notes: String??
    var calendarID: String?
    var recurrence: RecurrenceRule??
    var isCompleted: Bool?
    var completionDate: Date??

    init(
        title: String? = nil,
        due: WP0003Touch = .untouched,
        priority: Int? = nil,
        notes: String?? = nil,
        calendarID: String? = nil,
        recurrence: RecurrenceRule?? = nil,
        isCompleted: Bool? = nil,
        completionDate: Date?? = nil
    ) {
        self.title = title
        self.due = due
        self.priority = priority
        self.notes = notes
        self.calendarID = calendarID
        self.recurrence = recurrence
        self.isCompleted = isCompleted
        self.completionDate = completionDate
    }

    init(_ changes: RawReminderChanges) {
        self.title = changes.title
        self.due = wp0003Touch(changes.dueComponents)
        self.priority = changes.priority
        self.notes = changes.notes
        self.calendarID = changes.calendarID
        self.recurrence = changes.recurrence
        self.isCompleted = changes.isCompleted
        self.completionDate = changes.completionDate
    }

    var description: String {
        "title=\(String(describing: title)) due=\(due) priority=\(String(describing: priority)) "
            + "notes=\(String(describing: notes)) calendarID=\(String(describing: calendarID)) "
            + "recurrence=\(String(describing: recurrence)) isCompleted=\(String(describing: isCompleted)) "
            + "completionDate=\(String(describing: completionDate))"
    }
}

// MARK: Fehlerarten

/// Name des Falls eines `MaatError`, für Prüfungen ohne Vergleich des Begleittexts.
func wp0003Kind(_ error: MaatError?) -> String {
    guard let error else { return "kein Fehler" }
    switch error {
    case .notImplemented: return "notImplemented"
    case .accessDenied: return "accessDenied"
    case .readOnly: return "readOnly"
    case .notFound: return "notFound"
    case .ambiguous: return "ambiguous"
    case .saveFailed: return "saveFailed"
    case .invalidInput: return "invalidInput"
    case .policyDenied: return "policyDenied"
    case .stale: return "stale"
    case .persistence: return "persistence"
    case .unavailable: return "unavailable"
    }
}

/// Fehler, wie ihn eine Systemschnittstelle ausserhalb von `BridgeError` werfen könnte.
struct WP0003ForeignError: Error {}
