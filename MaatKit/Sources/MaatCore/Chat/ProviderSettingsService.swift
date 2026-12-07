import Foundation

/// Anbieter-Einstellungen und Modellwahl (C11).
///
/// - Konfigurationen sind `ProviderConfig`-Datensätze; `credentialAccount` setzt der Dienst auf
///   `provider.<id>`. Das Geheimnis liegt nur im `CredentialStore`, nie in einem Datensatz, einem
///   Fehler oder einer Ausgabe.
/// - Die Auswahl ist eine `AppSetting` und übersteht einen Neustart.
public actor ProviderSettingsService: ProviderSettingsManaging {
    private let store: any MaatStore
    private let credentials: any CredentialStore
    private let factory: any ModelProviderFactory
    private let ids: any IDGenerating

    static let selectionKey = "model.selection"
    /// Feste ID der Auswahl (6D616174-0000-4000-8000-000000000101).
    static let selectionID = MaatID(UUID(uuid: (
        0x6D, 0x61, 0x61, 0x74, 0x00, 0x00, 0x40, 0x00,
        0x80, 0x00, 0x00, 0x00, 0x00, 0x00, 0x01, 0x01
    )))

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

    /// Einziger Ablageort des Geheimnisses; ein gespeichertes `credentialAccount` wird zum Lesen,
    /// Schreiben und Löschen nie verwendet.
    static func account(for id: MaatID) -> String {
        "provider." + id.description
    }

    public func configs() async throws -> [ProviderConfig] {
        try await store.all(ProviderConfig.self).sorted { lhs, rhs in
            if lhs.name != rhs.name { return lhs.name < rhs.name }
            return lhs.id.description < rhs.id.description
        }
    }

    /// Ohne Geheimnis bleibt ein gespeichertes Geheimnis unverändert; ein leeres entfernt es.
    public func save(_ config: ProviderConfig, secret: String?) async throws {
        var record = config
        let account = Self.account(for: config.id)
        record.credentialAccount = account
        if let secret {
            if secret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                try await credentials.removeSecret(for: account)
            } else {
                try await credentials.setSecret(secret, for: account)
            }
        }
        try await store.apply([.upsert(record)])
    }

    public func remove(_ id: MaatID) async throws {
        guard try await store.get(ProviderConfig.self, id: id) != nil else {
            throw MaatError.notFound("Anbieter nicht gefunden")
        }
        try await credentials.removeSecret(for: Self.account(for: id))
        var changes: [RecordChange] = [.delete(.providerConfig, id)]
        if let selected = try await storedSelection(), selected.selection.providerID == id {
            changes.append(.delete(.appSetting, selected.recordID))
        }
        try await store.apply(changes)
    }

    /// Fehler als `ModelProviderError`.
    public func models(for id: MaatID) async throws -> [ModelInfo] {
        let provider = try await provider(for: id)
        do {
            return try await provider.listModels()
        } catch let error as ModelProviderError {
            throw error
        } catch is CancellationError {
            throw ModelProviderError.cancelled
        } catch {
            throw ModelProviderError.invalidResponse("Die Modellliste ist nicht verfügbar.")
        }
    }

    public func selection() async throws -> ModelSelection? {
        try await storedSelection()?.selection
    }

    /// Eine unbekannte Anbieter-ID wirft `notFound` und lässt die Auswahl unverändert.
    public func select(_ selection: ModelSelection?) async throws {
        guard let selection else {
            if let stored = try await storedSelection() {
                try await store.apply([.delete(.appSetting, stored.recordID)])
            }
            return
        }
        guard try await store.get(ProviderConfig.self, id: selection.providerID) != nil else {
            throw MaatError.notFound("Anbieter nicht gefunden")
        }
        let data = try JSONEncoder().encode(selection)
        let recordID = try await storedSelection()?.recordID ?? Self.selectionID
        let setting = AppSetting(id: recordID, key: Self.selectionKey, value: String(decoding: data, as: UTF8.self))
        try await store.apply([.upsert(setting)])
    }

    // MARK: Für den Chat

    /// Konfiguration und Anbieter zur Auswahl; ohne Konfiguration `notConfigured`.
    func provider(for id: MaatID) async throws -> any ModelProvider {
        let config: ProviderConfig?
        do {
            config = try await store.get(ProviderConfig.self, id: id)
        } catch {
            throw ModelProviderError.notConfigured
        }
        guard let config else {
            throw ModelProviderError.notConfigured
        }
        let secret: String?
        do {
            secret = try await credentials.secret(for: Self.account(for: config.id))
        } catch {
            throw ModelProviderError.notConfigured
        }
        do {
            return try factory.make(config, secret: secret)
        } catch let error as ModelProviderError {
            throw error
        } catch {
            throw ModelProviderError.notConfigured
        }
    }

    private func storedSelection() async throws -> (selection: ModelSelection, recordID: MaatID)? {
        let settings = try await store.all(AppSetting.self).filter { $0.key == Self.selectionKey }
        guard let setting = settings.first(where: { $0.id == Self.selectionID }) ?? settings.first else {
            return nil
        }
        guard let selection = try? JSONDecoder().decode(ModelSelection.self, from: Data(setting.value.utf8)) else {
            return nil
        }
        return (selection, setting.id)
    }
}
