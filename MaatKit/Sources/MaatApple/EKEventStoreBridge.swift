import CoreGraphics
import EventKit
import Foundation
import MaatCore

/// Brücke zu EventKit. Einzige Datei mit `import EventKit`; nicht automatisiert getestet.
///
/// Regeln: ein `EKEventStore`, jeder Zugriff hinter `lock` serialisiert; geschrieben werden nur
/// Felder, deren Änderung nicht `nil` ist; Fehler sind `BridgeError` ohne Inhalte des Eintrags;
/// keine Protokollierung.
///
/// `@unchecked Sendable`: `store` wird ausschliesslich unter `lock` benutzt.
public final class EKEventStoreBridge: EventStoreBridge, @unchecked Sendable {
    private let store: EKEventStore
    /// Rekursiv, damit ein synchron gerufener Abschluss von EventKit nicht blockiert.
    private let lock = NSRecursiveLock()

    public init() {
        self.store = EKEventStore()
    }

    // MARK: Zugriff

    public func authorization(_ entity: AppleEntity) -> AccessState {
        Self.map(EKEventStore.authorizationStatus(for: Self.entityType(entity)))
    }

    public func requestFullAccess(_ entity: AppleEntity) async throws -> Bool {
        do {
            switch entity {
            case .event:
                return try await store.requestFullAccessToEvents()
            case .reminder:
                return try await store.requestFullAccessToReminders()
            }
        } catch {
            throw BridgeError.failed(error.localizedDescription)
        }
    }

    public func reset() {
        lock.withLock {
            store.reset()
        }
    }

    // MARK: Lesen

    public func calendars(_ entity: AppleEntity) -> [AppleCalendar] {
        lock.withLock {
            store.calendars(for: Self.entityType(entity)).map { calendar in
                let source: EKSource? = calendar.source
                return AppleCalendar(
                    id: calendar.calendarIdentifier,
                    sourceID: source?.sourceIdentifier ?? "",
                    sourceTitle: source?.title ?? "",
                    entity: entity,
                    title: calendar.title,
                    colorHex: Self.hex(calendar.cgColor),
                    allowsModifications: calendar.allowsContentModifications
                )
            }
        }
    }

    public func defaultCalendarID(_ entity: AppleEntity) -> String? {
        lock.withLock {
            switch entity {
            case .event:
                let calendar: EKCalendar? = store.defaultCalendarForNewEvents
                return calendar?.calendarIdentifier
            case .reminder:
                let calendar: EKCalendar? = store.defaultCalendarForNewReminders()
                return calendar?.calendarIdentifier
            }
        }
    }

    public func events(from: Date, to: Date, calendarIDs: [String]?) -> [RawEvent] {
        lock.withLock {
            var calendars: [EKCalendar]?
            if let calendarIDs {
                let resolved = resolveCalendars(calendarIDs, type: .event)
                // Eine leere Liste hiesse für EventKit womöglich «alle»; deshalb nichts liefern.
                guard !resolved.isEmpty else { return [] }
                calendars = resolved
            }
            let predicate = store.predicateForEvents(withStart: from, end: to, calendars: calendars)
            return store.events(matching: predicate).compactMap(Self.rawEvent)
        }
    }

    public func reminders(calendarIDs: [String]?, includeIncomplete: Bool, completedFrom: Date?) async -> [RawReminder] {
        var result: [RawReminder] = []
        var seen = Set<String>()
        if includeIncomplete {
            let open = await fetchReminders(calendarIDs: calendarIDs) { store, calendars in
                store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: calendars)
            }
            for reminder in open where seen.insert(reminder.itemID).inserted {
                result.append(reminder)
            }
        }
        if let completedFrom {
            let done = await fetchReminders(calendarIDs: calendarIDs) { store, calendars in
                store.predicateForCompletedReminders(withCompletionDateStarting: completedFrom, ending: nil, calendars: calendars)
            }
            for reminder in done where seen.insert(reminder.itemID).inserted {
                result.append(reminder)
            }
        }
        return result
    }

    public func event(itemID: String, occurrenceDate: Date?) -> RawEvent? {
        lock.withLock {
            findEvent(itemID: itemID, occurrenceDate: occurrenceDate).flatMap(Self.rawEvent)
        }
    }

    public func reminder(itemID: String) -> RawReminder? {
        lock.withLock {
            findReminder(itemID: itemID).flatMap(Self.rawReminder)
        }
    }

    public func itemIDs(externalID: String, entity: AppleEntity) -> [String] {
        lock.withLock {
            var result: [String] = []
            var seen = Set<String>()
            for item in store.calendarItems(withExternalIdentifier: externalID) {
                let matches: Bool
                switch entity {
                case .event:
                    matches = item is EKEvent
                case .reminder:
                    matches = item is EKReminder
                }
                let id = item.calendarItemIdentifier
                if matches, seen.insert(id).inserted {
                    result.append(id)
                }
            }
            return result
        }
    }

    // MARK: Schreiben — Termine

    public func saveEvent(itemID: String?, occurrenceDate: Date?, changes: RawEventChanges, futureEvents: Bool) throws -> RawEvent {
        try lock.withLock {
            let event: EKEvent
            if let itemID {
                guard let existing = findEvent(itemID: itemID, occurrenceDate: occurrenceDate) else {
                    throw BridgeError.notFound
                }
                try requireWritable(existing.calendar)
                event = existing
            } else {
                // Neu: Kalender, Beginn und Ende sind Pflicht.
                guard let start = changes.start, let end = changes.end else {
                    throw BridgeError.failed("Beginn und Ende fehlen")
                }
                event = EKEvent(eventStore: store)
                event.startDate = start
                event.endDate = end
                if changes.calendarID == nil {
                    guard let fallback = store.defaultCalendarForNewEvents else {
                        throw BridgeError.notFound
                    }
                    try requireWritable(fallback)
                    event.calendar = fallback
                }
            }

            // Nur Felder setzen, deren Änderung nicht nil ist.
            if let title = changes.title {
                event.title = title
            }
            if itemID != nil {
                if let start = changes.start {
                    event.startDate = start
                }
                if let end = changes.end {
                    event.endDate = end
                }
            }
            if let isAllDay = changes.isAllDay {
                event.isAllDay = isAllDay
            }
            if let location = changes.location {
                event.location = location
            }
            if let notes = changes.notes {
                event.notes = notes
            }
            if let calendarID = changes.calendarID {
                event.calendar = try writableCalendar(calendarID, type: .event)
            }
            if let recurrence = changes.recurrence {
                if let rule = recurrence {
                    event.recurrenceRules = [try Self.ekRule(rule)]
                } else {
                    event.recurrenceRules = nil
                }
            }

            do {
                try store.save(event, span: futureEvents ? .futureEvents : .thisEvent, commit: true)
            } catch {
                event.rollback()
                throw BridgeError.failed(error.localizedDescription)
            }
            guard let raw = Self.rawEvent(event) else {
                throw BridgeError.failed("Gespeicherter Termin nicht lesbar")
            }
            return raw
        }
    }

    public func removeEvent(itemID: String, occurrenceDate: Date?, futureEvents: Bool) throws {
        try lock.withLock {
            guard let event = findEvent(itemID: itemID, occurrenceDate: occurrenceDate) else {
                throw BridgeError.notFound
            }
            try requireWritable(event.calendar)
            do {
                try store.remove(event, span: futureEvents ? .futureEvents : .thisEvent, commit: true)
            } catch {
                throw BridgeError.failed(error.localizedDescription)
            }
        }
    }

    // MARK: Schreiben — Erinnerungen

    public func saveReminder(itemID: String?, changes: RawReminderChanges) throws -> RawReminder {
        try lock.withLock {
            let reminder: EKReminder
            if let itemID {
                guard let existing = findReminder(itemID: itemID) else {
                    throw BridgeError.notFound
                }
                try requireWritable(existing.calendar)
                reminder = existing
            } else {
                reminder = EKReminder(eventStore: store)
                if changes.calendarID == nil {
                    guard let fallback = store.defaultCalendarForNewReminders() else {
                        throw BridgeError.notFound
                    }
                    try requireWritable(fallback)
                    reminder.calendar = fallback
                }
            }

            // Nur Felder setzen, deren Änderung nicht nil ist.
            if let title = changes.title {
                reminder.title = title
            }
            if let due = changes.dueComponents {
                let components = due.map(Self.gregorian)
                reminder.dueDateComponents = components
                #if os(iOS)
                // F10: iOS verlangt ein Startdatum, wenn eine Fälligkeit gesetzt ist.
                if let components {
                    reminder.startDateComponents = components
                }
                #endif
            }
            if let priority = changes.priority {
                reminder.priority = min(max(priority, 0), 9)
            }
            if let notes = changes.notes {
                reminder.notes = notes
            }
            if let calendarID = changes.calendarID {
                reminder.calendar = try writableCalendar(calendarID, type: .reminder)
            }
            if let recurrence = changes.recurrence {
                if let rule = recurrence {
                    reminder.recurrenceRules = [try Self.ekRule(rule)]
                } else {
                    reminder.recurrenceRules = nil
                }
            }
            // Erst der Status, dann ein ausdrücklich gesetztes Erledigungsdatum (F9).
            if let isCompleted = changes.isCompleted {
                reminder.isCompleted = isCompleted
            }
            if let completionDate = changes.completionDate {
                reminder.completionDate = completionDate
            }

            do {
                try store.save(reminder, commit: true)
            } catch {
                reminder.rollback()
                throw BridgeError.failed(error.localizedDescription)
            }
            guard let raw = Self.rawReminder(reminder) else {
                throw BridgeError.failed("Gespeicherte Erinnerung nicht lesbar")
            }
            return raw
        }
    }

    public func removeReminder(itemID: String) throws {
        try lock.withLock {
            guard let reminder = findReminder(itemID: itemID) else {
                throw BridgeError.notFound
            }
            try requireWritable(reminder.calendar)
            do {
                try store.remove(reminder, commit: true)
            } catch {
                throw BridgeError.failed(error.localizedDescription)
            }
        }
    }

    // MARK: Änderungsmeldungen

    public func changeNotifications() -> AsyncStream<Void> {
        let (stream, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let token = NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged,
            object: store,
            queue: nil
        ) { _ in
            continuation.yield(())
        }
        let box = ObserverToken(token)
        continuation.onTermination = { _ in
            NotificationCenter.default.removeObserver(box.token)
        }
        return stream
    }

    // MARK: Hilfen (nur unter `lock` aufrufen)

    private func findEvent(itemID: String, occurrenceDate: Date?) -> EKEvent? {
        guard let event = store.calendarItem(withIdentifier: itemID) as? EKEvent else {
            return nil
        }
        guard let occurrenceDate else {
            return event
        }
        // Vorkommen einer Serie: gleiche Kennung und gleiches Vorkommensdatum. Das Vorkommensdatum
        // bleibt auch bei einer abgelösten, verschobenen Instanz gleich (F5); deren tatsächliche
        // Zeit kann weit davon liegen. Deshalb wird gestuft gesucht (±1 Tag, ±35 Tage, ±366 Tage
        // um das Vorkommensdatum) und beim ersten Treffer abgebrochen.
        // Bekannte Grenze: Eine Instanz, die um mehr als ein Jahr verschoben wurde, wird nicht
        // gefunden.
        let calendars: [EKCalendar]? = event.calendar.map { [$0] }
        for days in [1.0, 35.0, 366.0] {
            let reach = days * 86_400
            let predicate = store.predicateForEvents(
                withStart: occurrenceDate.addingTimeInterval(-reach),
                end: occurrenceDate.addingTimeInterval(reach),
                calendars: calendars
            )
            let match = store.events(matching: predicate).first { candidate in
                guard candidate.calendarItemIdentifier == itemID else { return false }
                let candidateDate: Date? = candidate.occurrenceDate
                guard let candidateDate else { return false }
                return abs(candidateDate.timeIntervalSince(occurrenceDate)) < 1
            }
            if let match {
                return match
            }
        }
        // Kein Serientermin (mehr): der Eintrag selbst ist das einzige Vorkommen.
        if !event.hasRecurrenceRules && !event.isDetached {
            return event
        }
        return nil
    }

    private func findReminder(itemID: String) -> EKReminder? {
        store.calendarItem(withIdentifier: itemID) as? EKReminder
    }

    private func resolveCalendars(_ ids: [String], type: EKEntityType) -> [EKCalendar] {
        let mask: EKEntityMask = type == .event ? .event : .reminder
        return ids.compactMap { id in
            guard let calendar = store.calendar(withIdentifier: id),
                  calendar.allowedEntityTypes.contains(mask) else {
                return nil
            }
            return calendar
        }
    }

    private func writableCalendar(_ id: String, type: EKEntityType) throws -> EKCalendar {
        guard let calendar = resolveCalendars([id], type: type).first else {
            throw BridgeError.notFound
        }
        try requireWritable(calendar)
        return calendar
    }

    private func requireWritable(_ calendar: EKCalendar?) throws {
        guard let calendar else {
            throw BridgeError.notFound
        }
        guard calendar.allowsContentModifications else {
            throw BridgeError.readOnly
        }
    }

    /// Ruft Erinnerungen asynchron ab und bildet sie unter `lock` ab.
    private func fetchReminders(
        calendarIDs: [String]?,
        predicate makePredicate: @escaping (EKEventStore, [EKCalendar]?) -> NSPredicate
    ) async -> [RawReminder] {
        await withCheckedContinuation { (continuation: CheckedContinuation<[RawReminder], Never>) in
            lock.withLock {
                var calendars: [EKCalendar]?
                if let calendarIDs {
                    let resolved = resolveCalendars(calendarIDs, type: .reminder)
                    guard !resolved.isEmpty else {
                        continuation.resume(returning: [])
                        return
                    }
                    calendars = resolved
                }
                let predicate = makePredicate(store, calendars)
                _ = store.fetchReminders(matching: predicate) { [self] reminders in
                    let mapped = lock.withLock {
                        (reminders ?? []).compactMap(Self.rawReminder)
                    }
                    continuation.resume(returning: mapped)
                }
            }
        }
    }

    // MARK: Abbildung

    private static func rawEvent(_ event: EKEvent) -> RawEvent? {
        let start: Date? = event.startDate
        let end: Date? = event.endDate
        let calendar: EKCalendar? = event.calendar
        guard let start, let end, let calendar else {
            return nil
        }
        let source: EKSource? = calendar.source
        let externalID: String? = event.calendarItemExternalIdentifier
        let title: String? = event.title
        let occurrenceDate: Date? = event.occurrenceDate
        return RawEvent(
            itemID: event.calendarItemIdentifier,
            externalID: externalID,
            calendarID: calendar.calendarIdentifier,
            sourceID: source?.sourceIdentifier ?? "",
            title: title,
            start: start,
            end: end,
            isAllDay: event.isAllDay,
            location: event.location,
            notes: event.notes,
            recurrence: event.recurrenceRules?.first.flatMap(recurrence),
            occurrenceDate: occurrenceDate,
            isDetached: event.isDetached,
            hasAlarms: event.hasAlarms,
            lastModified: event.lastModifiedDate
        )
    }

    private static func rawReminder(_ reminder: EKReminder) -> RawReminder? {
        let calendar: EKCalendar? = reminder.calendar
        guard let calendar else {
            return nil
        }
        let source: EKSource? = calendar.source
        let externalID: String? = reminder.calendarItemExternalIdentifier
        let title: String? = reminder.title
        return RawReminder(
            itemID: reminder.calendarItemIdentifier,
            externalID: externalID,
            calendarID: calendar.calendarIdentifier,
            sourceID: source?.sourceIdentifier ?? "",
            title: title,
            dueComponents: reminder.dueDateComponents,
            priority: reminder.priority,
            isCompleted: reminder.isCompleted,
            completionDate: reminder.completionDate,
            notes: reminder.notes,
            recurrence: reminder.recurrenceRules?.first.flatMap(recurrence),
            hasAlarms: reminder.hasAlarms,
            creationDate: reminder.creationDate,
            lastModified: reminder.lastModifiedDate
        )
    }

    private static func recurrence(_ rule: EKRecurrenceRule) -> RecurrenceRule? {
        let frequency: RecurrenceRule.Frequency
        switch rule.frequency {
        case .daily:
            frequency = .daily
        case .weekly:
            frequency = .weekly
        case .monthly:
            frequency = .monthly
        case .yearly:
            frequency = .yearly
        @unknown default:
            return nil
        }
        let weekdays = rule.daysOfTheWeek?.map { $0.dayOfTheWeek.rawValue }
        let end: EKRecurrenceEnd? = rule.recurrenceEnd
        let count = end?.occurrenceCount ?? 0
        return RecurrenceRule(
            frequency: frequency,
            interval: max(rule.interval, 1),
            weekdays: (weekdays?.isEmpty ?? true) ? nil : weekdays,
            endDate: end?.endDate,
            occurrenceCount: count > 0 ? count : nil
        )
    }

    /// Genau eine Regel aus Frequenz, Intervall, Wochentagen und Ende.
    private static func ekRule(_ rule: RecurrenceRule) throws -> EKRecurrenceRule {
        let frequency: EKRecurrenceFrequency
        switch rule.frequency {
        case .daily:
            frequency = .daily
        case .weekly:
            frequency = .weekly
        case .monthly:
            frequency = .monthly
        case .yearly:
            frequency = .yearly
        }
        var days: [EKRecurrenceDayOfWeek]?
        if let weekdays = rule.weekdays, !weekdays.isEmpty {
            var mapped: [EKRecurrenceDayOfWeek] = []
            for value in weekdays {
                guard let weekday = EKWeekday(rawValue: value) else {
                    throw BridgeError.failed("Ungültiger Wochentag in der Wiederholung")
                }
                mapped.append(EKRecurrenceDayOfWeek(weekday))
            }
            days = mapped
        }
        var end: EKRecurrenceEnd?
        if let endDate = rule.endDate {
            end = EKRecurrenceEnd(end: endDate)
        } else if let count = rule.occurrenceCount, count > 0 {
            end = EKRecurrenceEnd(occurrenceCount: count)
        }
        return EKRecurrenceRule(
            recurrenceWith: frequency,
            interval: max(rule.interval, 1),
            daysOfTheWeek: days,
            daysOfTheMonth: nil,
            monthsOfTheYear: nil,
            weeksOfTheYear: nil,
            daysOfTheYear: nil,
            setPositions: nil,
            end: end
        )
    }

    /// EventKit verlangt für Fälligkeiten den gregorianischen Kalender in den Komponenten;
    /// sonst wirft es eine Ausnahme.
    private static func gregorian(_ components: DateComponents) -> DateComponents {
        var result = components
        var calendar = Calendar(identifier: .gregorian)
        if let zone = components.timeZone {
            calendar.timeZone = zone
        }
        result.calendar = calendar
        return result
    }

    private static func entityType(_ entity: AppleEntity) -> EKEntityType {
        switch entity {
        case .event:
            return .event
        case .reminder:
            return .reminder
        }
    }

    private static func map(_ status: EKAuthorizationStatus) -> AccessState {
        switch status {
        case .notDetermined:
            return .notDetermined
        case .restricted:
            return .restricted
        case .denied:
            return .denied
        case .fullAccess:
            return .fullAccess
        case .writeOnly:
            return .writeOnly
        default:
            // Unbekannte oder veraltete Werte gelten als kein Zugriff.
            return .denied
        }
    }

    private static func hex(_ color: CGColor?) -> String? {
        guard let color,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let converted = color.converted(to: space, intent: .defaultIntent, options: nil),
              let parts = converted.components, parts.count >= 3 else {
            return nil
        }
        func byte(_ value: CGFloat) -> Int {
            Int((min(max(value, 0), 1) * 255).rounded())
        }
        return String(format: "#%02X%02X%02X", byte(parts[0]), byte(parts[1]), byte(parts[2]))
    }
}

/// Hält das Beobachter-Token von `NotificationCenter` für das Abmelden.
private final class ObserverToken: @unchecked Sendable {
    let token: any NSObjectProtocol

    init(_ token: any NSObjectProtocol) {
        self.token = token
    }
}
