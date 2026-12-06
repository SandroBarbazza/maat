import Foundation

public enum TimerTarget: Sendable, Equatable, Codable {
    case task(PlanItemID)
    case block(PlanItemID, activeTask: PlanItemID?)
}

public struct TimerState: Sendable, Equatable {
    public enum Phase: String, Sendable {
        case idle
        case running
        case paused
    }

    public var phase: Phase
    public var sessionID: MaatID?
    public var block: PlanItemID?
    public var activeTask: PlanItemID?
    public var startedAt: Date?
    public var workedSeconds: Int
    public var asOf: Date
    public var plannedMinutes: Int?
    public var blockEnd: Date?
    public var isOverrun: Bool

    public init(
        phase: Phase,
        sessionID: MaatID? = nil,
        block: PlanItemID? = nil,
        activeTask: PlanItemID? = nil,
        startedAt: Date? = nil,
        workedSeconds: Int,
        asOf: Date,
        plannedMinutes: Int? = nil,
        blockEnd: Date? = nil,
        isOverrun: Bool
    ) {
        self.phase = phase
        self.sessionID = sessionID
        self.block = block
        self.activeTask = activeTask
        self.startedAt = startedAt
        self.workedSeconds = workedSeconds
        self.asOf = asOf
        self.plannedMinutes = plannedMinutes
        self.blockEnd = blockEnd
        self.isOverrun = isOverrun
    }

    /// Kein laufender Timer zum Zeitpunkt `asOf`.
    public static func idle(asOf: Date) -> TimerState {
        TimerState(phase: .idle, workedSeconds: 0, asOf: asOf, isOverrun: false)
    }
}

public enum ExtensionOutcome: Sendable, Equatable {
    case extended(until: Date)
    case needsReschedule(ReschedulePlan)
}

public protocol TimerControlling: Sendable {
    func state() async -> TimerState
    /// Nur Zustandswechsel; die Sekundenanzeige rechnet lokal.
    func updates() async -> AsyncStream<TimerState>
    func start(_ target: TimerTarget, plannedMinutes: Int?) async throws
    func pause() async throws
    func resume() async throws
    func stop() async throws
    func switchTask(_ task: PlanItemID?) async throws
    func extendBlock(until end: Date) async throws -> ExtensionOutcome
}

public struct WorkSegment: Sendable, Equatable {
    public var sessionID: MaatID
    public var taskItemID: MaatID?
    public var start: Date
    public var end: Date

    public init(sessionID: MaatID, taskItemID: MaatID? = nil, start: Date, end: Date) {
        self.sessionID = sessionID
        self.taskItemID = taskItemID
        self.start = start
        self.end = end
    }
}

public struct BlockTime: Sendable, Equatable {
    public var totalSeconds: Int
    public var unassignedSeconds: Int

    public init(totalSeconds: Int, unassignedSeconds: Int) {
        self.totalSeconds = totalSeconds
        self.unassignedSeconds = unassignedSeconds
    }
}

public struct TimeQuery: Sendable, Equatable {
    public var interval: DateInterval?
    public var areaIDs: Set<MaatID>?

    public init(interval: DateInterval? = nil, areaIDs: Set<MaatID>? = nil) {
        self.interval = interval
        self.areaIDs = areaIDs
    }
}

public struct TimeReport: Sendable, Equatable {
    public var perTask: [MaatID: Int]
    public var perBlock: [MaatID: BlockTime]
    public var perArea: [MaatID: Int]
    public var combinedSeconds: Int

    public init(perTask: [MaatID: Int], perBlock: [MaatID: BlockTime], perArea: [MaatID: Int], combinedSeconds: Int) {
        self.perTask = perTask
        self.perBlock = perBlock
        self.perArea = perArea
        self.combinedSeconds = combinedSeconds
    }
}

public protocol TimeReporting: Sendable {
    func report(_ query: TimeQuery) async throws -> TimeReport
}
