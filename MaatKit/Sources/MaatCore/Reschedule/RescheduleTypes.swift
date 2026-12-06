import Foundation

public struct BlockMove: Sendable, Equatable, Codable {
    public var item: PlanItemID
    public var newStart: Date
    public var newEnd: Date?

    public init(item: PlanItemID, newStart: Date, newEnd: Date? = nil) {
        self.item = item
        self.newStart = newStart
        self.newEnd = newEnd
    }
}

public struct MoveRequest: Sendable, Equatable, Codable {
    public var moves: [BlockMove]

    public init(moves: [BlockMove]) {
        self.moves = moves
    }
}

public enum MoveCause: Sendable, Equatable, Codable {
    case requested
    case displaced(byTitle: String)
}

public enum MoveWarning: Sendable, Equatable, Codable {
    case tightTransition(neighborTitle: String, gapMinutes: Int)
    case afterDeadline(title: String, due: Date)
    case beforePrerequisite(title: String)
    case outsideDayWindow
}

public struct ProposedMove: Sendable, Equatable, Codable, Identifiable {
    public var id: MaatID
    public var item: PlanItemID
    public var title: String
    public var old: DateInterval
    public var new: DateInterval
    public var cause: MoveCause
    public var warnings: [MoveWarning]

    public init(
        id: MaatID,
        item: PlanItemID,
        title: String,
        old: DateInterval,
        new: DateInterval,
        cause: MoveCause,
        warnings: [MoveWarning]
    ) {
        self.id = id
        self.item = item
        self.title = title
        self.old = old
        self.new = new
        self.cause = cause
        self.warnings = warnings
    }
}

public enum Conflict: Sendable, Equatable, Codable {
    case overlap(title: String, interval: DateInterval, isFixed: Bool)
    case deadline(taskTitle: String, due: Date)
    case dependency(blockedTitle: String, prerequisiteTitle: String)
    case readOnly(title: String)
    case noSlot(title: String)
}

public struct ReschedulePlan: Sendable, Equatable, Codable {
    public var request: MoveRequest
    public var changes: [ProposedMove]
    public var conflicts: [Conflict]

    public init(request: MoveRequest, changes: [ProposedMove], conflicts: [Conflict]) {
        self.request = request
        self.changes = changes
        self.conflicts = conflicts
    }
}

public struct PlanningSettings: Sendable, Equatable, Codable {
    public var dayStartMinutes: Int
    public var dayEndMinutes: Int
    public var preferredGapMinutes: Int
    public var gridMinutes: Int
    public var searchDays: Int

    public init(dayStartMinutes: Int, dayEndMinutes: Int, preferredGapMinutes: Int, gridMinutes: Int, searchDays: Int) {
        self.dayStartMinutes = dayStartMinutes
        self.dayEndMinutes = dayEndMinutes
        self.preferredGapMinutes = preferredGapMinutes
        self.gridMinutes = gridMinutes
        self.searchDays = searchDays
    }

    /// Tagesfenster 07:00–22:00, Übergangszeit 10 Minuten, Raster 5 Minuten, Suche 7 Tage (L17).
    public static let standard = PlanningSettings(
        dayStartMinutes: 420,
        dayEndMinutes: 1320,
        preferredGapMinutes: 10,
        gridMinutes: 5,
        searchDays: 7
    )
}

public struct BusyInterval: Sendable, Equatable {
    public var interval: DateInterval
    public var title: String
    public var isFixed: Bool

    public init(interval: DateInterval, title: String, isFixed: Bool) {
        self.interval = interval
        self.title = title
        self.isFixed = isFixed
    }
}

public struct SlotCandidate: Sendable, Equatable {
    public var interval: DateInterval
    public var distanceMinutes: Int
    public var tightNeighbor: String?
    public var gapMinutes: Int?
    public var score: Int

    public init(
        interval: DateInterval,
        distanceMinutes: Int,
        tightNeighbor: String? = nil,
        gapMinutes: Int? = nil,
        score: Int
    ) {
        self.interval = interval
        self.distanceMinutes = distanceMinutes
        self.tightNeighbor = tightNeighbor
        self.gapMinutes = gapMinutes
        self.score = score
    }
}

public struct ApplyResult: Sendable, Equatable {
    public var applied: [MaatID]
    public var failed: [MaatID: MaatError]

    public init(applied: [MaatID], failed: [MaatID: MaatError]) {
        self.applied = applied
        self.failed = failed
    }
}

public protocol Rescheduling: Sendable {
    func plan(_ request: MoveRequest) async throws -> ReschedulePlan
    func apply(_ plan: ReschedulePlan, selected: Set<MaatID>) async throws -> ApplyResult
}
