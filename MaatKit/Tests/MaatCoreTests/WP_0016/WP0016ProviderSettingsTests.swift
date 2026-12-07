import Foundation
import Testing
import MaatCore
import MaatFakes

/// v1/WP_0016 — `ProviderSettingsService`: Geheimnisse nur im `CredentialStore` (Fälle 37, 38; C4, C11).
@Suite("WP_0016 Anbieter-Einstellungen")
struct WP0016ProviderSettingsTests {
    private typealias F = WP0016Fixture
    private typealias CW = WP0016ChatWorld

    private func account(_ id: MaatID) -> String {
        "provider.\(id.description)"
    }

    /// Alle gespeicherten Bytes (Journal-Nutzlasten und Datensätze) als Text.
    private func storedText(_ world: CW) async throws -> String {
        var text = ""
        for entry in try await world.store.journal(after: 0) {
            if let payload = entry.payload {
                text += String(decoding: payload, as: UTF8.self)
            }
        }
        let encoder = JSONEncoder()
        for config in try await world.store.all(ProviderConfig.self) {
            text += String(decoding: try encoder.encode(config), as: UTF8.self)
        }
        for setting in try await world.store.all(AppSetting.self) {
            text += String(decoding: try encoder.encode(setting), as: UTF8.self)
        }
        return text
    }

    @Test("save: Geheimnis nur im CredentialStore unter provider.<id>; kein Datensatz und kein Journaleintrag enthält es")
    func saveKeepsSecretInCredentialStore() async throws {
        let world = await CW(turns: [])
        let config = try world.config()
        try await world.settings.save(config, secret: CW.secret)

        #expect(await world.credentials.accounts() == [account(config.id)])
        #expect(try await world.credentials.secret(for: account(config.id)) == CW.secret)
        let configs = try await world.settings.configs()
        #expect(configs.count == 1)
        let stored = try #require(configs.first)
        #expect(stored.id == config.id)
        #expect(stored.kind == config.kind)
        #expect(stored.name == config.name)
        #expect(stored.baseURL == config.baseURL)
        #expect(stored.defaultModelID == config.defaultModelID)
        #expect(stored.credentialAccount == account(config.id))
        #expect(try await world.store.all(ProviderConfig.self).count == 1)

        let text = try await storedText(world)
        #expect(!text.isEmpty)
        #expect(!text.contains(CW.secret))
    }

    @Test("save erneut: Geheimnis ersetzt, weiterhin eine Konfiguration und ein Konto")
    func saveReplacesSecret() async throws {
        let world = await CW(turns: [])
        let config = try world.config()
        try await world.settings.save(config, secret: CW.secret)
        var renamed = config
        renamed.name = "WP16 Anbieter neu"
        try await world.settings.save(renamed, secret: "wp16-synthetisches-geheimnis-1111")

        #expect(try await world.settings.configs().map(\.name) == ["WP16 Anbieter neu"])
        #expect(await world.credentials.accounts() == [account(config.id)])
        #expect(try await world.credentials.secret(for: account(config.id)) == "wp16-synthetisches-geheimnis-1111")
        let text = try await storedText(world)
        #expect(!text.contains("wp16-synthetisches-geheimnis-1111"))
        #expect(!text.contains(CW.secret))
    }

    @Test("remove löscht Konfiguration und Geheimnis")
    func removeDeletesSecret() async throws {
        let world = await CW(turns: [])
        let config = try world.config()
        try await world.settings.save(config, secret: CW.secret)
        try await world.settings.remove(config.id)

        #expect(try await world.settings.configs().isEmpty)
        #expect(try await world.store.all(ProviderConfig.self).isEmpty)
        #expect(await world.credentials.accounts().isEmpty)
        #expect(try await world.credentials.secret(for: account(config.id)) == nil)
    }

    @Test("Auswahl wird gespeichert, übersteht einen neuen Dienst und lässt sich aufheben")
    func selectionPersists() async throws {
        let world = await CW(turns: [])
        try await world.settings.save(try world.config(), secret: CW.secret)
        try await world.settings.select(F.selection)
        #expect(try await world.settings.selection() == F.selection)

        let restarted = ProviderSettingsService(store: world.store, credentials: world.credentials,
                                                factory: world.factory, ids: world.base.ids)
        #expect(try await restarted.selection() == F.selection)
        #expect(try await world.store.all(AppSetting.self).count >= 1)

        try await world.settings.select(nil)
        #expect(try await world.settings.selection() == nil)
    }

    @Test("models(for:) reicht die Liste des Anbieters durch und übergibt das Geheimnis an die Fabrik")
    func modelsPassThrough() async throws {
        let world = await CW(turns: [])
        let config = try world.config()
        try await world.settings.save(config, secret: CW.secret)

        let models = try await world.settings.models(for: config.id)
        #expect(models == CW.models)
        #expect(world.factory.received().last?.id == config.id)
        #expect(world.factory.receivedSecrets().last == CW.secret)
    }

    @Test("models(for:): Fehler des Anbieters als ModelProviderError",
          arguments: [ModelProviderError.unauthorized, ModelProviderError.unreachable("wp16 synthetisch")])
    func modelsErrors(error: ModelProviderError) async throws {
        let base = await WP0016World()
        let credentials = InMemoryCredentialStore()
        let settings = ProviderSettingsService(store: base.store, credentials: credentials,
                                               factory: WP0016FailingFactory(error: error), ids: base.ids)
        let url = try #require(URL(string: "https://wp16.invalid/v1"))
        let config = ProviderConfig(id: F.selection.providerID, kind: .openAICompatible, name: "WP16 Fehler", baseURL: url)
        try await settings.save(config, secret: CW.secret)

        do {
            _ = try await settings.models(for: config.id)
            Issue.record("kein Fehler")
        } catch let thrown as ModelProviderError {
            #expect(thrown == error)
            #expect(!"\(thrown)".contains(CW.secret))
        } catch {
            Issue.record("kein ModelProviderError: \(type(of: error))")
        }
    }
}
