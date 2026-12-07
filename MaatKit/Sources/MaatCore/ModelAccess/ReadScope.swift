import Foundation

/// Reine, auf Zweck, Zeitraum und Felder beschränkte Leseantwort für Modelle (C10, C12, L24).
///
/// - Nur Einträge aus freigegebenen Kalendern und Listen (`allowedCalendarIDs`); die
///   Handle-Funktion wird nur für ausgegebene Einträge freigegebener Quellen aufgerufen, bei freien
///   Fenstern nie.
/// - Nur der angefragte Zeitraum und nur die Felder des Zwecks; nie Notizen, Orte oder Kennungen
///   von Apple oder Datensätzen. Bereiche erscheinen mit ihrer maat-ID.
/// - `sourceTags` nennt die Kalender-IDs, aus denen die Antwort stammt.
public enum ReadScope {
    public static func answer(
        _ purpose: ReadPurpose,
        snapshot: PlanningSnapshot,
        policy: ModelAccessPolicy,
        time: TimeReport?,
        handle: (PlanItemID) -> String,
        calendar: Calendar
    ) throws -> ScopedResult {
        try answer(
            purpose,
            snapshot: snapshot,
            policy: policy,
            time: time,
            entities: Set(AppleEntity.allCases),
            handle: handle,
            sourceHandle: nil,
            calendar: calendar
        )
    }

    /// Wie oben, zusätzlich auf die Arten `entities` beschränkt (Lesefreigaben je Art) und mit
    /// Quellen-Handles für Kalenderangaben. Ohne `sourceHandle` trägt ein Kalender nur seinen Namen.
    static func answer(
        _ purpose: ReadPurpose,
        snapshot: PlanningSnapshot,
        policy: ModelAccessPolicy,
        time: TimeReport?,
        entities: Set<AppleEntity>,
        handle: (PlanItemID) -> String,
        sourceHandle: ((String) -> String)?,
        calendar: Calendar
    ) throws -> ScopedResult {
        let scope = Scope(snapshot: snapshot, allowed: policy.allowedCalendarIDs, entities: entities, calendar: calendar)
        switch purpose {
        case .deadlines(let day):
            return deadlines(day, scope, handle)
        case .freeSlots(let interval, let minMinutes):
            return try freeSlots(interval, minMinutes: minMinutes, scope)
        case .agenda(let from, let to):
            return try agenda(from: from, to: to, scope, handle, sourceHandle)
        case .tasks(let areaID, let column, let dueBefore):
            return tasks(areaID: areaID, column: column, dueBefore: dueBefore, scope, handle)
        case .areas:
            return areas(scope)
        case .timeReport(let interval, let areaID):
            return try timeReport(interval, areaID: areaID, report: time, scope, handle)
        }
    }

    // MARK: Zwecke

    private static func deadlines(_ day: DayKey, _ scope: Scope, _ handle: (PlanItemID) -> String) -> ScopedResult {
        var entries: [JSONValue] = []
        var tags = Set<String>()
        for item in scope.activeItems where scope.isVisible(item) {
            if let reminder = item.reminder {
                guard let due = reminder.due, DayKey(due.date, calendar: scope.calendar) == day else { continue }
                entries.append(.object([
                    "id": .string(handle(item.id)),
                    "title": .string(item.title),
                    "due": .string(ToolFormat.due(due, calendar: scope.calendar)),
                    "kind": .string(item.isDeadline ? "deadline" : "task"),
                    "areas": scope.areaList(item),
                    "completed": .bool(reminder.isCompleted),
                ]))
                tags.insert(item.calendarID)
            } else if let event = item.event, item.isDeadline {
                guard DayKey(event.start, calendar: scope.calendar) == day else { continue }
                let due = event.isAllDay
                    ? DayKey(event.start, calendar: scope.calendar).iso
                    : ToolFormat.time(event.start, calendar: scope.calendar)
                entries.append(.object([
                    "id": .string(handle(item.id)),
                    "title": .string(item.title),
                    "due": .string(due),
                    "kind": .string("deadline"),
                    "areas": scope.areaList(item),
                    "completed": .bool(false),
                ]))
                tags.insert(item.calendarID)
            }
        }
        return ScopedResult(
            content: .object(["day": .string(day.iso), "deadlines": .array(entries)]),
            sourceTags: tags
        )
    }

    private static func freeSlots(_ interval: DateInterval, minMinutes: Int, _ scope: Scope) throws -> ScopedResult {
        guard minMinutes >= 1, interval.duration > 0 else {
            throw MaatError.invalidInput("Ungültiger Zeitraum oder Mindestdauer.")
        }
        let calendar = scope.calendar
        let settings = PlanningSettings.standard

        // Belegt: nur zeitgebundene Termine freigegebener Kalender (L24); Erinnerungen und
        // ganztägige Termine belegen nicht.
        var busy: [DateInterval] = []
        var tags = Set<String>()
        if scope.entities.contains(.event) {
            for item in scope.activeItems where scope.isVisible(item) {
                guard let event = item.event else { continue }
                tags.insert(item.calendarID)
                guard !event.isAllDay, event.end > event.start else { continue }
                guard event.start < interval.end, event.end > interval.start else { continue }
                busy.append(DateInterval(start: event.start, end: event.end))
            }
            for source in scope.snapshot.calendars where source.entity == .event && scope.allowed.contains(source.id) {
                tags.insert(source.id)
            }
        }
        busy.sort { $0.start < $1.start }

        var slots: [JSONValue] = []
        var day = DayKey(interval.start, calendar: calendar)
        let lastDay = DayKey(interval.end.addingTimeInterval(-1), calendar: calendar)
        var remainingDays = 400
        while day <= lastDay, remainingDays > 0 {
            remainingDays -= 1
            let dayStart = day.start(in: calendar)
            let windowStart = minuteOfDay(settings.dayStartMinutes, dayStart: dayStart, calendar: calendar)
            let windowEnd = minuteOfDay(settings.dayEndMinutes, dayStart: dayStart, calendar: calendar)
            let start = max(windowStart, interval.start)
            let end = min(windowEnd, interval.end)
            if end > start {
                for free in subtract(busy, from: DateInterval(start: start, end: end)) {
                    let minutes = Int(free.duration / 60)
                    guard minutes >= minMinutes else { continue }
                    slots.append(.object([
                        "start": .string(ToolFormat.time(free.start, calendar: calendar)),
                        "end": .string(ToolFormat.time(free.end, calendar: calendar)),
                        "minutes": .number(Double(minutes)),
                    ]))
                }
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: dayStart) else { break }
            day = DayKey(next, calendar: calendar)
        }
        return ScopedResult(content: .object(["slots": .array(slots)]), sourceTags: tags)
    }

    private static func agenda(
        from: DayKey,
        to: DayKey,
        _ scope: Scope,
        _ handle: (PlanItemID) -> String,
        _ sourceHandle: ((String) -> String)?
    ) throws -> ScopedResult {
        guard from <= to else {
            throw MaatError.invalidInput("Der Zeitraum ist ungültig.")
        }
        let calendar = scope.calendar
        let rangeStart = from.start(in: calendar)
        let rangeEnd = to.interval(in: calendar).end

        var events: [JSONValue] = []
        var tasks: [JSONValue] = []
        var tags = Set<String>()
        for item in scope.activeItems where scope.isVisible(item) {
            if let event = item.event {
                let intersects = event.end > event.start
                    ? event.start < rangeEnd && event.end > rangeStart
                    : event.start >= rangeStart && event.start < rangeEnd
                guard intersects else { continue }
                var calendarValue: [String: JSONValue] = [:]
                if let sourceHandle {
                    calendarValue["id"] = .string(sourceHandle(item.calendarID))
                }
                if let name = scope.calendarName(item.calendarID) {
                    calendarValue["name"] = .string(name)
                }
                events.append(.object([
                    "id": .string(handle(item.id)),
                    "title": .string(item.title),
                    "start": .string(ToolFormat.time(event.start, calendar: calendar)),
                    "end": .string(ToolFormat.time(event.end, calendar: calendar)),
                    "all_day": .bool(event.isAllDay),
                    "calendar": .object(calendarValue),
                    "areas": scope.areaList(item),
                    "work_block": .bool(item.isWorkBlock),
                ]))
                tags.insert(item.calendarID)
            } else if let reminder = item.reminder, let due = reminder.due {
                let dueDay = DayKey(due.date, calendar: calendar)
                guard dueDay >= from, dueDay <= to else { continue }
                tasks.append(taskEntry(item, reminder: reminder, scope, handle))
                tags.insert(item.calendarID)
            }
        }
        return ScopedResult(content: .object(["events": .array(events), "tasks": .array(tasks)]), sourceTags: tags)
    }

    private static func tasks(
        areaID: MaatID?,
        column: KanbanColumn?,
        dueBefore: DayKey?,
        _ scope: Scope,
        _ handle: (PlanItemID) -> String
    ) -> ScopedResult {
        var entries: [JSONValue] = []
        var tags = Set<String>()
        for item in scope.activeItems where scope.isVisible(item) && !item.isDeadline {
            guard let reminder = item.reminder else { continue }
            if let areaID, !item.areaIDs.contains(areaID) { continue }
            if let column, scope.column(item, reminder: reminder) != column { continue }
            if let dueBefore {
                guard let due = reminder.due, DayKey(due.date, calendar: scope.calendar) < dueBefore else { continue }
            }
            guard case .object(var entry) = taskEntry(item, reminder: reminder, scope, handle) else { continue }
            var blockedBy: [JSONValue] = []
            for prerequisite in scope.visibleBlockers(item) {
                blockedBy.append(.object([
                    "id": .string(handle(prerequisite.id)),
                    "title": .string(prerequisite.title),
                ]))
                tags.insert(prerequisite.calendarID)
            }
            entry["blocked_by"] = .array(blockedBy)
            entries.append(.object(entry))
            tags.insert(item.calendarID)
        }
        return ScopedResult(content: .object(["tasks": .array(entries)]), sourceTags: tags)
    }

    private static func areas(_ scope: Scope) -> ScopedResult {
        let list = scope.sortedAreas.filter { $0.archivedAt == nil }.map { area in
            JSONValue.object(["id": .string(area.id.description), "name": .string(area.name)])
        }
        return ScopedResult(content: .object(["areas": .array(list)]), sourceTags: [])
    }

    /// Buchungen auf Einträge nicht freigegebener Quellen entfallen ganz: in den Aufgaben, in den
    /// Bereichssummen und im Total.
    private static func timeReport(
        _ interval: DateInterval,
        areaID: MaatID?,
        report: TimeReport?,
        _ scope: Scope,
        _ handle: (PlanItemID) -> String
    ) throws -> ScopedResult {
        guard interval.duration > 0 else {
            throw MaatError.invalidInput("Der Zeitraum ist ungültig.")
        }
        guard let report else {
            throw MaatError.unavailable("Keine Zeitauswertung.")
        }
        var taskEntries: [(item: PlanItem, seconds: Int)] = []
        var counted: [(item: PlanItem, seconds: Int)] = []
        for (recordID, seconds) in report.perTask {
            guard let item = scope.recordItem(recordID), scope.isVisible(item) else { continue }
            if let areaID, !item.areaIDs.contains(areaID) { continue }
            taskEntries.append((item, seconds))
            counted.append((item, seconds))
        }
        for (blockID, time) in report.perBlock where time.unassignedSeconds > 0 {
            guard let item = scope.recordItem(blockID), scope.isVisible(item) else { continue }
            if let areaID, !item.areaIDs.contains(areaID) { continue }
            counted.append((item, time.unassignedSeconds))
        }
        taskEntries.sort { PlanOrdering.precedes($0.item, $1.item) }

        var tags = Set<String>()
        var total = 0
        var perArea: [MaatID: Int] = [:]
        for entry in counted {
            total += entry.seconds
            tags.insert(entry.item.calendarID)
            let areas = areaID.map { entry.item.areaIDs.intersection([$0]) } ?? entry.item.areaIDs
            for area in areas {
                perArea[area, default: 0] += entry.seconds
            }
        }
        let tasks = taskEntries.map { entry in
            JSONValue.object([
                "id": .string(handle(entry.item.id)),
                "title": .string(entry.item.title),
                "minutes": .number(Double(entry.seconds / 60)),
            ])
        }
        var areaEntries: [JSONValue] = []
        for area in scope.sortedAreas {
            guard let seconds = perArea[area.id] else { continue }
            areaEntries.append(.object(["name": .string(area.name), "minutes": .number(Double(seconds / 60))]))
        }
        return ScopedResult(
            content: .object([
                "tasks": .array(tasks),
                "areas": .array(areaEntries),
                "total_minutes": .number(Double(total / 60)),
            ]),
            sourceTags: tags
        )
    }

    // MARK: Hilfen

    private static func taskEntry(
        _ item: PlanItem,
        reminder: AppleReminder,
        _ scope: Scope,
        _ handle: (PlanItemID) -> String
    ) -> JSONValue {
        var entry: [String: JSONValue] = [
            "id": .string(handle(item.id)),
            "title": .string(item.title),
            "completed": .bool(reminder.isCompleted),
            "areas": scope.areaList(item),
            "status": .string(ToolFormat.kanban(scope.column(item, reminder: reminder))),
        ]
        if let due = reminder.due {
            entry["due"] = .string(ToolFormat.due(due, calendar: scope.calendar))
        }
        return .object(entry)
    }

    /// Uhrzeit `minutes` nach Mitternacht des lokalen Tages (auch an Tagen der Zeitumstellung).
    private static func minuteOfDay(_ minutes: Int, dayStart: Date, calendar: Calendar) -> Date {
        if minutes >= 1440 {
            return calendar.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart.addingTimeInterval(86_400)
        }
        return calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: dayStart)
            ?? dayStart.addingTimeInterval(TimeInterval(minutes * 60))
    }

    /// Freie Teile von `window` ausserhalb der (nach Beginn sortierten) belegten Intervalle.
    private static func subtract(_ busy: [DateInterval], from window: DateInterval) -> [DateInterval] {
        var result: [DateInterval] = []
        var cursor = window.start
        for interval in busy {
            guard interval.end > cursor else { continue }
            guard interval.start < window.end else { break }
            if interval.start > cursor {
                result.append(DateInterval(start: cursor, end: min(interval.start, window.end)))
            }
            cursor = max(cursor, interval.end)
            if cursor >= window.end { break }
        }
        if cursor < window.end {
            result.append(DateInterval(start: cursor, end: window.end))
        }
        return result
    }
}

/// Sicht auf einen Stand, begrenzt auf freigegebene Quellen und Arten.
private struct Scope {
    let snapshot: PlanningSnapshot
    let allowed: Set<String>
    let entities: Set<AppleEntity>
    let calendar: Calendar
    let activeItems: [PlanItem]
    let sortedAreas: [Area]
    private let calendarNames: [String: String]

    init(snapshot: PlanningSnapshot, allowed: Set<String>, entities: Set<AppleEntity>, calendar: Calendar) {
        self.snapshot = snapshot
        self.allowed = allowed
        self.entities = entities
        self.calendar = calendar
        self.activeItems = PlanOrdering.unique(snapshot.items).sorted(by: PlanOrdering.precedes)
        var seenAreas = Set<MaatID>()
        self.sortedAreas = snapshot.areas.filter { seenAreas.insert($0.id).inserted }.sorted { lhs, rhs in
            if lhs.sortIndex != rhs.sortIndex { return lhs.sortIndex < rhs.sortIndex }
            if lhs.name != rhs.name { return lhs.name < rhs.name }
            return lhs.id.description < rhs.id.description
        }
        var calendars: [String: String] = [:]
        for source in snapshot.calendars where calendars[source.id] == nil {
            calendars[source.id] = source.title
        }
        self.calendarNames = calendars
    }

    /// Freigegebene Quelle und freigegebene Art. Der Kalender des Apple-Schlüssels muss ebenfalls
    /// freigegeben sein.
    func isVisible(_ item: PlanItem) -> Bool {
        guard entities.contains(item.entity), allowed.contains(item.calendarID) else { return false }
        if let key = item.event?.key ?? item.reminder?.key, !allowed.contains(key.calendarID) {
            return false
        }
        return true
    }

    func areaList(_ item: PlanItem) -> JSONValue {
        let list = sortedAreas.filter { item.areaIDs.contains($0.id) }.map { area in
            JSONValue.object(["id": .string(area.id.description), "name": .string(area.name)])
        }
        return .array(list)
    }

    func calendarName(_ id: String) -> String? {
        calendarNames[id]
    }

    /// Spalte nach L14, «Geblockt» nur durch sichtbare (freigegebene) offene Voraussetzungen; das
    /// vorberechnete `item.kanban` kann verborgene Voraussetzungen enthalten und wird nicht verwendet.
    func column(_ item: PlanItem, reminder: AppleReminder) -> KanbanColumn {
        KanbanRules.column(
            isCompleted: reminder.isCompleted,
            hasOpenPrerequisite: !visibleBlockers(item).isEmpty,
            startedAt: item.record?.startedAt
        )
    }

    /// Offene Voraussetzungen eines Eintrags, die selbst sichtbar sind.
    func visibleBlockers(_ item: PlanItem) -> [PlanItem] {
        var seen = Set<PlanItemID>()
        return item.blockers.compactMap { blocker in
            guard let prerequisite = self.item(matching: blocker.prerequisite),
                  isVisible(prerequisite),
                  seen.insert(prerequisite.id).inserted else { return nil }
            return prerequisite
        }
    }

    func item(matching id: PlanItemID) -> PlanItem? {
        activeItems.first { EntryMatch.matches(id, $0) }
    }

    /// Eintrag zu einer Datensatz-ID aus aktiver Planung oder Verlauf.
    func recordItem(_ recordID: MaatID) -> PlanItem? {
        let candidates = PlanOrdering.unique(snapshot.items) + PlanOrdering.unique(snapshot.history)
        return candidates.first { $0.id == .record(recordID) || $0.record?.id == recordID }
    }
}

/// Zuordnung von Identitäten über Datensatz-ID und Apple-Schlüssel (lokale Kennung und Vorkommen).
enum EntryMatch {
    static func aliases(of id: PlanItemID) -> Set<String> {
        switch id {
        case .record(let recordID):
            return ["r:" + recordID.description]
        case .apple(let key):
            return [appleAlias(key)]
        }
    }

    static func aliases(of item: PlanItem) -> Set<String> {
        var result = aliases(of: item.id)
        if let record = item.record {
            result.insert("r:" + record.id.description)
        }
        if let key = item.event?.key ?? item.reminder?.key {
            result.insert(appleAlias(key))
        }
        return result
    }

    static func matches(_ id: PlanItemID, _ item: PlanItem) -> Bool {
        item.id == id || !aliases(of: id).isDisjoint(with: aliases(of: item))
    }

    static func appleAlias(_ key: AppleItemKey) -> String {
        "a:" + PlanOrdering.entryKey(key)
    }
}
