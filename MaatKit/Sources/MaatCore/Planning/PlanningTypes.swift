import Foundation

public enum PlanItemID: Hashable, Sendable, Codable {
    case record(MaatID)
    case apple(AppleItemKey)
}

public enum KanbanColumn: String, Sendable, Codable, CaseIterable {
    case open
    case inProgress
    case blocked
    case done
}

public struct Blocker: Sendable, Equatable, Codable {
    public var prerequisite: PlanItemID
    public var title: String

    public init(prerequisite: PlanItemID, title: String) {
        self.prerequisite = prerequisite
        self.title = title
    }
}

public struct ItemProgress: Sendable, Equatable, Codable {
    public var done: Int
    public var total: Int

    public init(done: Int, total: Int) {
        self.done = done
        self.total = total
    }
}

public struct SeriesInfo: Sendable, Equatable, Codable {
    public var seriesID: MaatID?
    public var recurrence: TaskRecurrence

    public init(seriesID: MaatID? = nil, recurrence: TaskRecurrence) {
        self.seriesID = seriesID
        self.recurrence = recurrence
    }
}

public struct PlanItem: Identifiable, Sendable, Equatable {
    public var id: PlanItemID
    public var entity: AppleEntity
    public var title: String
    public var event: AppleEvent?
    public var reminder: AppleReminder?
    public var record: ItemRecord?
    public var linkState: LinkState
    public var calendarID: String
    public var isReadOnly: Bool
    public var areaIDs: Set<MaatID>
    public var isWorkBlock: Bool
    public var isDeadline: Bool
    public var parent: PlanItemID?
    public var children: [PlanItemID]
    public var checklist: [PlanItemID]
    public var blocks: [PlanItemID]
    public var deadline: PlanItemID?
    public var deadlineMembers: [PlanItemID]
    public var blockers: [Blocker]
    /// `nil` bei Terminen.
    public var kanban: KanbanColumn?
    public var earmarks: [DayKey]
    public var progress: ItemProgress?
    public var estimateMinutes: Int?
    public var bookedSeconds: Int
    public var series: SeriesInfo?

    public init(
        id: PlanItemID,
        entity: AppleEntity,
        title: String,
        event: AppleEvent? = nil,
        reminder: AppleReminder? = nil,
        record: ItemRecord? = nil,
        linkState: LinkState,
        calendarID: String,
        isReadOnly: Bool,
        areaIDs: Set<MaatID>,
        isWorkBlock: Bool,
        isDeadline: Bool,
        parent: PlanItemID? = nil,
        children: [PlanItemID],
        checklist: [PlanItemID],
        blocks: [PlanItemID],
        deadline: PlanItemID? = nil,
        deadlineMembers: [PlanItemID],
        blockers: [Blocker],
        kanban: KanbanColumn? = nil,
        earmarks: [DayKey],
        progress: ItemProgress? = nil,
        estimateMinutes: Int? = nil,
        bookedSeconds: Int,
        series: SeriesInfo? = nil
    ) {
        self.id = id
        self.entity = entity
        self.title = title
        self.event = event
        self.reminder = reminder
        self.record = record
        self.linkState = linkState
        self.calendarID = calendarID
        self.isReadOnly = isReadOnly
        self.areaIDs = areaIDs
        self.isWorkBlock = isWorkBlock
        self.isDeadline = isDeadline
        self.parent = parent
        self.children = children
        self.checklist = checklist
        self.blocks = blocks
        self.deadline = deadline
        self.deadlineMembers = deadlineMembers
        self.blockers = blockers
        self.kanban = kanban
        self.earmarks = earmarks
        self.progress = progress
        self.estimateMinutes = estimateMinutes
        self.bookedSeconds = bookedSeconds
        self.series = series
    }
}

public enum PlanningIssue: Sendable, Equatable {
    case accessMissing(AppleEntity)
    case sourceUnavailable(calendarID: String)
    case ambiguousLink(MaatID)
    case loadFailed(String)
}

public struct PlanningSnapshot: Sendable, Equatable {
    public var generatedAt: Date
    public var window: DateInterval
    public var access: [AppleEntity: AccessState]
    public var calendars: [AppleCalendar]
    public var fixedCalendarIDs: Set<String>
    public var areas: [Area]
    public var areaSources: [AreaSource]
    /// Aktive Planung; gelöschte Einträge stehen in `history`.
    public var items: [PlanItem]
    public var history: [PlanItem]
    public var issues: [PlanningIssue]
    /// Apples Standardziel je Art (`.event`: Kalender für neue Termine, `.reminder`: Liste für neue
    /// Erinnerungen), bei jedem Laden für Arten mit Zugriff erfragt; fehlt, wenn Apple keinen nennt
    /// oder die Abfrage scheitert.
    public var defaultCalendarIDs: [AppleEntity: String]

    public init(
        generatedAt: Date,
        window: DateInterval,
        access: [AppleEntity: AccessState],
        calendars: [AppleCalendar],
        fixedCalendarIDs: Set<String>,
        areas: [Area],
        areaSources: [AreaSource],
        items: [PlanItem],
        history: [PlanItem],
        issues: [PlanningIssue],
        defaultCalendarIDs: [AppleEntity: String] = [:]
    ) {
        self.generatedAt = generatedAt
        self.window = window
        self.access = access
        self.calendars = calendars
        self.fixedCalendarIDs = fixedCalendarIDs
        self.areas = areas
        self.areaSources = areaSources
        self.items = items
        self.history = history
        self.issues = issues
        self.defaultCalendarIDs = defaultCalendarIDs
    }

    /// Leerer Stand: Zeitpunkt 1970-01-01, leeres Fenster, kein Zugriffsstand, keine Einträge.
    public static let empty = PlanningSnapshot(
        generatedAt: Date(timeIntervalSince1970: 0),
        window: DateInterval(start: Date(timeIntervalSince1970: 0), duration: 0),
        access: [:],
        calendars: [],
        fixedCalendarIDs: [],
        areas: [],
        areaSources: [],
        items: [],
        history: [],
        issues: []
    )
}

public struct DayPlan: Sendable, Equatable {
    public var day: DayKey
    public var timed: [PlanItem]
    public var allDay: [PlanItem]
    public var due: [PlanItem]
    public var earmarked: [PlanItem]
    public var overdue: [PlanItem]

    public init(
        day: DayKey,
        timed: [PlanItem],
        allDay: [PlanItem],
        due: [PlanItem],
        earmarked: [PlanItem],
        overdue: [PlanItem]
    ) {
        self.day = day
        self.timed = timed
        self.allDay = allDay
        self.due = due
        self.earmarked = earmarked
        self.overdue = overdue
    }
}

public struct WeekPlan: Sendable, Equatable {
    public var days: [DayPlan]
    public var deadlines: [PlanItem]

    public init(days: [DayPlan], deadlines: [PlanItem]) {
        self.days = days
        self.deadlines = deadlines
    }
}

public struct KanbanBoard: Sendable, Equatable {
    public var open: [PlanItem]
    public var inProgress: [PlanItem]
    public var blocked: [PlanItem]
    public var done: [PlanItem]

    public init(open: [PlanItem], inProgress: [PlanItem], blocked: [PlanItem], done: [PlanItem]) {
        self.open = open
        self.inProgress = inProgress
        self.blocked = blocked
        self.done = done
    }
}

public struct AreaOverview: Sendable, Equatable {
    public var areaIDs: Set<MaatID>
    public var events: [PlanItem]
    public var tasks: [PlanItem]
    public var deadlines: [PlanItem]
    public var openTaskCount: Int
    public var bookedSeconds: Int
    public var history: [PlanItem]

    public init(
        areaIDs: Set<MaatID>,
        events: [PlanItem],
        tasks: [PlanItem],
        deadlines: [PlanItem],
        openTaskCount: Int,
        bookedSeconds: Int,
        history: [PlanItem]
    ) {
        self.areaIDs = areaIDs
        self.events = events
        self.tasks = tasks
        self.deadlines = deadlines
        self.openTaskCount = openTaskCount
        self.bookedSeconds = bookedSeconds
        self.history = history
    }
}
