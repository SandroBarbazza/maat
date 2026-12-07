import Foundation

/// Ein gelesener Apple-Eintrag, Termin oder Erinnerung (intern für den Planungskern).
enum AppleEntry: Sendable, Equatable {
    case event(AppleEvent)
    case reminder(AppleReminder)

    var key: AppleItemKey {
        switch self {
        case .event(let event): event.key
        case .reminder(let reminder): reminder.key
        }
    }

    var entity: AppleEntity {
        switch self {
        case .event: .event
        case .reminder: .reminder
        }
    }

    var identity: EntryIdentity {
        EntryIdentity(key)
    }

    var title: String {
        switch self {
        case .event(let event): event.title
        case .reminder(let reminder): reminder.title
        }
    }

    var calendarID: String {
        key.calendarID
    }

    /// Termin: Beginn; Erinnerung: Fälligkeit.
    var date: Date? {
        switch self {
        case .event(let event): event.start
        case .reminder(let reminder): reminder.due?.date
        }
    }

    /// Termine gelten nie als erledigt.
    var isCompleted: Bool {
        switch self {
        case .event: false
        case .reminder(let reminder): reminder.isCompleted
        }
    }

    var completionDate: Date? {
        switch self {
        case .event: nil
        case .reminder(let reminder): reminder.completionDate
        }
    }

    var recurrence: RecurrenceRule? {
        switch self {
        case .event(let event): event.recurrence
        case .reminder(let reminder): reminder.recurrence
        }
    }

    var fingerprint: ItemFingerprint {
        ItemFingerprint(
            title: title,
            calendarID: calendarID,
            date: date,
            isCompleted: isCompleted,
            completionDate: completionDate
        )
    }
}

/// Identität eines Apple-Eintrags im gelesenen Bestand: Art, lokale Kennung und bei
/// Serienterminen das Vorkommensdatum.
struct EntryIdentity: Hashable, Sendable {
    var entity: AppleEntity
    var localID: String
    var occurrenceDate: Date?

    init(_ key: AppleItemKey) {
        self.entity = key.entity
        self.localID = key.localID
        self.occurrenceDate = key.entity == .event ? key.occurrenceDate : nil
    }
}

/// Liest einen Eintrag direkt über den Port.
func lookupEntry(_ key: AppleItemKey, apple: any AppleDataPort) async throws -> AppleEntry? {
    switch key.entity {
    case .event:
        return try await apple.event(for: key).map(AppleEntry.event)
    case .reminder:
        return try await apple.reminder(for: key).map(AppleEntry.reminder)
    }
}
