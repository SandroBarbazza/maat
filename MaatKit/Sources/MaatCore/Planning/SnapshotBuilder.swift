import Foundation

/// Alle maat-Datensätze, die der Planungskern liest.
struct PlanningRecords: Sendable {
    var items: [ItemRecord] = []
    var areas: [Area] = []
    var areaSources: [AreaSource] = []
    var assignments: [AreaAssignment] = []
    var blockTasks: [BlockTask] = []
    var deadlineLinks: [DeadlineLink] = []
    var dependencies: [Dependency] = []
    var earmarks: [Earmark] = []
    var estimates: [Estimate] = []
    var series: [RecurringSeries] = []
    var calendarSettings: [CalendarSetting] = []
    var sessionEvents: [SessionEvent] = []

    static func load(from store: any MaatStore) async throws -> PlanningRecords {
        var records = PlanningRecords()
        records.items = try await store.all(ItemRecord.self)
        records.areas = try await store.all(Area.self)
        records.areaSources = try await store.all(AreaSource.self)
        records.assignments = try await store.all(AreaAssignment.self)
        records.blockTasks = try await store.all(BlockTask.self)
        records.deadlineLinks = try await store.all(DeadlineLink.self)
        records.dependencies = try await store.all(Dependency.self)
        records.earmarks = try await store.all(Earmark.self)
        records.estimates = try await store.all(Estimate.self)
        records.series = try await store.all(RecurringSeries.self)
        records.calendarSettings = try await store.all(CalendarSetting.self)
        records.sessionEvents = try await store.all(SessionEvent.self)
        return records
    }
}

/// Fügt gelesenen Apple-Bestand und maat-Daten zu einem `PlanningSnapshot` zusammen (rein).
struct SnapshotBuilder {
    var now: Date
    var window: DateInterval
    var access: [AppleEntity: AccessState]
    var calendars: [AppleCalendar]
    /// Jeder geladene oder direkt aufgelöste Eintrag einmal.
    var entries: [AppleEntry]
    /// Verknüpfte Datensätze und ihr Eintrag.
    var links: [MaatID: EntryIdentity]
    var records: PlanningRecords
    var issues: [PlanningIssue]
    var defaultCalendarIDs: [AppleEntity: String] = [:]

    func build() -> PlanningSnapshot {
        let context = Context(self)
        var events: [PlanItem] = []
        var reminders: [PlanItem] = []
        for entry in context.entries {
            let item = context.planItem(for: entry, record: context.owner[entry.identity])
            switch entry.entity {
            case .event: events.append(item)
            case .reminder: reminders.append(item)
            }
        }
        events.sort(by: PlanOrdering.precedes)
        reminders.sort(by: PlanOrdering.precedes)

        let history = context.recordsInOrder
            .filter { if case .deleted = $0.state { return true } else { return false } }
            .map { context.historyItem(for: $0) }
            .sorted(by: PlanOrdering.precedes)

        let areas = records.areas.sorted { lhs, rhs in
            if lhs.sortIndex != rhs.sortIndex { return lhs.sortIndex < rhs.sortIndex }
            if lhs.name != rhs.name { return lhs.name < rhs.name }
            return lhs.id.description < rhs.id.description
        }
        let areaSources = records.areaSources.sorted { lhs, rhs in
            if lhs.areaID != rhs.areaID { return lhs.areaID.description < rhs.areaID.description }
            if lhs.entity != rhs.entity { return lhs.entity.rawValue < rhs.entity.rawValue }
            if lhs.calendarID != rhs.calendarID { return lhs.calendarID < rhs.calendarID }
            return lhs.id.description < rhs.id.description
        }
        let fixed = Set(records.calendarSettings.filter(\.isFixed).map(\.calendarID))

        return PlanningSnapshot(
            generatedAt: now,
            window: window,
            access: access,
            calendars: calendars,
            fixedCalendarIDs: fixed,
            areas: areas,
            areaSources: areaSources,
            items: PlanOrdering.unique(events + reminders),
            history: PlanOrdering.unique(history),
            issues: issues,
            defaultCalendarIDs: defaultCalendarIDs
        )
    }
}

/// Nachschlagetabellen für einen Aufbau.
private struct Context {
    let entries: [AppleEntry]
    let recordsInOrder: [ItemRecord]
    let recordsByID: [MaatID: ItemRecord]
    /// Eintrag eines verknüpften Datensatzes.
    let recordEntry: [MaatID: AppleEntry]
    /// Datensatz, der einen Eintrag trägt (bei mehreren der älteste).
    let owner: [EntryIdentity: ItemRecord]
    let calendarsByID: [String: AppleCalendar]
    let sourceAreas: [SourceKey: Set<MaatID>]
    let assignedAreas: [MaatID: Set<MaatID>]
    let childrenByParent: [MaatID: [ItemRecord]]
    let tasksByBlock: [MaatID: [BlockTask]]
    let blocksByTask: [MaatID: [BlockTask]]
    let deadlinesByTask: [MaatID: [MaatID]]
    let membersByDeadline: [MaatID: [MaatID]]
    let prerequisitesByItem: [MaatID: [MaatID]]
    let earmarksByItem: [MaatID: [DayKey]]
    let estimateByItem: [MaatID: Int]
    let seriesByID: [MaatID: RecurringSeries]
    let booked: [MaatID: Int]

    struct SourceKey: Hashable {
        var entity: AppleEntity
        var calendarID: String
    }

    init(_ builder: SnapshotBuilder) {
        let records = builder.records
        var entryByIdentity: [EntryIdentity: AppleEntry] = [:]
        var entries: [AppleEntry] = []
        for entry in builder.entries where entryByIdentity[entry.identity] == nil {
            entryByIdentity[entry.identity] = entry
            entries.append(entry)
        }
        self.entries = entries

        let ordered = records.items.sorted { lhs, rhs in
            if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
            return lhs.id.description < rhs.id.description
        }
        self.recordsInOrder = ordered
        var byID: [MaatID: ItemRecord] = [:]
        for record in ordered where byID[record.id] == nil {
            byID[record.id] = record
        }
        self.recordsByID = byID

        var recordEntry: [MaatID: AppleEntry] = [:]
        var owner: [EntryIdentity: ItemRecord] = [:]
        for record in ordered {
            guard let identity = builder.links[record.id], let entry = entryByIdentity[identity] else { continue }
            recordEntry[record.id] = entry
            if owner[identity] == nil {
                owner[identity] = record
            }
        }
        self.recordEntry = recordEntry
        self.owner = owner

        var calendarsByID: [String: AppleCalendar] = [:]
        for calendar in builder.calendars where calendarsByID[calendar.id] == nil {
            calendarsByID[calendar.id] = calendar
        }
        self.calendarsByID = calendarsByID

        var sourceAreas: [SourceKey: Set<MaatID>] = [:]
        for source in records.areaSources {
            sourceAreas[SourceKey(entity: source.entity, calendarID: source.calendarID), default: []].insert(source.areaID)
        }
        self.sourceAreas = sourceAreas

        var assignedAreas: [MaatID: Set<MaatID>] = [:]
        for assignment in records.assignments {
            assignedAreas[assignment.itemID, default: []].insert(assignment.areaID)
        }
        self.assignedAreas = assignedAreas

        var children: [MaatID: [ItemRecord]] = [:]
        for record in ordered {
            if let parentID = record.parentID, parentID != record.id {
                children[parentID, default: []].append(record)
            }
        }
        self.childrenByParent = children

        var tasksByBlock: [MaatID: [BlockTask]] = [:]
        var blocksByTask: [MaatID: [BlockTask]] = [:]
        for link in records.blockTasks {
            tasksByBlock[link.blockItemID, default: []].append(link)
            blocksByTask[link.taskItemID, default: []].append(link)
        }
        self.tasksByBlock = tasksByBlock
        self.blocksByTask = blocksByTask

        var deadlinesByTask: [MaatID: [MaatID]] = [:]
        var membersByDeadline: [MaatID: [MaatID]] = [:]
        for link in records.deadlineLinks {
            deadlinesByTask[link.taskItemID, default: []].append(link.deadlineItemID)
            membersByDeadline[link.deadlineItemID, default: []].append(link.taskItemID)
        }
        self.deadlinesByTask = deadlinesByTask
        self.membersByDeadline = membersByDeadline

        var prerequisites: [MaatID: [MaatID]] = [:]
        for dependency in records.dependencies {
            prerequisites[dependency.blockedItemID, default: []].append(dependency.prerequisiteItemID)
        }
        self.prerequisitesByItem = prerequisites

        var earmarks: [MaatID: [DayKey]] = [:]
        for earmark in records.earmarks {
            earmarks[earmark.itemID, default: []].append(earmark.day)
        }
        self.earmarksByItem = earmarks.mapValues { Array(Set($0)).sorted() }

        var estimates: [MaatID: (id: String, minutes: Int)] = [:]
        for estimate in records.estimates {
            let key = estimate.id.description
            if let existing = estimates[estimate.itemID], existing.id <= key { continue }
            estimates[estimate.itemID] = (key, estimate.totalMinutes)
        }
        self.estimateByItem = estimates.mapValues(\.minutes)

        var seriesByID: [MaatID: RecurringSeries] = [:]
        for series in records.series where seriesByID[series.id] == nil {
            seriesByID[series.id] = series
        }
        self.seriesByID = seriesByID

        let sessionEvents = records.sessionEvents.sorted { lhs, rhs in
            if lhs.at != rhs.at { return lhs.at < rhs.at }
            return lhs.id.description < rhs.id.description
        }
        self.booked = TimeLedger.bookedSeconds(byTask: sessionEvents, now: builder.now)
    }

    // MARK: Zustand verwandter Datensätze

    func isDeleted(_ record: ItemRecord) -> Bool {
        if case .deleted = record.state { return true }
        return false
    }

    /// Vorhandener, nicht gelöschter Datensatz.
    func activeRecord(_ id: MaatID) -> ItemRecord? {
        guard let record = recordsByID[id], !isDeleted(record) else { return nil }
        return record
    }

    func isCompleted(_ record: ItemRecord) -> Bool {
        recordEntry[record.id]?.isCompleted ?? record.lastKnown.isCompleted
    }

    func title(_ record: ItemRecord) -> String {
        recordEntry[record.id]?.title ?? record.lastKnown.title
    }

    func time(_ record: ItemRecord) -> Date? {
        if let entry = recordEntry[record.id] {
            return entry.date
        }
        return record.lastKnown.date
    }

    /// Nach Zeit (ohne Zeit zuletzt), Titel, Identität; jede Identität einmal.
    func ordered(_ records: [ItemRecord]) -> [PlanItemID] {
        var seen = Set<MaatID>()
        return records
            .filter { seen.insert($0.id).inserted }
            .sorted { lhs, rhs in
                PlanOrdering.compare(
                    time(lhs), title(lhs), PlanOrdering.idKey(.record(lhs.id)),
                    time(rhs), title(rhs), PlanOrdering.idKey(.record(rhs.id))
                )
            }
            .map { PlanItemID.record($0.id) }
    }

    func areaIDs(entity: AppleEntity, calendarID: String, record: ItemRecord?) -> Set<MaatID> {
        var result = sourceAreas[SourceKey(entity: entity, calendarID: calendarID)] ?? []
        if let record, let assigned = assignedAreas[record.id] {
            result.formUnion(assigned)
        }
        return result
    }

    func series(for record: ItemRecord?, native: RecurrenceRule?) -> SeriesInfo? {
        if let seriesID = record?.seriesID, let series = seriesByID[seriesID] {
            return SeriesInfo(seriesID: seriesID, recurrence: series.recurrence)
        }
        return native.map { SeriesInfo(seriesID: nil, recurrence: .calendar($0)) }
    }

    // MARK: Einträge

    func planItem(for entry: AppleEntry, record: ItemRecord?) -> PlanItem {
        var event: AppleEvent?
        var reminder: AppleReminder?
        switch entry {
        case .event(let value): event = value
        case .reminder(let value): reminder = value
        }

        var item = PlanItem(
            id: record.map { .record($0.id) } ?? .apple(entry.key),
            entity: entry.entity,
            title: entry.title,
            event: event,
            reminder: reminder,
            record: record,
            linkState: record?.state ?? .linked,
            calendarID: entry.calendarID,
            isReadOnly: calendarsByID[entry.calendarID].map { !$0.allowsModifications } ?? false,
            areaIDs: areaIDs(entity: entry.entity, calendarID: entry.calendarID, record: record),
            isWorkBlock: record?.isWorkBlock ?? false,
            isDeadline: record?.isDeadline ?? false,
            children: [],
            checklist: [],
            blocks: [],
            deadlineMembers: [],
            blockers: [],
            earmarks: [],
            bookedSeconds: 0,
            series: series(for: record, native: entry.recurrence)
        )

        guard let record else {
            if let reminder {
                item.kanban = KanbanRules.column(isCompleted: reminder.isCompleted, hasOpenPrerequisite: false, startedAt: nil)
            }
            return item
        }
        let id = record.id

        item.parent = record.parentID.flatMap { $0 == id ? nil : PlanItemID.record($0) }

        let children = (childrenByParent[id] ?? []).filter { !isDeleted($0) }
        item.children = ordered(children)

        var checklistRecords: [ItemRecord] = []
        var seenTasks = Set<MaatID>()
        let checklistLinks = (tasksByBlock[id] ?? []).sorted { lhs, rhs in
            if lhs.sortIndex != rhs.sortIndex { return lhs.sortIndex < rhs.sortIndex }
            if lhs.taskItemID != rhs.taskItemID { return lhs.taskItemID.description < rhs.taskItemID.description }
            return lhs.id.description < rhs.id.description
        }
        for link in checklistLinks {
            guard let task = activeRecord(link.taskItemID), seenTasks.insert(task.id).inserted else { continue }
            checklistRecords.append(task)
        }
        item.checklist = checklistRecords.map { .record($0.id) }

        item.blocks = ordered((blocksByTask[id] ?? []).compactMap { activeRecord($0.blockItemID) })

        item.deadline = ordered((deadlinesByTask[id] ?? []).compactMap(activeRecord)).first
        item.deadlineMembers = ordered((membersByDeadline[id] ?? []).compactMap(activeRecord))

        let openPrerequisites = (prerequisitesByItem[id] ?? [])
            .compactMap(activeRecord)
            .filter { $0.id != id && !isCompleted($0) }
        let prerequisiteByID = Dictionary(openPrerequisites.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        item.blockers = ordered(openPrerequisites).compactMap { prerequisiteID in
            guard case .record(let recordID) = prerequisiteID, let prerequisite = prerequisiteByID[recordID] else { return nil }
            return Blocker(prerequisite: prerequisiteID, title: title(prerequisite))
        }

        if let reminder {
            item.kanban = KanbanRules.column(
                isCompleted: reminder.isCompleted,
                hasOpenPrerequisite: !item.blockers.isEmpty,
                startedAt: record.startedAt
            )
        }

        item.earmarks = earmarksByItem[id] ?? []

        if !children.isEmpty {
            let unique = uniqueRecords(children)
            item.progress = ItemProgress(done: unique.filter(isCompleted).count, total: unique.count)
        } else if !checklistRecords.isEmpty {
            item.progress = ItemProgress(done: checklistRecords.filter(isCompleted).count, total: checklistRecords.count)
        }

        item.estimateMinutes = estimateByItem[id]
        item.bookedSeconds = booked[id] ?? 0
        return item
    }

    /// Verlaufseintrag eines gelöschten Datensatzes aus `lastKnown`.
    func historyItem(for record: ItemRecord) -> PlanItem {
        let entity = record.ref.entity
        let calendarID = record.lastKnown.calendarID
        var item = PlanItem(
            id: .record(record.id),
            entity: entity,
            title: record.lastKnown.title,
            record: record,
            linkState: record.state,
            calendarID: calendarID,
            isReadOnly: calendarsByID[calendarID].map { !$0.allowsModifications } ?? false,
            areaIDs: areaIDs(entity: entity, calendarID: calendarID, record: record),
            isWorkBlock: record.isWorkBlock,
            isDeadline: record.isDeadline,
            children: [],
            checklist: [],
            blocks: [],
            deadlineMembers: [],
            blockers: [],
            earmarks: [],
            estimateMinutes: estimateByItem[record.id],
            bookedSeconds: booked[record.id] ?? 0,
            series: series(for: record, native: nil)
        )
        item.parent = record.parentID.flatMap { $0 == record.id ? nil : PlanItemID.record($0) }
        if entity == .reminder {
            item.kanban = KanbanRules.column(
                isCompleted: record.lastKnown.isCompleted,
                hasOpenPrerequisite: false,
                startedAt: record.startedAt
            )
        }
        return item
    }

    private func uniqueRecords(_ records: [ItemRecord]) -> [ItemRecord] {
        var seen = Set<MaatID>()
        return records.filter { seen.insert($0.id).inserted }
    }
}
