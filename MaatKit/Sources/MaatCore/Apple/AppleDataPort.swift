import Foundation

/// Zugang zu Apple Kalender und Erinnerungen.
///
/// Fehler: ohne Vollzugriff `accessDenied`; Ziel in schreibgeschütztem Kalender `readOnly`;
/// Schlüssel nicht auffindbar `notFound`; abgelehntes Speichern `saveFailed` (der Bestand
/// bleibt unverändert). Schreibende Aufrufe setzen nur Felder mit `.set`.
public protocol AppleDataPort: Sendable {
    func accessState(for entity: AppleEntity) async -> AccessState
    func requestAccess(for entity: AppleEntity) async throws -> AccessState
    func calendars(for entity: AppleEntity) async throws -> [AppleCalendar]
    func defaultCalendarID(for entity: AppleEntity) async throws -> String?
    func events(in interval: DateInterval, calendarIDs: Set<String>?) async throws -> [AppleEvent]
    func reminders(_ query: ReminderQuery) async throws -> [AppleReminder]
    /// `nil` = nicht auffindbar.
    func event(for key: AppleItemKey) async throws -> AppleEvent?
    func reminder(for key: AppleItemKey) async throws -> AppleReminder?
    func keys(withExternalID externalID: String, entity: AppleEntity) async throws -> [AppleItemKey]
    func createEvent(_ draft: EventDraft) async throws -> AppleEvent
    func updateEvent(_ key: AppleItemKey, patch: EventPatch, span: SeriesSpan) async throws -> AppleEvent
    func deleteEvent(_ key: AppleItemKey, span: SeriesSpan) async throws
    func createReminder(_ draft: ReminderDraft) async throws -> AppleReminder
    func updateReminder(_ key: AppleItemKey, patch: ReminderPatch) async throws -> AppleReminder
    func deleteReminder(_ key: AppleItemKey) async throws
    /// Meldet jede Änderung im Apple-Bestand; der Empfänger liest neu.
    func changes() async -> AsyncStream<Void>
}
