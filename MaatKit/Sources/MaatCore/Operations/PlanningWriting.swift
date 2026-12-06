import Foundation

public struct TaskDraft: Sendable, Equatable, Codable {
    public var title: String
    public var listID: String?
    public var due: DueDate?
    public var priority: Int
    public var notes: String?
    public var recurrence: TaskRecurrence?
    public var areaID: MaatID?
    public var parent: PlanItemID?
    public var deadline: PlanItemID?
    public var earmark: DayKey?
    public var estimateMinutes: Int?
    public var isDeadline: Bool

    public init(
        title: String,
        listID: String? = nil,
        due: DueDate? = nil,
        priority: Int,
        notes: String? = nil,
        recurrence: TaskRecurrence? = nil,
        areaID: MaatID? = nil,
        parent: PlanItemID? = nil,
        deadline: PlanItemID? = nil,
        earmark: DayKey? = nil,
        estimateMinutes: Int? = nil,
        isDeadline: Bool
    ) {
        self.title = title
        self.listID = listID
        self.due = due
        self.priority = priority
        self.notes = notes
        self.recurrence = recurrence
        self.areaID = areaID
        self.parent = parent
        self.deadline = deadline
        self.earmark = earmark
        self.estimateMinutes = estimateMinutes
        self.isDeadline = isDeadline
    }
}

public struct TaskPatch: Sendable, Equatable, Codable {
    public var title: FieldChange<String>
    public var listID: FieldChange<String>
    public var due: FieldChange<DueDate?>
    public var priority: FieldChange<Int>
    public var notes: FieldChange<String?>
    public var recurrence: FieldChange<TaskRecurrence?>

    /// Alle Felder `.keep`.
    public init() {
        self.title = .keep
        self.listID = .keep
        self.due = .keep
        self.priority = .keep
        self.notes = .keep
        self.recurrence = .keep
    }
}

public struct EventPlanDraft: Sendable, Equatable, Codable {
    public var title: String
    public var calendarID: String?
    public var start: Date
    public var end: Date
    public var isAllDay: Bool
    public var location: String?
    public var notes: String?
    public var recurrence: RecurrenceRule?
    public var areaID: MaatID?
    public var isWorkBlock: Bool
    public var tasks: [PlanItemID]

    public init(
        title: String,
        calendarID: String? = nil,
        start: Date,
        end: Date,
        isAllDay: Bool,
        location: String? = nil,
        notes: String? = nil,
        recurrence: RecurrenceRule? = nil,
        areaID: MaatID? = nil,
        isWorkBlock: Bool,
        tasks: [PlanItemID]
    ) {
        self.title = title
        self.calendarID = calendarID
        self.start = start
        self.end = end
        self.isAllDay = isAllDay
        self.location = location
        self.notes = notes
        self.recurrence = recurrence
        self.areaID = areaID
        self.isWorkBlock = isWorkBlock
        self.tasks = tasks
    }
}

/// Schreibende Fassade der Planung.
///
/// Fehler wie bei `AppleDataPort`, dazu `invalidInput` (leerer Titel, Ende vor Beginn,
/// Zyklus in Hierarchie oder Abhängigkeit). Nach einem `saveFailed` aus Apple bleibt kein
/// halber maat-Zustand zurück.
public protocol PlanningWriting: Sendable {
    func createTask(_ draft: TaskDraft) async throws -> PlanItemID
    func updateTask(_ id: PlanItemID, _ patch: TaskPatch) async throws
    func setCompleted(_ id: PlanItemID, _ completed: Bool) async throws
    func createEvent(_ draft: EventPlanDraft) async throws -> PlanItemID
    func updateEvent(_ id: PlanItemID, _ patch: EventPatch, span: SeriesSpan) async throws
    func delete(_ id: PlanItemID, span: SeriesSpan) async throws
    func saveArea(_ area: Area) async throws
    func removeArea(_ id: MaatID) async throws
    func setSource(calendarID: String, entity: AppleEntity, areaID: MaatID, linked: Bool) async throws
    func setAssignment(_ id: PlanItemID, areaID: MaatID, assigned: Bool) async throws
    func setParent(_ child: PlanItemID, parent: PlanItemID?) async throws
    func setBlockTask(block: PlanItemID, task: PlanItemID, linked: Bool) async throws
    func setWorkBlock(_ id: PlanItemID, _ isWorkBlock: Bool) async throws
    /// Frist: bestehender Eintrag, auch Kalendertermin.
    func setDeadline(task: PlanItemID, deadline: PlanItemID?) async throws
    func markDeadline(_ id: PlanItemID, _ isDeadline: Bool) async throws
    func setDependency(blocked: PlanItemID, prerequisite: PlanItemID, present: Bool) async throws
    func setEarmark(_ id: PlanItemID, day: DayKey, present: Bool) async throws
    func setEstimate(_ id: PlanItemID, totalMinutes: Int?) async throws
    /// Schätzung = Ist + Rest.
    func setRemaining(_ id: PlanItemID, minutes: Int) async throws
    func startManually(_ id: PlanItemID) async throws
    func setCalendarFixed(calendarID: String, _ fixed: Bool) async throws
}
