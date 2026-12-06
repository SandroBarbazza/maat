import Foundation

/// Reine Umplanung (L17, L35): prüft gewünschte Verschiebungen gegen feste Termine, verdrängt bewegliche
/// Termine als Vorschlag und nennt Hinweise. Ohne Uhr, Port oder Zufall: «jetzt» ist
/// `snapshot.generatedAt`; gleiche Eingaben und gleicher ID-Generator ergeben denselben Plan.
public enum RescheduleEngine {
    public static func plan(
        _ request: MoveRequest,
        in snapshot: PlanningSnapshot,
        settings: PlanningSettings,
        calendar: Calendar,
        ids: any IDGenerating
    ) -> ReschedulePlan {
        let planner = ReschedulePlanner(snapshot: snapshot, settings: settings, calendar: calendar)
        return planner.plan(request, ids: ids)
    }
}

/// Ein zeitgebundener Termin des Planungsstands mit seiner Klasse nach L35.
struct RescheduleEntry {
    var item: PlanItem
    var interval: DateInterval
    /// Fest: fixer oder schreibgeschützter Kalender.
    var isFixed: Bool
    var isReadOnly: Bool
    var sortKey: String
    var position: Int

    var id: PlanItemID { item.id }
    var title: String { item.title }
}

/// Ein gesetzter Vorschlag vor der Vergabe seiner ID.
struct ReschedulePlacement {
    var entry: RescheduleEntry
    var new: DateInterval
    var cause: MoveCause
}

/// Konfliktliste ohne Doppelte, in Reihenfolge des ersten Auftretens.
struct RescheduleConflictList {
    private(set) var items: [Conflict] = []

    mutating func add(_ conflict: Conflict) {
        if !items.contains(conflict) {
            items.append(conflict)
        }
    }
}

struct ReschedulePlanner {
    let snapshot: PlanningSnapshot
    let settings: PlanningSettings
    let calendar: Calendar

    /// Alle zeitgebundenen Termine in Reihenfolge des Planungsstands, je Identität einmal.
    let entries: [RescheduleEntry]
    private let entryPositionByID: [PlanItemID: Int]
    private let itemsByID: [PlanItemID: PlanItem]

    init(snapshot: PlanningSnapshot, settings: PlanningSettings, calendar: Calendar) {
        self.snapshot = snapshot
        self.settings = settings
        self.calendar = calendar

        var itemsByID: [PlanItemID: PlanItem] = [:]
        for item in snapshot.items where itemsByID[item.id] == nil {
            itemsByID[item.id] = item
        }
        self.itemsByID = itemsByID

        var calendarsByID: [String: AppleCalendar] = [:]
        for calendar in snapshot.calendars where calendarsByID[calendar.id] == nil {
            calendarsByID[calendar.id] = calendar
        }

        var entries: [RescheduleEntry] = []
        var positions: [PlanItemID: Int] = [:]
        for item in snapshot.items where positions[item.id] == nil {
            guard let interval = Self.timedInterval(of: item) else {
                continue
            }
            var calendarIDs = [item.calendarID]
            if let eventCalendarID = item.event?.key.calendarID, eventCalendarID != item.calendarID {
                calendarIDs.append(eventCalendarID)
            }
            let isReadOnly = item.isReadOnly
                || calendarIDs.contains { calendarsByID[$0]?.allowsModifications == false }
            let isFixed = isReadOnly || calendarIDs.contains { snapshot.fixedCalendarIDs.contains($0) }
            positions[item.id] = entries.count
            entries.append(RescheduleEntry(
                item: item,
                interval: interval,
                isFixed: isFixed,
                isReadOnly: isReadOnly,
                sortKey: RescheduleMath.sortKey(item.id),
                position: entries.count
            ))
        }
        self.entries = entries
        self.entryPositionByID = positions
    }

    /// Intervall eines zeitgebundenen Termins; ganztägige Termine und Erinnerungen belegen keine Zeit.
    static func timedInterval(of item: PlanItem) -> DateInterval? {
        guard let event = item.event, !event.isAllDay else {
            return nil
        }
        return RescheduleMath.interval(start: event.start, end: event.end)
    }

    // MARK: Auflösung

    /// Eintrag zu einer Identität: direkt, sonst über den Apple-Schlüssel bzw. die maat-ID.
    func resolve(_ id: PlanItemID) -> PlanItem? {
        if let item = itemsByID[id] {
            return item
        }
        switch id {
        case .apple(let key):
            return snapshot.items.first { $0.event?.key == key || $0.reminder?.key == key }
        case .record(let recordID):
            return snapshot.items.first { $0.record?.id == recordID }
        }
    }

    func entry(for id: PlanItemID) -> RescheduleEntry? {
        guard let item = resolve(id), let position = entryPositionByID[item.id] else {
            return nil
        }
        return entries[position]
    }

    // MARK: Plan

    func plan(_ request: MoveRequest, ids: any IDGenerating) -> ReschedulePlan {
        var conflicts = RescheduleConflictList()
        let earliest = snapshot.generatedAt

        // Angefragte, verschiebbare Einträge: ihr bisheriger Platz gilt bei der Anfrage nie als belegt.
        var requestedMoving = Set<PlanItemID>()
        for move in request.moves {
            if let entry = entry(for: move.item), !entry.isReadOnly {
                requestedMoving.insert(entry.id)
            }
        }
        let stayingFixed = entries.filter { $0.isFixed && !requestedMoving.contains($0.id) }

        // 1. Gewünschte Verschiebungen in Reihenfolge der Anfrage.
        var targets: [ReschedulePlacement] = []
        var processed = Set<PlanItemID>()
        for move in request.moves {
            guard let entry = entry(for: move.item), !processed.contains(entry.id) else {
                continue
            }
            processed.insert(entry.id)
            if entry.isReadOnly {
                conflicts.add(.readOnly(title: entry.title))
                continue
            }
            let duration: TimeInterval
            if let newEnd = move.newEnd {
                duration = newEnd.timeIntervalSince(move.newStart)
            } else {
                duration = entry.interval.duration
            }
            guard let wish = RescheduleMath.interval(start: move.newStart, duration: duration) else {
                continue
            }
            let fixedHits = stayingFixed
                .filter { RescheduleMath.overlaps($0.interval, wish) }
                .sorted(by: Self.entryOrder)
            let targetHits = targets.filter { RescheduleMath.overlaps($0.new, wish) }
            if fixedHits.isEmpty && targetHits.isEmpty {
                targets.append(ReschedulePlacement(entry: entry, new: wish, cause: .requested))
                continue
            }
            for fixed in fixedHits {
                conflicts.add(.overlap(title: fixed.title, interval: fixed.interval, isFixed: true))
            }
            for target in targetHits {
                conflicts.add(.overlap(title: target.entry.title, interval: target.new, isFixed: false))
            }
            var busy = stayingFixed.map { BusyInterval(interval: $0.interval, title: $0.title, isFixed: true) }
            busy += targets.map { BusyInterval(interval: $0.new, title: $0.entry.title, isFixed: false) }
            guard let slot = SlotFinder.slots(
                duration: duration,
                near: move.newStart,
                earliest: earliest,
                busy: busy,
                settings: settings,
                calendar: calendar,
                limit: 1
            ).first else {
                conflicts.add(.noSlot(title: entry.title))
                continue
            }
            targets.append(ReschedulePlacement(entry: entry, new: slot.interval, cause: .requested))
        }

        // 2. Verdrängte bewegliche Termine, nach bisherigem Beginn; keine Kaskade.
        var displaced: [(entry: RescheduleEntry, byTitle: String)] = []
        for entry in entries where !entry.isFixed && !requestedMoving.contains(entry.id) {
            if let hit = targets.first(where: { RescheduleMath.overlaps($0.new, entry.interval) }) {
                displaced.append((entry, hit.entry.title))
            }
        }
        displaced.sort { Self.entryOrder($0.entry, $1.entry) }

        var placements = targets
        var pending = Set(displaced.map { $0.entry.id })
        for candidate in displaced {
            let entry = candidate.entry
            pending.remove(entry.id)
            conflicts.add(.overlap(title: entry.title, interval: entry.interval, isFixed: false))
            let moved = Set(placements.map { $0.entry.id })
            var busy: [BusyInterval] = []
            for other in entries
            where other.id != entry.id && !moved.contains(other.id) && !pending.contains(other.id) {
                busy.append(BusyInterval(interval: other.interval, title: other.title, isFixed: other.isFixed))
            }
            busy += placements.map { BusyInterval(interval: $0.new, title: $0.entry.title, isFixed: false) }
            guard let slot = SlotFinder.slots(
                duration: entry.interval.duration,
                near: entry.interval.start,
                earliest: earliest,
                busy: busy,
                settings: settings,
                calendar: calendar,
                limit: 1
            ).first else {
                conflicts.add(.noSlot(title: entry.title))
                continue
            }
            placements.append(ReschedulePlacement(entry: entry, new: slot.interval, cause: .displaced(byTitle: candidate.byTitle)))
        }

        // 3. Hinweise je Vorschlag gegen die Endlage.
        let moved = Set(placements.map { $0.entry.id })
        var finalPositions: [PlanItemID: DateInterval] = [:]
        var layout: [(id: PlanItemID, occupant: RescheduleMath.Occupant)] = []
        for entry in entries where !moved.contains(entry.id) {
            finalPositions[entry.id] = entry.interval
            layout.append((entry.id, RescheduleMath.Occupant(interval: entry.interval, title: entry.title)))
        }
        for placement in placements {
            finalPositions[placement.entry.id] = placement.new
            layout.append((placement.entry.id, RescheduleMath.Occupant(interval: placement.new, title: placement.entry.title)))
        }

        var changes: [ProposedMove] = []
        for placement in placements {
            let neighbors = layout.filter { $0.id != placement.entry.id }.map { $0.occupant }
            var warnings: [MoveWarning] = []
            func warn(_ warning: MoveWarning) {
                if !warnings.contains(warning) {
                    warnings.append(warning)
                }
            }
            if let tight = RescheduleMath.tightNeighbor(
                of: placement.new,
                among: neighbors,
                preferredGapMinutes: settings.preferredGapMinutes
            ) {
                warn(.tightTransition(neighborTitle: tight.title, gapMinutes: tight.gapMinutes))
            }
            if !RescheduleMath.isInsideDayWindow(placement.new, settings: settings, calendar: calendar) {
                warn(.outsideDayWindow)
            }
            let tasks = tasks(ofBlock: placement.entry.item)
            for task in tasks {
                for due in violatedDeadlines(of: task, newEnd: placement.new.end) {
                    warn(.afterDeadline(title: task.title, due: due))
                    conflicts.add(.deadline(taskTitle: task.title, due: due))
                }
            }
            for task in tasks {
                for prerequisite in task.blockers {
                    guard let title = openPrerequisiteTitle(
                        prerequisite,
                        excludingBlock: placement.entry.id,
                        newStart: placement.new.start,
                        finalPositions: finalPositions
                    ) else {
                        continue
                    }
                    warn(.beforePrerequisite(title: title))
                    conflicts.add(.dependency(blockedTitle: task.title, prerequisiteTitle: title))
                }
            }
            changes.append(ProposedMove(
                id: ids.next(),
                item: placement.entry.id,
                title: placement.entry.title,
                old: placement.entry.interval,
                new: placement.new,
                cause: placement.cause,
                warnings: warnings
            ))
        }

        return ReschedulePlan(request: request, changes: changes, conflicts: conflicts.items)
    }

    /// Reihenfolge: bisheriger Beginn, dann Titel, dann Identität, dann Lage im Planungsstand.
    static func entryOrder(_ lhs: RescheduleEntry, _ rhs: RescheduleEntry) -> Bool {
        if lhs.interval.start != rhs.interval.start {
            return lhs.interval.start < rhs.interval.start
        }
        if lhs.title != rhs.title {
            return lhs.title < rhs.title
        }
        if lhs.sortKey != rhs.sortKey {
            return lhs.sortKey < rhs.sortKey
        }
        return lhs.position < rhs.position
    }

    // MARK: Fristen und Abhängigkeiten

    /// Aufgaben eines Blocks: seine Checkliste, ergänzt um Aufgaben, die den Block unter `blocks` führen.
    func tasks(ofBlock block: PlanItem) -> [PlanItem] {
        var result: [PlanItem] = []
        var seen = Set<PlanItemID>()
        for id in block.checklist {
            if let task = resolve(id), task.id != block.id, seen.insert(task.id).inserted {
                result.append(task)
            }
        }
        for item in snapshot.items where item.id != block.id && item.blocks.contains(block.id) {
            if seen.insert(item.id).inserted {
                result.append(item)
            }
        }
        return result
    }

    /// Verletzte Fälligkeiten einer offenen Aufgabe (eigene Fälligkeit, verknüpfte Frist), jeweils strikt
    /// vor dem neuen Ende. Gemeldet wird der gespeicherte Zeitpunkt.
    func violatedDeadlines(of task: PlanItem, newEnd: Date) -> [Date] {
        guard task.reminder?.isCompleted != true else {
            return []
        }
        var result: [Date] = []
        if let due = task.reminder?.due, let boundary = boundary(of: due), boundary.compare < newEnd {
            result.append(boundary.report)
        }
        if let deadlineID = task.deadline,
           let deadline = resolve(deadlineID),
           deadline.reminder?.isCompleted != true,
           let boundary = deadlineBoundary(of: deadline),
           boundary.compare < newEnd,
           !result.contains(boundary.report) {
            result.append(boundary.report)
        }
        return result
    }

    /// Fälligkeit mit Uhrzeit gilt zu diesem Zeitpunkt; ohne Uhrzeit bis zum Ende des lokalen Tages.
    private func boundary(of due: DueDate) -> (compare: Date, report: Date)? {
        if due.hasTime {
            return (due.date, due.date)
        }
        let dayStart = calendar.startOfDay(for: due.date)
        guard let nextDay = calendar.date(byAdding: .day, value: 1, to: dayStart) else {
            return nil
        }
        return (nextDay, due.date)
    }

    /// Zeitpunkt eines Fristeintrags: Fälligkeit der Erinnerung bzw. Beginn des Termins
    /// (ganztägig: bis zum Ende seines ersten Tages).
    private func deadlineBoundary(of deadline: PlanItem) -> (compare: Date, report: Date)? {
        if let due = deadline.reminder?.due {
            return boundary(of: due)
        }
        if let event = deadline.event {
            if event.isAllDay {
                return boundary(of: DueDate(date: event.start, hasTime: false))
            }
            return (event.start, event.start)
        }
        return nil
    }

    /// Titel einer offenen Voraussetzung, deren zeitlich letzter geplanter Block (in der Endlage)
    /// strikt nach `newStart` endet; sonst `nil`.
    private func openPrerequisiteTitle(
        _ blocker: Blocker,
        excludingBlock blockID: PlanItemID,
        newStart: Date,
        finalPositions: [PlanItemID: DateInterval]
    ) -> String? {
        guard let prerequisite = resolve(blocker.prerequisite) else {
            return nil
        }
        guard prerequisite.reminder?.isCompleted != true else {
            return nil
        }
        var latestEnd: Date?
        for id in blockIDs(ofTask: prerequisite) where id != blockID {
            guard let interval = finalPositions[id] else {
                continue
            }
            if let current = latestEnd {
                latestEnd = max(current, interval.end)
            } else {
                latestEnd = interval.end
            }
        }
        guard let latestEnd, latestEnd > newStart else {
            return nil
        }
        return prerequisite.title
    }

    /// Blöcke einer Aufgabe: ihre `blocks`, ergänzt um Blöcke, deren Checkliste sie führt.
    private func blockIDs(ofTask task: PlanItem) -> [PlanItemID] {
        var result: [PlanItemID] = []
        var seen = Set<PlanItemID>()
        for id in task.blocks {
            let resolved = resolve(id)?.id ?? id
            if resolved != task.id, seen.insert(resolved).inserted {
                result.append(resolved)
            }
        }
        for item in snapshot.items where item.id != task.id && item.checklist.contains(task.id) {
            if seen.insert(item.id).inserted {
                result.append(item.id)
            }
        }
        return result
    }
}
