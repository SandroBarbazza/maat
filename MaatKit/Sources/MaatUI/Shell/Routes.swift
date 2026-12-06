import Foundation
import MaatCore

public enum AppRoute: Hashable, Sendable {
    case today
    case week
    case kanban
    case area(MaatID)
    case settings
}

public struct NewTaskSeed: Equatable, Sendable {
    public var areaID: MaatID?
    public var parent: PlanItemID?
    public var due: DueDate?
    public var earmark: DayKey?

    public init(areaID: MaatID? = nil, parent: PlanItemID? = nil, due: DueDate? = nil, earmark: DayKey? = nil) {
        self.areaID = areaID
        self.parent = parent
        self.due = due
        self.earmark = earmark
    }
}

/// Zeiten nur, wenn der Nutzer sie gewählt hat.
public struct NewEventSeed: Equatable, Sendable {
    public var start: Date?
    public var end: Date?
    public var areaID: MaatID?
    public var isWorkBlock: Bool
    public var tasks: [PlanItemID]

    public init(start: Date? = nil, end: Date? = nil, areaID: MaatID? = nil, isWorkBlock: Bool, tasks: [PlanItemID]) {
        self.start = start
        self.end = end
        self.areaID = areaID
        self.isWorkBlock = isWorkBlock
        self.tasks = tasks
    }
}

public enum EditorRequest: Equatable, Sendable {
    case newTask(NewTaskSeed)
    case newEvent(NewEventSeed)
    case edit(PlanItemID)
    case proposal(proposalID: MaatID, actionID: MaatID)
}

public enum SheetRequest: Equatable, Sendable, Identifiable {
    case editor(EditorRequest)
    case reschedule(MoveRequest)
    case plan(ReschedulePlan)
    case proposal(MaatID)

    /// Aus dem Inhalt abgeleitet: gleiche Anfragen haben dieselbe ID.
    public var id: String {
        String(describing: self)
    }
}
