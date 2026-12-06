import Foundation
import MaatCore

/// In-Memory-Welt für den Demo-Modus (L5): keine echten Adapter, nur synthetische Daten.
/// Stub (WP_0001): `seed()` tut nichts. Umsetzung WP_0002.
public struct DemoWorld: Sendable {
    public let apple: InMemoryAppleData
    public let store: InMemoryMaatStore
    public let credentials: InMemoryCredentialStore
    public let providerFactory: ScriptedProviderFactory

    private let clock: any MaatClock
    private let ids: any IDGenerating

    /// Leer.
    public init(clock: any MaatClock, ids: any IDGenerating) {
        self.clock = clock
        self.ids = ids
        self.apple = InMemoryAppleData(clock: clock)
        self.store = InMemoryMaatStore(deviceID: "demo", clock: clock)
        self.credentials = InMemoryCredentialStore()
        self.providerFactory = ScriptedProviderFactory(provider: ScriptedModelProvider(models: [], turns: []))
    }

    /// Synthetischer Bestand relativ zu «heute».
    public func seed() async throws {}
}
