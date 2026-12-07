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

/// Modellanbieter mit vorgegebenen Zügen: je `stream`-Aufruf ein Zug (Ereignisse in Reihenfolge,
/// danach optional der Fehler); erschöpft: `invalidResponse`. Jede Anfrage wird aufgezeichnet.
public final class ScriptedModelProvider: ModelProvider, @unchecked Sendable {
    private let models: [ModelInfo]
    private let turns: [ScriptedTurn]

    private let lock = NSLock()
    private var nextTurn = 0
    private var recorded: [ModelRequest] = []

    public init(models: [ModelInfo], turns: [ScriptedTurn]) {
        self.models = models
        self.turns = turns
    }

    /// Alle bisherigen Anfragen in Reihenfolge, auch die nach Erschöpfung.
    public func requests() -> [ModelRequest] {
        lock.withLock { recorded }
    }

    public func listModels() async throws -> [ModelInfo] {
        models
    }

    /// Der Zug wird beim Aufruf gewählt; der Strom enthält alle Ereignisse gepuffert.
    public func stream(_ request: ModelRequest) -> AsyncThrowingStream<ModelEvent, any Error> {
        let turn: ScriptedTurn? = lock.withLock {
            recorded.append(request)
            guard nextTurn < turns.count else { return nil }
            let turn = turns[nextTurn]
            nextTurn += 1
            return turn
        }
        let (stream, continuation) = AsyncThrowingStream<ModelEvent, any Error>.makeStream(bufferingPolicy: .unbounded)
        guard let turn else {
            continuation.finish(throwing: ModelProviderError.invalidResponse("Keine weiteren Züge im Skript."))
            return stream
        }
        for event in turn.events {
            continuation.yield(event)
        }
        if let error = turn.error {
            continuation.finish(throwing: error)
        } else {
            continuation.finish()
        }
        return stream
    }
}

/// Fabrik, die stets den vorgegebenen `ScriptedModelProvider` liefert und Konfiguration und
/// Geheimnis jedes Aufrufs aufzeichnet.
public final class ScriptedProviderFactory: ModelProviderFactory, @unchecked Sendable {
    private let provider: ScriptedModelProvider

    private let lock = NSLock()
    private var configs: [ProviderConfig] = []
    private var secrets: [String?] = []

    public init(provider: ScriptedModelProvider) {
        self.provider = provider
    }

    public func received() -> [ProviderConfig] {
        lock.withLock { configs }
    }

    public func receivedSecrets() -> [String?] {
        lock.withLock { secrets }
    }

    public func make(_ config: ProviderConfig, secret: String?) throws -> any ModelProvider {
        lock.withLock {
            configs.append(config)
            secrets.append(secret)
        }
        return provider
    }
}
