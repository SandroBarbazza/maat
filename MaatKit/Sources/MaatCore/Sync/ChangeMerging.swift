import Foundation

public struct MergeReport: Sendable, Equatable {
    public var applied: Int
    public var skipped: Int
    public var conflicts: Int

    public init(applied: Int, skipped: Int, conflicts: Int) {
        self.applied = applied
        self.skipped = skipped
        self.conflicts = conflicts
    }
}

/// Transportunabhängige Zusammenführung fremder Journaleinträge (L33).
public protocol ChangeMerging: Sendable {
    func merge(_ remote: [ChangeEntry]) async throws -> MergeReport
}
