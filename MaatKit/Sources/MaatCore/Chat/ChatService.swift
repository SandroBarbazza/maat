import Foundation

/// Eingebauter Chat.
/// Stub (WP_0001): `availability()` liefert `.notConfigured`, `conversations()` und `messages`
/// `[]`, `send` einen Strom, der `ModelProviderError.notConfigured` wirft; `switchModel` wirft
/// `MaatError.notImplemented`. Umsetzung WP_0016.
public actor ChatService: ChatControlling {
    private let store: any MaatStore
    private let settings: ProviderSettingsService
    private let credentials: any CredentialStore
    private let factory: any ModelProviderFactory
    private let tools: any ModelToolHandling
    private let policy: any AccessPolicyManaging
    private let clock: any MaatClock
    private let ids: any IDGenerating

    public init(
        store: any MaatStore,
        settings: ProviderSettingsService,
        credentials: any CredentialStore,
        factory: any ModelProviderFactory,
        tools: any ModelToolHandling,
        policy: any AccessPolicyManaging,
        clock: any MaatClock,
        ids: any IDGenerating
    ) {
        self.store = store
        self.settings = settings
        self.credentials = credentials
        self.factory = factory
        self.tools = tools
        self.policy = policy
        self.clock = clock
        self.ids = ids
    }

    public func availability() async -> ChatAvailability {
        .notConfigured
    }

    public func conversations() async throws -> [Conversation] {
        []
    }

    public func messages(in conversationID: MaatID) async throws -> [ChatMessage] {
        []
    }

    nonisolated public func send(_ text: String, in conversationID: MaatID?) -> AsyncThrowingStream<ChatUpdate, any Error> {
        AsyncThrowingStream { continuation in
            continuation.finish(throwing: ModelProviderError.notConfigured)
        }
    }

    public func switchModel(in conversationID: MaatID, to selection: ModelSelection, carryContext: Bool) async throws -> MaatID {
        throw MaatError.notImplemented("ChatService.switchModel")
    }
}
