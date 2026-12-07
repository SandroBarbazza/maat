import Foundation
import MaatCore

/// Beschreibt Aktionen eines Vorschlags als Klartext: Aktion, Ziel, ursprüngliche und
/// vorgeschlagene Werte, Reichweite. Titel und Notizen stammen von Modellen oder aus den
/// Kalendern; die Ansicht zeigt sie wörtlich.
enum ProposalText {
    static let locale = Locale(identifier: "de_CH")

    static func describe(
        _ action: ProposedAction,
        current: ItemValues?,
        calendarNames: [String: String],
        calendar: Calendar
    ) -> String {
        let format = Formatting(calendar: calendar)
        let before = action.original ?? current
        let oldTitle = before?.title ?? "unbekannter Eintrag"
        var lines: [String] = []

        switch action.payload {
        case .createTask(let draft):
            lines.append("Aufgabe anlegen: " + quoted(draft.title))
            if let listID = draft.listID {
                lines.append("Ziel: Liste " + quoted(calendarNames[listID] ?? listID))
            }
            if let due = draft.due {
                lines.append("Fällig: " + format.due(due))
            }
            if let minutes = draft.estimateMinutes {
                lines.append("Schätzung: \(minutes) Minuten")
            }
            if let notes = draft.notes, !notes.isEmpty {
                lines.append("Notiz: " + quoted(notes))
            }
            if draft.recurrence != nil {
                lines.append("Wiederholt sich")
            }
        case .createEvent(let draft):
            lines.append((draft.isWorkBlock ? "Arbeitsblock anlegen: " : "Termin anlegen: ") + quoted(draft.title))
            if let calendarID = draft.calendarID {
                lines.append("Ziel: Kalender " + quoted(calendarNames[calendarID] ?? calendarID))
            }
            lines.append("Zeit: " + format.interval(draft.start, draft.end, allDay: draft.isAllDay))
            if let location = draft.location, !location.isEmpty {
                lines.append("Ort: " + quoted(location))
            }
            if let notes = draft.notes, !notes.isEmpty {
                lines.append("Notiz: " + quoted(notes))
            }
            if draft.recurrence != nil {
                lines.append("Wiederholt sich")
            }
        case .updateTask(let patch):
            lines.append("Aufgabe ändern: " + quoted(oldTitle))
            lines.append(contentsOf: target(before, calendarNames: calendarNames, kind: "Liste"))
            if case .set(let title) = patch.title {
                lines.append("Titel: " + quoted(oldTitle) + " → " + quoted(title))
            }
            if case .set(let listID) = patch.listID {
                let old = before.map { quoted(calendarNames[$0.calendarID] ?? $0.calendarID) } ?? "–"
                lines.append("Liste: " + old + " → " + quoted(calendarNames[listID] ?? listID))
            }
            if case .set(let due) = patch.due {
                lines.append("Fällig: " + format.optionalDue(before?.due) + " → " + format.optionalDue(due))
            }
            if case .set(let priority) = patch.priority {
                lines.append("Priorität: \(priority)")
            }
            if case .set(let notes) = patch.notes {
                lines.append("Notiz: " + optionalQuoted(before?.notes) + " → " + optionalQuoted(notes))
            }
            if case .set(let recurrence) = patch.recurrence {
                lines.append(recurrence == nil ? "Wiederholung: entfernt" : "Wiederholung: geändert")
            }
        case .updateEvent(let patch):
            lines.append("Termin ändern: " + quoted(oldTitle))
            lines.append(contentsOf: target(before, calendarNames: calendarNames, kind: "Kalender"))
            if case .set(let title) = patch.title {
                lines.append("Titel: " + quoted(oldTitle) + " → " + quoted(title))
            }
            if case .set(let start) = patch.start {
                lines.append("Beginn: " + format.optionalDate(before?.start) + " → " + format.date(start))
            }
            if case .set(let end) = patch.end {
                lines.append("Ende: " + format.optionalDate(before?.end) + " → " + format.date(end))
            }
            if case .set(let allDay) = patch.isAllDay {
                lines.append(allDay ? "Ganztägig: ja" : "Ganztägig: nein")
            }
            if case .set(let location) = patch.location {
                lines.append("Ort: " + optionalQuoted(location))
            }
            if case .set(let notes) = patch.notes {
                lines.append("Notiz: " + optionalQuoted(before?.notes) + " → " + optionalQuoted(notes))
            }
            if case .set(let calendarID) = patch.calendarID {
                let old = before.map { quoted(calendarNames[$0.calendarID] ?? $0.calendarID) } ?? "–"
                lines.append("Kalender: " + old + " → " + quoted(calendarNames[calendarID] ?? calendarID))
            }
            if case .set(let recurrence) = patch.recurrence {
                lines.append(recurrence == nil ? "Wiederholung: entfernt" : "Wiederholung: geändert")
            }
        case .complete(let done):
            lines.append((done ? "Als erledigt markieren: " : "Wieder öffnen: ") + quoted(oldTitle))
            lines.append(contentsOf: target(before, calendarNames: calendarNames, kind: "Liste"))
            let old = before?.isCompleted.map { $0 ? "erledigt" : "offen" } ?? "–"
            lines.append("Stand: " + old + " → " + (done ? "erledigt" : "offen"))
        case .move(let move):
            lines.append("Verschieben: " + quoted(move.title))
            lines.append(
                "Zeit: " + format.interval(move.old.start, move.old.end, allDay: false)
                    + " → " + format.interval(move.new.start, move.new.end, allDay: false)
            )
        }

        if let span = action.span {
            lines.append("Reichweite: " + spanText(span))
        }
        return lines.joined(separator: "\n")
    }

    static func spanText(_ span: SeriesSpan) -> String {
        switch span {
        case .thisOccurrence:
            return "nur dieser Termin der Serie"
        case .thisAndFuture:
            return "dieser und alle folgenden Termine der Serie"
        }
    }

    /// Tatsächlicher Stand des Ziels, wie die Prüfung ihn liest.
    static func current(_ values: ItemValues, calendarNames: [String: String], calendar: Calendar) -> String {
        let format = Formatting(calendar: calendar)
        var parts = [quoted(values.title)]
        parts.append(calendarNames[values.calendarID] ?? values.calendarID)
        if let start = values.start {
            if let end = values.end {
                parts.append(format.interval(start, end, allDay: false))
            } else {
                parts.append(format.date(start))
            }
        }
        if let due = values.due {
            parts.append("fällig " + format.due(due))
        }
        if let done = values.isCompleted {
            parts.append(done ? "erledigt" : "offen")
        }
        return "Aktueller Stand: " + parts.joined(separator: " · ")
    }

    static func conflict(_ conflict: Conflict, calendar: Calendar) -> String {
        let format = Formatting(calendar: calendar)
        switch conflict {
        case .overlap(let title, let interval, let isFixed):
            return "Überschneidet sich mit " + quoted(title) + " (" + format.interval(interval.start, interval.end, allDay: false)
                + (isFixed ? ", fix)" : ")")
        case .deadline(let taskTitle, let due):
            return "Liegt nach der Frist von " + quoted(taskTitle) + " (" + format.date(due) + ")"
        case .dependency(let blockedTitle, let prerequisiteTitle):
            return quoted(blockedTitle) + " wartet auf " + quoted(prerequisiteTitle)
        case .readOnly(let title):
            return quoted(title) + " ist schreibgeschützt"
        case .noSlot(let title):
            return "Kein freies Zeitfenster für " + quoted(title)
        }
    }

    static func outcome(_ outcome: ActionOutcome) -> String {
        switch outcome {
        case .executed:
            return "Ausgeführt"
        case .failed(let reason):
            let trimmed = reason.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "Gescheitert" : "Gescheitert: " + trimmed
        case .skipped:
            return "Nicht ausgeführt"
        }
    }

    static func quoted(_ text: String) -> String {
        "«" + text + "»"
    }

    private static func optionalQuoted(_ text: String?) -> String {
        guard let text, !text.isEmpty else {
            return "–"
        }
        return quoted(text)
    }

    private static func target(_ values: ItemValues?, calendarNames: [String: String], kind: String) -> [String] {
        guard let values, !values.calendarID.isEmpty else {
            return []
        }
        return ["Ziel: " + kind + " " + quoted(calendarNames[values.calendarID] ?? values.calendarID)]
    }

    private struct Formatting {
        let calendar: Calendar

        func date(_ date: Date) -> String {
            formatter(time: true).string(from: date)
        }

        func optionalDate(_ date: Date?) -> String {
            date.map(self.date) ?? "–"
        }

        func due(_ due: DueDate) -> String {
            formatter(time: due.hasTime).string(from: due.date)
        }

        func optionalDue(_ due: DueDate?) -> String {
            due.map(self.due) ?? "keine"
        }

        func interval(_ start: Date, _ end: Date, allDay: Bool) -> String {
            if allDay {
                return formatter(time: false).string(from: start) + " (ganztägig)"
            }
            let sameDay = calendar.isDate(start, inSameDayAs: end)
            let endText = sameDay ? timeOnly().string(from: end) : formatter(time: true).string(from: end)
            return formatter(time: true).string(from: start) + "–" + endText
        }

        private func formatter(time: Bool) -> DateFormatter {
            let formatter = DateFormatter()
            formatter.locale = ProposalText.locale
            formatter.calendar = calendar
            formatter.timeZone = calendar.timeZone
            formatter.dateStyle = .medium
            formatter.timeStyle = time ? .short : .none
            return formatter
        }

        private func timeOnly() -> DateFormatter {
            let formatter = DateFormatter()
            formatter.locale = ProposalText.locale
            formatter.calendar = calendar
            formatter.timeZone = calendar.timeZone
            formatter.dateStyle = .none
            formatter.timeStyle = .short
            return formatter
        }
    }
}
