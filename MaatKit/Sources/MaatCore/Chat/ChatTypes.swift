import Foundation

public enum ProviderKind: String, Codable, Sendable, CaseIterable {
    case anthropic
    case openAICompatible
}

public struct ModelSelection: Codable, Sendable, Equatable, Hashable {
    public var providerID: MaatID
    public var modelID: String

    public init(providerID: MaatID, modelID: String) {
        self.providerID = providerID
        self.modelID = modelID
    }
}

public struct ModelInfo: Codable, Sendable, Equatable {
    public var id: String
    public var displayName: String

    public init(id: String, displayName: String) {
        self.id = id
        self.displayName = displayName
    }
}

public enum ChatRole: String, Codable, Sendable {
    case user
    case assistant
    case tool
}

public enum ChatPart: Codable, Sendable, Equatable {
    case text(String)
    case toolCall(ToolCall)
    case toolResult(callID: String, content: JSONValue, isError: Bool, sourceTags: Set<String>)
}

public struct ModelRequest: Sendable, Equatable {
    public var modelID: String
    public var system: String
    public var messages: [ChatMessage]
    public var tools: [ToolSpec]
    public var maxOutputTokens: Int

    public init(modelID: String, system: String, messages: [ChatMessage], tools: [ToolSpec], maxOutputTokens: Int) {
        self.modelID = modelID
        self.system = system
        self.messages = messages
        self.tools = tools
        self.maxOutputTokens = maxOutputTokens
    }
}

public enum StopReason: Sendable, Equatable {
    case endTurn
    case toolUse
    case maxTokens
    case refusal
    case other(String)
}

public enum ModelEvent: Sendable, Equatable {
    case textDelta(String)
    case toolCall(ToolCall)
    case completed(stop: StopReason, opaque: Data?)
}

public enum ModelProviderError: Error, Equatable, Sendable {
    case notConfigured
    case unauthorized
    case unreachable(String)
    case rateLimited
    case badRequest(String)
    case server(Int)
    case invalidResponse(String)
    case cancelled
}

/// Ein Modellanbieter. In Actors ist `stream` `nonisolated`.
public protocol ModelProvider: Sendable {
    func listModels() async throws -> [ModelInfo]
    func stream(_ request: ModelRequest) -> AsyncThrowingStream<ModelEvent, any Error>
}

public protocol ModelProviderFactory: Sendable {
    func make(_ config: ProviderConfig, secret: String?) throws -> any ModelProvider
}

public enum ChatUpdate: Sendable, Equatable {
    case textDelta(String)
    case toolStarted(name: String)
    case proposalCreated(MaatID)
    case finished(conversationID: MaatID)
}

public enum ChatAvailability: Sendable, Equatable {
    case notConfigured
    case ready(ModelSelection)
}

/// Chat-Fassade. In Actors ist `send` `nonisolated`.
public protocol ChatControlling: Sendable {
    func availability() async -> ChatAvailability
    func conversations() async throws -> [Conversation]
    func messages(in conversationID: MaatID) async throws -> [ChatMessage]
    /// Der Strom wirft `ModelProviderError`.
    func send(_ text: String, in conversationID: MaatID?) -> AsyncThrowingStream<ChatUpdate, any Error>
    func switchModel(in conversationID: MaatID, to selection: ModelSelection, carryContext: Bool) async throws -> MaatID
}

public protocol ProviderSettingsManaging: Sendable {
    func configs() async throws -> [ProviderConfig]
    /// Das Geheimnis geht nur in den `CredentialStore`.
    func save(_ config: ProviderConfig, secret: String?) async throws
    func remove(_ id: MaatID) async throws
    /// Dient als Verbindungstest.
    func models(for id: MaatID) async throws -> [ModelInfo]
    func selection() async throws -> ModelSelection?
    func select(_ selection: ModelSelection?) async throws
}
