import Foundation

public enum ProposalStatus: String, Codable, Sendable {
    case pending
    case confirmed
    case partiallyConfirmed
    case cancelled
}

public enum ActionPayload: Sendable, Equatable, Codable {
    case createTask(TaskDraft)
    case createEvent(EventPlanDraft)
    case updateTask(TaskPatch)
    case updateEvent(EventPatch)
    case complete(Bool)
    case move(ProposedMove)
}

public struct ItemValues: Sendable, Equatable, Codable {
    public var title: String
    public var calendarID: String
    public var start: Date?
    public var end: Date?
    public var due: DueDate?
    public var notes: String?
    public var isCompleted: Bool?

    public init(
        title: String,
        calendarID: String,
        start: Date? = nil,
        end: Date? = nil,
        due: DueDate? = nil,
        notes: String? = nil,
        isCompleted: Bool? = nil
    ) {
        self.title = title
        self.calendarID = calendarID
        self.start = start
        self.end = end
        self.due = due
        self.notes = notes
        self.isCompleted = isCompleted
    }
}

public enum ActionOutcome: Sendable, Equatable, Codable {
    case executed(PlanItemID?)
    case failed(String)
    case skipped
}

public struct ProposedAction: Sendable, Equatable, Codable, Identifiable {
    public var id: MaatID
    public var target: PlanItemID?
    public var original: ItemValues?
    public var payload: ActionPayload
    public var span: SeriesSpan?
    public var outcome: ActionOutcome?
    public var executedAt: Date?

    public init(
        id: MaatID,
        target: PlanItemID? = nil,
        original: ItemValues? = nil,
        payload: ActionPayload,
        span: SeriesSpan? = nil,
        outcome: ActionOutcome? = nil,
        executedAt: Date? = nil
    ) {
        self.id = id
        self.target = target
        self.original = original
        self.payload = payload
        self.span = span
        self.outcome = outcome
        self.executedAt = executedAt
    }
}

public struct ActionReview: Sendable, Equatable {
    public var actionID: MaatID
    public var current: ItemValues?
    public var isStale: Bool
    public var conflicts: [Conflict]
    public var isExecutable: Bool

    public init(actionID: MaatID, current: ItemValues? = nil, isStale: Bool, conflicts: [Conflict], isExecutable: Bool) {
        self.actionID = actionID
        self.current = current
        self.isStale = isStale
        self.conflicts = conflicts
        self.isExecutable = isExecutable
    }
}

public struct ProposalReview: Sendable, Equatable {
    public var proposal: Proposal
    public var actions: [ActionReview]
    public var reviewToken: String

    public init(proposal: Proposal, actions: [ActionReview], reviewToken: String) {
        self.proposal = proposal
        self.actions = actions
        self.reviewToken = reviewToken
    }
}

/// Nachweis einer Bestätigung durch den Nutzer in der Oberfläche (L26).
/// Erzeugbar nur mit `@_spi(UserInterface) import MaatCore`; nur `MaatUI` importiert diese SPI.
public struct UserConfirmation: Sendable {
    @_spi(UserInterface) public init() {}
}

public protocol ProposalReviewing: Sendable {
    func pending() async throws -> [Proposal]
    func updates() async -> AsyncStream<[Proposal]>
    func review(_ id: MaatID) async throws -> ProposalReview
    func confirm(
        _ id: MaatID,
        selected: Set<MaatID>,
        replacing: [MaatID: ActionPayload],
        reviewToken: String,
        by confirmation: UserConfirmation
    ) async throws -> Proposal
    func cancel(_ id: MaatID, by confirmation: UserConfirmation) async throws
}
