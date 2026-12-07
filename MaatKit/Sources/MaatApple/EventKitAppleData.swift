import Foundation
import MaatCore

/// EventKit-Adapter für Apple Kalender und Erinnerungen (C2, C17).
///
/// Die gesamte Logik liegt hier über der dünnen `EventStoreBridge`; nur `EKEventStoreBridge`
/// spricht EventKit an. Fehler an der öffentlichen Oberfläche sind ausschliesslich `MaatError`.
///
/// Hinweis: `AppleEvent` kollidiert ausserhalb von MaatCore mit dem gleichnamigen Typ aus
/// CoreServices (über Foundation); deshalb steht hier `MaatCore.AppleEvent`.
///
/// `@unchecked Sendable`: `bridge`, `calendar` und `mapping` sind unveränderlich und `Sendable`;
/// der einzige veränderliche Zustand (Abonnenten und Weiterleitung der Änderungsmeldungen) liegt
/// hinter `lock`.
public final class EventKitAppleData: AppleDataPort, @unchecked Sendable {
    /// Höchstlänge einer Terminabfrage in Kalenderjahren (F12).
    private static let maximumQueryYears = 4

    private let bridge: any EventStoreBridge
    private let calendar: Calendar
    private let mapping: AppleMapping

    private let lock = NSLock()
    private var subscribers: [UUID: AsyncStream<Void>.Continuation] = [:]
    private var forwarding: Task<Void, Never>?

    /// Echter Betrieb: EventKit über `EKEventStoreBridge` und der aktuelle Kalender.
    public init() {
        let calendar = Calendar.current
        self.bridge = EKEventStoreBridge()
        self.calendar = calendar
        self.mapping = AppleMapping(calendar: calendar)
    }

    public init(bridge: any EventStoreBridge, calendar: Calendar) {
        self.bridge = bridge
        self.calendar = calendar
        self.mapping = AppleMapping(calendar: calendar)
    }

    deinit {
        let (task, open) = lock.withLock {
            let state = (forwarding, Array(subscribers.values))
            subscribers.removeAll()
            forwarding = nil
            return state
        }
        task?.cancel()
        for continuation in open {
            continuation.finish()
        }
    }

    // MARK: Zugriff

    public func accessState(for entity: AppleEntity) async -> AccessState {
        bridge.authorization(entity)
    }

    public func requestAccess(for entity: AppleEntity) async throws -> AccessState {
        do {
            _ = try await bridge.requestFullAccess(entity)
        } catch {
            throw MaatError.unavailable("Zugriffsanfrage für \(Self.label(entity)) fehlgeschlagen: \(Self.describe(error))")
        }
        bridge.reset()
        return bridge.authorization(entity)
    }

    // MARK: Lesen

    public func calendars(for entity: AppleEntity) async throws -> [AppleCalendar] {
        try requireFullAccess(entity)
        return bridge.calendars(entity)
    }

    public func defaultCalendarID(for entity: AppleEntity) async throws -> String? {
        try requireFullAccess(entity)
        return bridge.defaultCalendarID(entity)
    }

    public func events(in interval: DateInterval, calendarIDs: Set<String>?) async throws -> [MaatCore.AppleEvent] {
        try requireFullAccess(.event)
        let ids = calendarIDs.map { $0.sorted() }
        var result: [MaatCore.AppleEvent] = []
        var seen = Set<AppleItemKey>()
        for segment in segments(of: interval) {
            for raw in bridge.events(from: segment.start, to: segment.end, calendarIDs: ids) {
                let event = mapping.event(raw)
                if seen.insert(event.key).inserted {
                    result.append(event)
                }
            }
        }
        return result
    }

    public func reminders(_ query: ReminderQuery) async throws -> [AppleReminder] {
        try requireFullAccess(.reminder)
        let raws = await bridge.reminders(
            calendarIDs: query.calendarIDs.map { $0.sorted() },
            includeIncomplete: query.includeIncomplete,
            completedFrom: query.completedSince
        )
        return raws.map(mapping.reminder)
    }

    public func event(for key: AppleItemKey) async throws -> MaatCore.AppleEvent? {
        try requireFullAccess(.event)
        return bridge.event(itemID: key.localID, occurrenceDate: key.occurrenceDate).map(mapping.event)
    }

    public func reminder(for key: AppleItemKey) async throws -> AppleReminder? {
        try requireFullAccess(.reminder)
        return bridge.reminder(itemID: key.localID).map(mapping.reminder)
    }

    public func keys(withExternalID externalID: String, entity: AppleEntity) async throws -> [AppleItemKey] {
        try requireFullAccess(entity)
        var result: [AppleItemKey] = []
        var seen = Set<AppleItemKey>()
        for itemID in bridge.itemIDs(externalID: externalID, entity: entity) {
            let key: AppleItemKey?
            switch entity {
            case .event:
                key = bridge.event(itemID: itemID, occurrenceDate: nil).map { mapping.event($0).key }
            case .reminder:
                key = bridge.reminder(itemID: itemID).map { mapping.reminder($0).key }
            }
            if let key, seen.insert(key).inserted {
                result.append(key)
            }
        }
        return result
    }

    // MARK: Schreiben — Termine

    public func createEvent(_ draft: EventDraft) async throws -> MaatCore.AppleEvent {
        try requireFullAccess(.event)
        let target = try resolveTargetCalendar(draft.calendarID, entity: .event)
        try requireWritable(target, entity: .event)
        let changes = mapping.eventChanges(draft, calendarID: target)
        let raw = try performWrite(readOnlyCalendarID: target, notFound: "Termin oder Kalender nicht gefunden") {
            try bridge.saveEvent(itemID: nil, occurrenceDate: nil, changes: changes, futureEvents: false)
        }
        return mapping.event(raw)
    }

    public func updateEvent(_ key: AppleItemKey, patch: EventPatch, span: SeriesSpan) async throws -> MaatCore.AppleEvent {
        try requireFullAccess(.event)
        try requireWritable(key.calendarID, entity: .event)
        let target = patch.calendarID.changedValue
        if let target {
            try requireWritable(target, entity: .event)
        }
        let changes = mapping.eventChanges(patch)
        let raw = try performWrite(readOnlyCalendarID: target ?? key.calendarID, notFound: "Termin nicht gefunden") {
            try bridge.saveEvent(
                itemID: key.localID,
                occurrenceDate: key.occurrenceDate,
                changes: changes,
                futureEvents: Self.futureEvents(span)
            )
        }
        return mapping.event(raw)
    }

    public func deleteEvent(_ key: AppleItemKey, span: SeriesSpan) async throws {
        try requireFullAccess(.event)
        try requireWritable(key.calendarID, entity: .event)
        try performWrite(readOnlyCalendarID: key.calendarID, notFound: "Termin nicht gefunden") {
            try bridge.removeEvent(
                itemID: key.localID,
                occurrenceDate: key.occurrenceDate,
                futureEvents: Self.futureEvents(span)
            )
        }
    }

    // MARK: Schreiben — Erinnerungen

    public func createReminder(_ draft: ReminderDraft) async throws -> AppleReminder {
        try requireFullAccess(.reminder)
        let target = try resolveTargetCalendar(draft.calendarID, entity: .reminder)
        try requireWritable(target, entity: .reminder)
        let changes = mapping.reminderChanges(draft, calendarID: target)
        let raw = try performWrite(readOnlyCalendarID: target, notFound: "Erinnerung oder Liste nicht gefunden") {
            try bridge.saveReminder(itemID: nil, changes: changes)
        }
        return mapping.reminder(raw)
    }

    public func updateReminder(_ key: AppleItemKey, patch: ReminderPatch) async throws -> AppleReminder {
        try requireFullAccess(.reminder)
        try requireWritable(key.calendarID, entity: .reminder)
        let target = patch.calendarID.changedValue
        if let target {
            try requireWritable(target, entity: .reminder)
        }
        let changes = mapping.reminderChanges(patch)
        let raw = try performWrite(readOnlyCalendarID: target ?? key.calendarID, notFound: "Erinnerung nicht gefunden") {
            try bridge.saveReminder(itemID: key.localID, changes: changes)
        }
        return mapping.reminder(raw)
    }

    public func deleteReminder(_ key: AppleItemKey) async throws {
        try requireFullAccess(.reminder)
        try requireWritable(key.calendarID, entity: .reminder)
        try performWrite(readOnlyCalendarID: key.calendarID, notFound: "Erinnerung nicht gefunden") {
            try bridge.removeReminder(itemID: key.localID)
        }
    }

    // MARK: Änderungsmeldungen

    public func changes() async -> AsyncStream<Void> {
        let (stream, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .unbounded)
        let id = UUID()
        // Abonnent und (beim ersten Aufruf) Quelle werden synchron registriert, bevor der
        // Aufruf zurückkehrt; die Weiterleitung liest die gepufferten Meldungen der Brücke.
        lock.withLock {
            subscribers[id] = continuation
            if forwarding == nil {
                let source = bridge.changeNotifications()
                forwarding = Task { [weak self] in
                    for await _ in source {
                        guard let self else { return }
                        self.broadcast()
                    }
                }
            }
        }
        continuation.onTermination = { [weak self] _ in
            self?.removeSubscriber(id)
        }
        return stream
    }

    private func broadcast() {
        let current = lock.withLock { Array(subscribers.values) }
        for continuation in current {
            continuation.yield(())
        }
    }

    private func removeSubscriber(_ id: UUID) {
        lock.withLock {
            subscribers[id] = nil
        }
    }

    // MARK: Hilfen

    private func requireFullAccess(_ entity: AppleEntity) throws {
        guard bridge.authorization(entity) == .fullAccess else {
            throw MaatError.accessDenied(entity)
        }
    }

    /// `nil` → Standard der Art; ohne Standard `invalidInput`.
    private func resolveTargetCalendar(_ calendarID: String?, entity: AppleEntity) throws -> String {
        if let calendarID {
            return calendarID
        }
        guard let fallback = bridge.defaultCalendarID(entity) else {
            throw MaatError.invalidInput("Kein Standardkalender für \(Self.label(entity)) vorhanden")
        }
        return fallback
    }

    /// Schreibschutz vor jedem Schreiben prüfen, ohne Speicheraufruf an die Brücke. Ein Kalender,
    /// den die Brücke nicht kennt, wird hier nicht abgelehnt; die Brücke meldet ihn als `notFound`.
    private func requireWritable(_ calendarID: String, entity: AppleEntity) throws {
        if let calendar = bridge.calendars(entity).first(where: { $0.id == calendarID }),
           !calendar.allowsModifications {
            throw MaatError.readOnly(calendarID: calendarID)
        }
    }

    @discardableResult
    private func performWrite<Value>(
        readOnlyCalendarID: String,
        notFound: String,
        _ body: () throws -> Value
    ) throws -> Value {
        do {
            return try body()
        } catch let error as BridgeError {
            switch error {
            case .notFound:
                throw MaatError.notFound(notFound)
            case .readOnly:
                throw MaatError.readOnly(calendarID: readOnlyCalendarID)
            case .failed(let text):
                throw MaatError.saveFailed(text)
            }
        } catch {
            throw MaatError.saveFailed(error.localizedDescription)
        }
    }

    /// Teilt den Zeitraum in lückenlose Abschnitte von höchstens vier Kalenderjahren (F12).
    /// Ein Zeitraum bis vier Jahre bleibt genau ein Abschnitt mit den angefragten Grenzen.
    private func segments(of interval: DateInterval) -> [DateInterval] {
        var result: [DateInterval] = []
        var start = interval.start
        let end = interval.end
        repeat {
            var limit = calendar.date(byAdding: .year, value: Self.maximumQueryYears, to: start)
                ?? start.addingTimeInterval(Double(Self.maximumQueryYears) * 365 * 86_400)
            if limit <= start {
                limit = start.addingTimeInterval(Double(Self.maximumQueryYears) * 365 * 86_400)
            }
            let segmentEnd = min(limit, end)
            result.append(DateInterval(start: start, end: segmentEnd))
            start = segmentEnd
        } while start < end
        return result
    }

    private static func futureEvents(_ span: SeriesSpan) -> Bool {
        switch span {
        case .thisOccurrence:
            return false
        case .thisAndFuture:
            return true
        }
    }

    private static func label(_ entity: AppleEntity) -> String {
        switch entity {
        case .event:
            return "Termine"
        case .reminder:
            return "Erinnerungen"
        }
    }

    private static func describe(_ error: any Error) -> String {
        switch error {
        case BridgeError.failed(let text):
            return text
        case BridgeError.notFound:
            return "nicht gefunden"
        case BridgeError.readOnly:
            return "schreibgeschützt"
        default:
            return error.localizedDescription
        }
    }
}
