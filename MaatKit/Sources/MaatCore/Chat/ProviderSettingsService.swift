import Foundation

/// Anbieter-Einstellungen und Modellwahl.
/// Stub (WP_0001): `configs()` liefert `[]`, `selection()` `nil`; alles Übrige wirft
/// `MaatError.notImplemented`. Umsetzung WP_0016.
public actor ProviderSettingsService: ProviderSettingsManaging {
    private let store: any MaatStore
    private let credentials: any CredentialStore
    private let factory: any ModelProviderFactory
    private let ids: any IDGenerating

    public init(
        store: any MaatStore,
        credentials: any CredentialStore,
        factory: any ModelProviderFactory,
        ids: any IDGenerating
    ) {
        self.store = store
        self.credentials = credentials
        self.factory = factory
        self.ids = ids
    }

    public func configs() async throws -> [ProviderConfig] {
        []
    }

    public func save(_ config: ProviderConfig, secret: String?) async throws {
        throw MaatError.notImplemented("ProviderSettingsService.save")
    }

    public func remove(_ id: MaatID) async throws {
        throw MaatError.notImplemented("ProviderSettingsService.remove")
    }

    public func models(for id: MaatID) async throws -> [ModelInfo] {
        throw MaatError.notImplemented("ProviderSettingsService.models")
    }

    public func selection() async throws -> ModelSelection? {
        nil
    }

    public func select(_ selection: ModelSelection?) async throws {
        throw MaatError.notImplemented("ProviderSettingsService.select")
    }
}
