import Foundation
import MaatCore

/// Abbildung zwischen den Rohwerten der Brücke und den Werttypen aus C2.
/// Rechnet ausschliesslich mit dem eingesetzten Kalender (nie mit `Calendar.current`).
struct AppleMapping: Sendable {
    let calendar: Calendar

    // MARK: Lesen

    func event(_ raw: RawEvent) -> MaatCore.AppleEvent {
        let isSeriesInstance = raw.recurrence != nil || raw.isDetached
        let key = AppleItemKey(
            entity: .event,
            localID: raw.itemID,
            externalID: raw.externalID,
            calendarID: raw.calendarID,
            sourceID: raw.sourceID,
            occurrenceDate: isSeriesInstance ? raw.occurrenceDate : nil
        )
        return MaatCore.AppleEvent(
            key: key,
            title: raw.title ?? "",
            start: raw.start,
            end: raw.end,
            isAllDay: raw.isAllDay,
            location: raw.location,
            notes: raw.notes,
            recurrence: raw.recurrence,
            isDetached: raw.isDetached,
            hasAlarms: raw.hasAlarms,
            lastModified: raw.lastModified
        )
    }

    func reminder(_ raw: RawReminder) -> AppleReminder {
        let key = AppleItemKey(
            entity: .reminder,
            localID: raw.itemID,
            externalID: raw.externalID,
            calendarID: raw.calendarID,
            sourceID: raw.sourceID,
            occurrenceDate: nil
        )
        return AppleReminder(
            key: key,
            title: raw.title ?? "",
            due: raw.dueComponents.flatMap(dueDate(from:)),
            priority: Self.clampPriority(raw.priority),
            isCompleted: raw.isCompleted,
            completionDate: raw.completionDate,
            notes: raw.notes,
            recurrence: raw.recurrence,
            hasAlarms: raw.hasAlarms,
            creationDate: raw.creationDate,
            lastModified: raw.lastModified
        )
    }

    /// Komponenten mit Uhrzeit → Zeitpunkt (in der Zeitzone der Komponenten, sonst des Kalenders);
    /// nur Datum → lokaler Tagesbeginn im Kalender, unabhängig von einer Zeitzone der Komponenten.
    func dueDate(from components: DateComponents) -> DueDate? {
        guard let year = components.year, let month = components.month, let day = components.day else {
            return nil
        }
        if let hour = components.hour {
            var zoned = calendar
            if let zone = components.timeZone {
                zoned.timeZone = zone
            }
            let clean = DateComponents(
                year: year,
                month: month,
                day: day,
                hour: hour,
                minute: components.minute ?? 0,
                second: components.second ?? 0
            )
            guard let date = zoned.date(from: clean) else {
                return nil
            }
            return DueDate(date: date, hasTime: true)
        }
        let dayOnly = DateComponents(year: year, month: month, day: day)
        guard let date = calendar.date(from: dayOnly) else {
            return nil
        }
        return DueDate(date: calendar.startOfDay(for: date), hasTime: false)
    }

    // MARK: Schreiben

    /// Ohne Uhrzeit nur Jahr, Monat, Tag; mit Uhrzeit zusätzlich Stunde, Minute und die
    /// Zeitzone des Kalenders.
    func components(for due: DueDate) -> DateComponents {
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: due.date)
        if due.hasTime {
            return DateComponents(
                timeZone: calendar.timeZone,
                year: parts.year,
                month: parts.month,
                day: parts.day,
                hour: parts.hour,
                minute: parts.minute
            )
        }
        return DateComponents(year: parts.year, month: parts.month, day: parts.day)
    }

    func eventChanges(_ patch: EventPatch) -> RawEventChanges {
        RawEventChanges(
            title: patch.title.changedValue,
            start: patch.start.changedValue,
            end: patch.end.changedValue,
            isAllDay: patch.isAllDay.changedValue,
            location: patch.location.changedValue,
            notes: patch.notes.changedValue,
            calendarID: patch.calendarID.changedValue,
            recurrence: patch.recurrence.changedValue
        )
    }

    func eventChanges(_ draft: EventDraft, calendarID: String) -> RawEventChanges {
        RawEventChanges(
            title: draft.title,
            start: draft.start,
            end: draft.end,
            isAllDay: draft.isAllDay,
            location: draft.location.map { Optional($0) },
            notes: draft.notes.map { Optional($0) },
            calendarID: calendarID,
            recurrence: draft.recurrence.map { Optional($0) }
        )
    }

    func reminderChanges(_ patch: ReminderPatch) -> RawReminderChanges {
        let due: DateComponents??
        switch patch.due {
        case .keep:
            due = nil
        case .set(let value):
            due = .some(value.map(components(for:)))
        }
        return RawReminderChanges(
            title: patch.title.changedValue,
            dueComponents: due,
            priority: patch.priority.changedValue.map(Self.clampPriority),
            notes: patch.notes.changedValue,
            calendarID: patch.calendarID.changedValue,
            recurrence: patch.recurrence.changedValue,
            isCompleted: patch.isCompleted.changedValue,
            completionDate: patch.completionDate.changedValue
        )
    }

    func reminderChanges(_ draft: ReminderDraft, calendarID: String) -> RawReminderChanges {
        RawReminderChanges(
            title: draft.title,
            dueComponents: draft.due.map { Optional(components(for: $0)) },
            priority: Self.clampPriority(draft.priority),
            notes: draft.notes.map { Optional($0) },
            calendarID: calendarID,
            recurrence: draft.recurrence.map { Optional($0) }
        )
    }

    static func clampPriority(_ value: Int) -> Int {
        min(max(value, 0), 9)
    }
}

extension FieldChange {
    /// `.keep` → `nil` (nicht anfassen); `.set(wert)` → Wert. Bei optionalem `Value` ergibt
    /// `.set(nil)` den Wert `.some(nil)`, also ausdrückliches Leeren.
    var changedValue: Value? {
        switch self {
        case .keep:
            return nil
        case .set(let value):
            return value
        }
    }
}
