import CryptoKit
import Foundation

/// Reine Prüfung eines Vorschlags gegen einen Planungsstand: aktuelle Werte, Veraltung, Konflikte,
/// Ausführbarkeit und Prüfstand (`reviewToken`).
enum ProposalEvaluation {
    /// Aktuelle Werte eines Eintrags (Titel, Kalender, Beginn, Ende, Fälligkeit, Notizen, Erledigt).
    static func values(of item: PlanItem) -> ItemValues {
        if let event = item.event {
            return ItemValues(
                title: event.title,
                calendarID: item.calendarID,
                start: event.start,
                end: event.end,
                notes: event.notes
            )
        }
        if let reminder = item.reminder {
            return ItemValues(
                title: reminder.title,
                calendarID: item.calendarID,
                due: reminder.due,
                notes: reminder.notes,
                isCompleted: reminder.isCompleted
            )
        }
        return ItemValues(title: item.title, calendarID: item.calendarID)
    }

    /// Aktueller Eintrag zu einer gespeicherten Identität (auch nach dem Anlegen eines Datensatzes).
    static func item(for id: PlanItemID, in snapshot: PlanningSnapshot) -> PlanItem? {
        let items = PlanOrdering.unique(snapshot.items)
        return items.first { $0.id == id } ?? items.first { EntryMatch.matches(id, $0) }
    }

    static func reviews(_ proposal: Proposal, snapshot: PlanningSnapshot) -> [ActionReview] {
        proposal.actions.map { review($0, in: proposal, snapshot: snapshot) }
    }

    static func review(_ action: ProposedAction, in proposal: Proposal, snapshot: PlanningSnapshot) -> ActionReview {
        switch action.payload {
        case .createTask(let draft):
            return ActionReview(
                actionID: action.id,
                current: nil,
                isStale: false,
                conflicts: [],
                isExecutable: targetWritable(draft.listID, entity: .reminder, snapshot: snapshot)
            )
        case .createEvent(let draft):
            return ActionReview(
                actionID: action.id,
                current: nil,
                isStale: false,
                conflicts: conflicts(DateInterval(start: draft.start, end: max(draft.start, draft.end)), excluding: [], snapshot: snapshot),
                isExecutable: targetWritable(draft.calendarID, entity: .event, snapshot: snapshot)
            )
        case .updateTask, .updateEvent, .complete, .move:
            guard let target = action.target, let item = item(for: target, in: snapshot) else {
                return ActionReview(actionID: action.id, current: nil, isStale: true, conflicts: [], isExecutable: false)
            }
            let current = values(of: item)
            let isStale = action.original.map { $0 != current } ?? false
            var conflicts: [Conflict] = []
            if let interval = proposedInterval(action.payload, current: current) {
                var excluded: [PlanItemID] = [item.id]
                var additional: [BusyInterval] = []
                for other in proposal.actions where other.id != action.id {
                    if case .move(let change) = other.payload {
                        excluded.append(change.item)
                        additional.append(BusyInterval(interval: change.new, title: change.title, isFixed: false))
                    }
                }
                conflicts = Self.conflicts(interval, excluding: excluded, snapshot: snapshot, additional: additional)
            }
            let expectedEntity: AppleEntity
            switch action.payload {
            case .updateTask, .complete: expectedEntity = .reminder
            default: expectedEntity = .event
            }
            let isExecutable = item.entity == expectedEntity && !item.isReadOnly
                && (item.event != nil || item.reminder != nil)
            return ActionReview(
                actionID: action.id,
                current: current,
                isStale: isStale,
                conflicts: conflicts,
                isExecutable: isExecutable
            )
        }
    }

    /// Prüfsumme über die aktuellen Werte aller Aktionen.
    static func token(_ proposal: Proposal, reviews: [ActionReview]) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var canonical = "maat.review.v1|" + proposal.id.description
        for review in reviews {
            canonical += "|" + review.actionID.description + "="
            if let current = review.current, let data = try? encoder.encode(current) {
                canonical += String(decoding: data, as: UTF8.self)
            } else {
                canonical += "-"
            }
        }
        let digest = SHA256.hash(data: Data(canonical.utf8))
        return digest.map { byte in
            let text = String(byte, radix: 16)
            return text.count == 1 ? "0" + text : text
        }.joined()
    }

    // MARK: Hilfen

    private static func targetWritable(_ calendarID: String?, entity: AppleEntity, snapshot: PlanningSnapshot) -> Bool {
        guard let calendarID else {
            return true
        }
        guard let source = snapshot.calendars.first(where: { $0.id == calendarID && $0.entity == entity }) else {
            return false
        }
        return source.allowsModifications
    }

    private static func proposedInterval(_ payload: ActionPayload, current: ItemValues) -> DateInterval? {
        switch payload {
        case .updateEvent(let patch):
            var start = current.start
            var end = current.end
            var changesTime = false
            if case .set(let value) = patch.start {
                start = value
                changesTime = true
            }
            if case .set(let value) = patch.end {
                end = value
                changesTime = true
            }
            guard changesTime, let start, let end else { return nil }
            return DateInterval(start: start, end: max(start, end))
        case .move(let change):
            return change.new
        default:
            return nil
        }
    }

    /// Überschneidungen mit zeitgebundenen Terminen aller Kalender (L24: die Vorschau in der App
    /// zeigt auch nicht freigegebene).
    private static func conflicts(
        _ interval: DateInterval,
        excluding: [PlanItemID],
        snapshot: PlanningSnapshot,
        additional: [BusyInterval] = []
    ) -> [Conflict] {
        guard interval.duration > 0 else { return [] }
        var result: [Conflict] = []
        for item in PlanOrdering.unique(snapshot.items).sorted(by: PlanOrdering.precedes) {
            guard let event = item.event, !event.isAllDay, event.end > event.start else { continue }
            guard !excluding.contains(where: { EntryMatch.matches($0, item) }) else { continue }
            guard event.start < interval.end, event.end > interval.start else { continue }
            let isFixed = snapshot.fixedCalendarIDs.contains(item.calendarID) || item.isReadOnly
            result.append(.overlap(
                title: item.title,
                interval: DateInterval(start: event.start, end: event.end),
                isFixed: isFixed
            ))
        }
        for busy in additional where busy.interval.start < interval.end && busy.interval.end > interval.start {
            result.append(.overlap(title: busy.title, interval: busy.interval, isFixed: busy.isFixed))
        }
        return result
    }
}
