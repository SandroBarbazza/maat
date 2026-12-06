import Foundation
import MaatCore

/// Ein vorgegebener Zug eines Modells.
public struct ScriptedTurn: Sendable {
    public var events: [ModelEvent]
    public var error: ModelProviderError?

    public init(events: [ModelEvent], error: ModelProviderError? = nil) {
        self.events = events
        self.error = error
    }
}

/// Modellanbieter mit vorgegebenen Zügen: je `stream`-Aufruf ein Zug; erschöpft: `invalidResponse`.
/// Stub (WP_0001): `listModels()` und `requests()` liefern `[]`, `stream` endet mit
/// `MaatError.notImplemented`. Umsetzung WP_0002.
public final class ScriptedModelProvider: ModelProvider, @unchecked Sendable {
    private let models: [ModelInfo]
    private let turns: [ScriptedTurn]

    public init(models: [ModelInfo], turns: [ScriptedTurn]) {
        self.models = models
        self.turns = turns
    }

    public func requests() -> [ModelRequest] {
        []
    }

    public func listModels() async throws -> [ModelInfo] {
        []
    }

    public func stream(_ request: ModelRequest) -> AsyncThrowingStream<ModelEvent, any Error> {
        AsyncThrowingStream { continuation in
            continuation.finish(throwing: MaatError.notImplemented("ScriptedModelProvider.stream"))
        }
    }
}

/// Fabrik, die stets den vorgegebenen `ScriptedModelProvider` liefert.
/// Stub (WP_0001): `make` liefert den Anbieter, ohne mitzuschreiben; `received()` und
/// `receivedSecrets()` liefern `[]`. Umsetzung WP_0002.
public final class ScriptedProviderFactory: ModelProviderFactory, @unchecked Sendable {
    private let provider: ScriptedModelProvider

    public init(provider: ScriptedModelProvider) {
        self.provider = provider
    }

    public func received() -> [ProviderConfig] {
        []
    }

    public func receivedSecrets() -> [String?] {
        []
    }

    public func make(_ config: ProviderConfig, secret: String?) throws -> any ModelProvider {
        provider
    }
}
