import Foundation
import MaatCore
import Synchronization

/// Double für `ChatControlling` (C11). Vorgabe entspricht «ohne Modell»: `availability()` liefert
/// `.notConfigured`, `send` endet sofort mit `ModelProviderError.notConfigured`.
///
/// - `sendBehavior = .scripted(updates, finishing:)`: jeder Strom liefert `updates` und endet
///   regulär (`nil`) oder mit dem Fehler.
/// - `sendBehavior = .controlled`: jeder Strom kommt aus `replies` und wird vom Test gesteuert.
/// - Eine Fehlervorgabe für `.send` (`fail(.send, with:)`) beendet den Strom sofort mit diesem Fehler.
/// - `switchModel` liefert `switchModelAnswer`, sonst eine neue `MaatID()`.
final class ChatControllingDouble: ChatControlling, RecordingDouble {
    enum SendBehavior: Sendable {
        case scripted([ChatUpdate], finishing: (any Error)?)
        case controlled
    }

    enum Call: DoubleCall, Equatable {
        case availability
        case conversations
        case messages(MaatID)
        case send(String, conversationID: MaatID?)
        case switchModel(MaatID, to: ModelSelection, carryContext: Bool)

        enum Method: Hashable, Sendable, CaseIterable {
            case availability, conversations, messages, send, switchModel
        }

        var method: Method {
            switch self {
            case .availability: .availability
            case .conversations: .conversations
            case .messages: .messages
            case .send: .send
            case .switchModel: .switchModel
            }
        }
    }

    private struct Answers {
        var availability: ChatAvailability = .notConfigured
        var conversations: [Conversation] = []
        var messages: [MaatID: [ChatMessage]] = [:]
        var sendBehavior: SendBehavior = .scripted([], finishing: ModelProviderError.notConfigured)
        var switchModel: MaatID?
    }

    let core = DoubleCore<Call>()
    /// Quelle der Ströme aus `send` bei `.controlled`.
    let replies = ControllableThrowingStream<ChatUpdate>()
    private let answers = Mutex(Answers())

    init() {}

    var availabilityValue: ChatAvailability {
        get { answers.withLock { $0.availability } }
        set { answers.withLock { $0.availability = newValue } }
    }

    var conversationsValue: [Conversation] {
        get { answers.withLock { $0.conversations } }
        set { answers.withLock { $0.conversations = newValue } }
    }

    /// Nachrichten je Gespräch; fehlt ein Eintrag, liefert `messages(in:)` `[]`.
    var messagesValue: [MaatID: [ChatMessage]] {
        get { answers.withLock { $0.messages } }
        set { answers.withLock { $0.messages = newValue } }
    }

    var sendBehavior: SendBehavior {
        get { answers.withLock { $0.sendBehavior } }
        set { answers.withLock { $0.sendBehavior = newValue } }
    }

    var switchModelAnswer: MaatID? {
        get { answers.withLock { $0.switchModel } }
        set { answers.withLock { $0.switchModel = newValue } }
    }

    /// Alle gesendeten Texte, in Reihenfolge.
    var sentTexts: [String] {
        calls.compactMap { call in
            if case .send(let text, _) = call { return text }
            return nil
        }
    }

    func availability() async -> ChatAvailability {
        await core.pass(.availability)
        return availabilityValue
    }

    func conversations() async throws -> [Conversation] {
        try await core.enter(.conversations)
        return conversationsValue
    }

    func messages(in conversationID: MaatID) async throws -> [ChatMessage] {
        try await core.enter(.messages(conversationID))
        return messagesValue[conversationID] ?? []
    }

    func send(_ text: String, in conversationID: MaatID?) -> AsyncThrowingStream<ChatUpdate, any Error> {
        if let failure = core.enterSync(.send(text, conversationID: conversationID)) {
            return AsyncThrowingStream { $0.finish(throwing: failure) }
        }
        switch sendBehavior {
        case .controlled:
            return replies.makeStream()
        case .scripted(let updates, let ending):
            return AsyncThrowingStream { continuation in
                for update in updates {
                    continuation.yield(update)
                }
                continuation.finish(throwing: ending)
            }
        }
    }

    func switchModel(in conversationID: MaatID, to selection: ModelSelection, carryContext: Bool) async throws -> MaatID {
        try await core.enter(.switchModel(conversationID, to: selection, carryContext: carryContext))
        return switchModelAnswer ?? MaatID()
    }
}

/// Double für `ProviderSettingsManaging` (C11). Zeichnet auf, liefert Vorgaben und ändert sie
/// nicht von selbst (`save`, `remove`, `select` wirken nur über `onCall`). Vorgabe: keine
/// Anbieter, keine Auswahl.
final class ProviderSettingsDouble: ProviderSettingsManaging, RecordingDouble {
    enum Call: DoubleCall, Equatable {
        case configs
        case save(ProviderConfig, secret: String?)
        case remove(MaatID)
        case models(MaatID)
        case selection
        case select(ModelSelection?)

        enum Method: Hashable, Sendable, CaseIterable {
            case configs, save, remove, models, selection, select
        }

        var method: Method {
            switch self {
            case .configs: .configs
            case .save: .save
            case .remove: .remove
            case .models: .models
            case .selection: .selection
            case .select: .select
            }
        }
    }

    private struct Answers {
        var configs: [ProviderConfig] = []
        var models: [MaatID: [ModelInfo]] = [:]
        var selection: ModelSelection?
    }

    let core = DoubleCore<Call>()
    private let answers = Mutex(Answers())

    init() {}

    var configsValue: [ProviderConfig] {
        get { answers.withLock { $0.configs } }
        set { answers.withLock { $0.configs = newValue } }
    }

    /// Modelle je Anbieter; fehlt ein Eintrag, liefert `models(for:)` `[]`.
    var modelsValue: [MaatID: [ModelInfo]] {
        get { answers.withLock { $0.models } }
        set { answers.withLock { $0.models = newValue } }
    }

    var selectionValue: ModelSelection? {
        get { answers.withLock { $0.selection } }
        set { answers.withLock { $0.selection = newValue } }
    }

    func configs() async throws -> [ProviderConfig] {
        try await core.enter(.configs)
        return configsValue
    }

    func save(_ config: ProviderConfig, secret: String?) async throws {
        try await core.enter(.save(config, secret: secret))
    }

    func remove(_ id: MaatID) async throws {
        try await core.enter(.remove(id))
    }

    func models(for id: MaatID) async throws -> [ModelInfo] {
        try await core.enter(.models(id))
        return modelsValue[id] ?? []
    }

    func selection() async throws -> ModelSelection? {
        try await core.enter(.selection)
        return selectionValue
    }

    func select(_ selection: ModelSelection?) async throws {
        try await core.enter(.select(selection))
    }
}

/// Double für `MCPControlling` (C13). Vorgabe: Dienst aus. Zeichnet auf und ändert die
/// Vorgaben nicht von selbst (dafür `onCall`).
final class MCPControllingDouble: MCPControlling, RecordingDouble {
    enum Call: DoubleCall, Equatable {
        case status
        case setEnabled(Bool)
        case setPort(Int)
        case accessToken
        case regenerateToken

        enum Method: Hashable, Sendable, CaseIterable {
            case status, setEnabled, setPort, accessToken, regenerateToken
        }

        var method: Method {
            switch self {
            case .status: .status
            case .setEnabled: .setEnabled
            case .setPort: .setPort
            case .accessToken: .accessToken
            case .regenerateToken: .regenerateToken
            }
        }
    }

    private struct Answers {
        var status: MCPStatus = .disabled
        var token = "mcp-testtoken-1"
        var regeneratedToken = "mcp-testtoken-2"
    }

    let core = DoubleCore<Call>()
    private let answers = Mutex(Answers())

    init() {}

    var statusValue: MCPStatus {
        get { answers.withLock { $0.status } }
        set { answers.withLock { $0.status = newValue } }
    }

    /// Antwort von `accessToken()` (synthetisch).
    var tokenValue: String {
        get { answers.withLock { $0.token } }
        set { answers.withLock { $0.token = newValue } }
    }

    /// Antwort von `regenerateToken()` (synthetisch).
    var regeneratedTokenValue: String {
        get { answers.withLock { $0.regeneratedToken } }
        set { answers.withLock { $0.regeneratedToken = newValue } }
    }

    func status() async -> MCPStatus {
        await core.pass(.status)
        return statusValue
    }

    func setEnabled(_ enabled: Bool) async throws {
        try await core.enter(.setEnabled(enabled))
    }

    func setPort(_ port: Int) async throws {
        try await core.enter(.setPort(port))
    }

    func accessToken() async throws -> String {
        try await core.enter(.accessToken)
        return tokenValue
    }

    func regenerateToken() async throws -> String {
        try await core.enter(.regenerateToken)
        return regeneratedTokenValue
    }
}
