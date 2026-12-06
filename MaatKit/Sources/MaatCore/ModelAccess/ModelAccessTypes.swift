import Foundation

public enum ModelAction: String, Codable, Sendable, CaseIterable {
    case readEvents
    case readReminders
    case readFreeBusy
    case readAreas
    case readTime
    case proposeCreate
    case proposeUpdate
    case proposeComplete
    case proposeMove
}

public protocol AccessPolicyManaging: Sendable {
    func policy() async throws -> ModelAccessPolicy
    func setPolicy(_ policy: ModelAccessPolicy) async throws
}

public enum ToolOrigin: Sendable, Equatable, Codable {
    case chat(ModelSelection)
    case mcp(clientName: String)
}

public struct ToolSpec: Sendable, Equatable, Codable {
    public var name: String
    public var description: String
    public var inputSchema: JSONValue
    public var isWrite: Bool
    /// Mindestens eine dieser Freigaben; leer = immer verfügbar.
    public var requires: Set<ModelAction>

    public init(name: String, description: String, inputSchema: JSONValue, isWrite: Bool, requires: Set<ModelAction>) {
        self.name = name
        self.description = description
        self.inputSchema = inputSchema
        self.isWrite = isWrite
        self.requires = requires
    }
}

public struct ToolCall: Sendable, Equatable, Codable {
    public var id: String
    public var name: String
    public var arguments: JSONValue

    public init(id: String, name: String, arguments: JSONValue) {
        self.id = id
        self.name = name
        self.arguments = arguments
    }
}

public struct ToolOutcome: Sendable, Equatable {
    public var content: JSONValue
    public var isError: Bool
    public var sourceTags: Set<String>
    public var proposalID: MaatID?

    public init(content: JSONValue, isError: Bool, sourceTags: Set<String>, proposalID: MaatID? = nil) {
        self.content = content
        self.isError = isError
        self.sourceTags = sourceTags
        self.proposalID = proposalID
    }
}

public protocol ModelToolHandling: Sendable {
    /// Nur freigegebene Werkzeuge.
    func tools() async -> [ToolSpec]
    func call(_ call: ToolCall, origin: ToolOrigin) async -> ToolOutcome
}

public enum ReadPurpose: Sendable, Equatable {
    case deadlines(day: DayKey)
    case freeSlots(interval: DateInterval, minMinutes: Int)
    case agenda(from: DayKey, to: DayKey)
    case tasks(areaID: MaatID?, column: KanbanColumn?, dueBefore: DayKey?)
    case areas
    case timeReport(interval: DateInterval, areaID: MaatID?)
}

public struct ScopedResult: Sendable, Equatable {
    public var content: JSONValue
    public var sourceTags: Set<String>

    public init(content: JSONValue, sourceTags: Set<String>) {
        self.content = content
        self.sourceTags = sourceTags
    }
}
