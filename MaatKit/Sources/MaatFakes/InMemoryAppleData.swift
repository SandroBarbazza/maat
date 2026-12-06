import Foundation
import MaatCore

/// Beide Formen, wie eine native Erinnerungsserie weiterrücken kann (A3).
public enum ReminderRollMode: Sendable {
    case advancesInPlace
    case spawnsNext
}

/// In-Memory-Umsetzung von `AppleDataPort` mit Steuerung für Tests.
/// Stub (WP_0001): Lesen liefert leere Ergebnisse, Schreiben wirft `MaatError.notImplemented`,
/// Steuerungsmethoden tun nichts. Umsetzung WP_0002.
public actor InMemoryAppleData: AppleDataPort {
    private let clock: any MaatClock

    public init(clock: any MaatClock) {
        self.clock = clock
    }

    // MARK: Steuerung

    public func addCalendar(_ calendar: AppleCalendar) {}

    public func setDefaultCalendar(_ id: String?, for entity: AppleEntity) {}

    /// Vorgabe `.fullAccess`.
    public func setAccess(_ state: AccessState, for entity: AppleEntity) {}

    public func setAccessAfterRequest(_ state: AccessState, for entity: AppleEntity) {}

    /// Unzugängliche Quelle.
    public func setCalendarAvailable(_ calendarID: String, _ available: Bool) {}

    /// Der nächste schreibende Portaufruf wirft `saveFailed`.
    public func setNextSaveError(_ message: String?) {}

    /// Vorgabe `.spawnsNext`.
    public func setReminderRollMode(_ mode: ReminderRollMode) {}

    /// Vorgabe `true` (F5).
    public func setMoveRegeneratesLocalID(_ enabled: Bool) {}

    // MARK: Änderungen «von aussen» wie in den Apple-Apps; jede löst changes() aus

    @discardableResult
    public func externalCreateEvent(_ draft: EventDraft) -> MaatCore.AppleEvent {
        MaatCore.AppleEvent(
            key: AppleItemKey(
                entity: .event,
                localID: UUID().uuidString,
                calendarID: draft.calendarID ?? "",
                sourceID: ""
            ),
            title: draft.title,
            start: draft.start,
            end: draft.end,
            isAllDay: draft.isAllDay,
            location: draft.location,
            notes: draft.notes,
            recurrence: draft.recurrence,
            isDetached: false,
            hasAlarms: false
        )
    }

    @discardableResult
    public func externalCreateReminder(_ draft: ReminderDraft) -> AppleReminder {
        AppleReminder(
            key: AppleItemKey(
                entity: .reminder,
                localID: UUID().uuidString,
                calendarID: draft.calendarID ?? "",
                sourceID: ""
            ),
            title: draft.title,
            due: draft.due,
            priority: draft.priority,
            isCompleted: false,
            notes: draft.notes,
            recurrence: draft.recurrence,
            hasAlarms: false
        )
    }

    public func externalUpdateEvent(_ key: AppleItemKey, _ patch: EventPatch, span: SeriesSpan) {}

    public func externalUpdateReminder(_ key: AppleItemKey, _ patch: ReminderPatch) {}

    public func externalDelete(_ key: AppleItemKey) {}

    /// Wie nach vollständiger Synchronisierung (F3).
    public func regenerateLocalIDs(calendarID: String) {}

    /// Gleiche externe Kennung (F4).
    @discardableResult
    public func duplicate(_ key: AppleItemKey, intoCalendar calendarID: String) -> AppleItemKey {
        var copy = key
        copy.localID = UUID().uuidString
        copy.calendarID = calendarID
        return copy
    }

    /// Schreibende Portaufrufe, ohne «von aussen».
    public func writeCount() -> Int {
        0
    }

    /// Rohbestand ohne Serienauflösung.
    public func storedEvents() -> [MaatCore.AppleEvent] {
        []
    }

    public func storedReminders() -> [AppleReminder] {
        []
    }

    // MARK: AppleDataPort

    public func accessState(for entity: AppleEntity) async -> AccessState {
        .fullAccess
    }

    public func requestAccess(for entity: AppleEntity) async throws -> AccessState {
        .fullAccess
    }

    public func calendars(for entity: AppleEntity) async throws -> [AppleCalendar] {
        []
    }

    public func defaultCalendarID(for entity: AppleEntity) async throws -> String? {
        nil
    }

    public func events(in interval: DateInterval, calendarIDs: Set<String>?) async throws -> [MaatCore.AppleEvent] {
        []
    }

    public func reminders(_ query: ReminderQuery) async throws -> [AppleReminder] {
        []
    }

    public func event(for key: AppleItemKey) async throws -> MaatCore.AppleEvent? {
        nil
    }

    public func reminder(for key: AppleItemKey) async throws -> AppleReminder? {
        nil
    }

    public func keys(withExternalID externalID: String, entity: AppleEntity) async throws -> [AppleItemKey] {
        []
    }

    public func createEvent(_ draft: EventDraft) async throws -> MaatCore.AppleEvent {
        throw MaatError.notImplemented("InMemoryAppleData.createEvent")
    }

    public func updateEvent(_ key: AppleItemKey, patch: EventPatch, span: SeriesSpan) async throws -> MaatCore.AppleEvent {
        throw MaatError.notImplemented("InMemoryAppleData.updateEvent")
    }

    public func deleteEvent(_ key: AppleItemKey, span: SeriesSpan) async throws {
        throw MaatError.notImplemented("InMemoryAppleData.deleteEvent")
    }

    public func createReminder(_ draft: ReminderDraft) async throws -> AppleReminder {
        throw MaatError.notImplemented("InMemoryAppleData.createReminder")
    }

    public func updateReminder(_ key: AppleItemKey, patch: ReminderPatch) async throws -> AppleReminder {
        throw MaatError.notImplemented("InMemoryAppleData.updateReminder")
    }

    public func deleteReminder(_ key: AppleItemKey) async throws {
        throw MaatError.notImplemented("InMemoryAppleData.deleteReminder")
    }

    public func changes() async -> AsyncStream<Void> {
        AsyncStream { continuation in
            continuation.finish()
        }
    }
}
