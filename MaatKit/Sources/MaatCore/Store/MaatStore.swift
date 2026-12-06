import Foundation

public enum RecordKind: String, Codable, Sendable, CaseIterable {
    case area
    case areaSource
    case item
    case areaAssignment
    case blockTask
    case deadlineLink
    case dependency
    case earmark
    case estimate
    case series
    case calendarSetting
    case workSession
    case sessionEvent
    case accessPolicy
    case proposal
    case conversation
    case chatMessage
    case providerConfig
    case appSetting
}

/// Ein maat-Datensatz mit beständiger Identität. Jeder Typ hat eine eindeutige `kind`.
public protocol MaatRecord: Codable, Sendable, Equatable {
    static var kind: RecordKind { get }
    var id: MaatID { get }
}

public enum RecordChange: Sendable {
    case upsert(any MaatRecord)
    case delete(RecordKind, MaatID)
}

/// Ein Eintrag im Änderungsjournal.
public struct ChangeEntry: Codable, Sendable, Equatable {
    public var sequence: Int64
    public var kind: RecordKind
    public var recordID: MaatID
    public var isDelete: Bool
    public var payload: Data?
    public var changedAt: Date
    public var deviceID: String
    public var logicalTime: Int64

    public init(
        sequence: Int64,
        kind: RecordKind,
        recordID: MaatID,
        isDelete: Bool,
        payload: Data? = nil,
        changedAt: Date,
        deviceID: String,
        logicalTime: Int64
    ) {
        self.sequence = sequence
        self.kind = kind
        self.recordID = recordID
        self.isDelete = isDelete
        self.payload = payload
        self.changedAt = changedAt
        self.deviceID = deviceID
        self.logicalTime = logicalTime
    }
}

public protocol MaatStore: Sendable {
    func all<R: MaatRecord>(_ type: R.Type) async throws -> [R]
    func get<R: MaatRecord>(_ type: R.Type, id: MaatID) async throws -> R?
    /// Atomar; je Änderung ein Journaleintrag.
    func apply(_ changes: [RecordChange]) async throws
    func journal(after sequence: Int64) async throws -> [ChangeEntry]
    func changes() async -> AsyncStream<Set<RecordKind>>
    func deviceID() async -> String
}
