import EventKit
import Foundation
import MaatCore

/// EventKit-Adapter für Apple Kalender und Erinnerungen.
/// WP_0001: `accessState` und `requestAccess` sind echt; alles Übrige liest leer bzw. wirft
/// `MaatError.notImplemented`. Umsetzung WP_0003.
///
/// Hinweis: `AppleEvent` kollidiert ausserhalb von MaatCore mit dem gleichnamigen Typ aus
/// CoreServices (über Foundation); deshalb steht hier `MaatCore.AppleEvent`.
public final class EventKitAppleData: AppleDataPort, @unchecked Sendable {
    private let store: EKEventStore

    public init() {
        self.store = EKEventStore()
    }

    // MARK: Zugriff (echt)

    public func accessState(for entity: AppleEntity) async -> AccessState {
        Self.map(EKEventStore.authorizationStatus(for: Self.entityType(entity)))
    }

    public func requestAccess(for entity: AppleEntity) async throws -> AccessState {
        do {
            switch entity {
            case .event:
                _ = try await store.requestFullAccessToEvents()
            case .reminder:
                _ = try await store.requestFullAccessToReminders()
            }
        } catch {
            throw MaatError.unavailable("Zugriffsanfrage fehlgeschlagen: \(error.localizedDescription)")
        }
        return await accessState(for: entity)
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

    // MARK: Stub (WP_0003)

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
        throw MaatError.notImplemented("EventKitAppleData.createEvent")
    }

    public func updateEvent(_ key: AppleItemKey, patch: EventPatch, span: SeriesSpan) async throws -> MaatCore.AppleEvent {
        throw MaatError.notImplemented("EventKitAppleData.updateEvent")
    }

    public func deleteEvent(_ key: AppleItemKey, span: SeriesSpan) async throws {
        throw MaatError.notImplemented("EventKitAppleData.deleteEvent")
    }

    public func createReminder(_ draft: ReminderDraft) async throws -> AppleReminder {
        throw MaatError.notImplemented("EventKitAppleData.createReminder")
    }

    public func updateReminder(_ key: AppleItemKey, patch: ReminderPatch) async throws -> AppleReminder {
        throw MaatError.notImplemented("EventKitAppleData.updateReminder")
    }

    public func deleteReminder(_ key: AppleItemKey) async throws {
        throw MaatError.notImplemented("EventKitAppleData.deleteReminder")
    }

    public func changes() async -> AsyncStream<Void> {
        AsyncStream { continuation in
            continuation.finish()
        }
    }
}
