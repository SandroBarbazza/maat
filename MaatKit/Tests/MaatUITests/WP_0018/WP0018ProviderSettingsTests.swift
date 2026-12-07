import Foundation
import Testing
import MaatCore
import MaatFakes
import MaatUI

@Suite("WP_0018 ProviderSettingsModel", .timeLimit(.minutes(1)))
@MainActor
struct WP0018ProviderSettingsTests {
    private typealias D = WP0018Data

    private struct Setup {
        let env: UITestEnvironment
        let model: ProviderSettingsModel

        var providers: ProviderSettingsDouble { env.providers }
    }

    /// Das Double übernimmt Sichern, Entfernen und Auswahl als gespeicherten Stand.
    private func makeSetup(configs: [ProviderConfig] = []) -> Setup {
        let env = UITestEnvironment()
        let providers = env.providers
        providers.configsValue = configs
        providers.onCall { call in
            switch call {
            case .save(let config, _):
                var list = providers.configsValue.filter { $0.id != config.id }
                list.append(config)
                providers.configsValue = list
            case .remove(let id):
                providers.configsValue = providers.configsValue.filter { $0.id != id }
            case .select(let selection):
                providers.selectionValue = selection
            default:
                break
            }
        }
        return Setup(env: env, model: ProviderSettingsModel(environment: env.environment))
    }

    private func savedCalls(_ setup: Setup) -> [(config: ProviderConfig, secret: String?)] {
        setup.providers.calls.compactMap { call in
            if case .save(let config, let secret) = call { return (config, secret) }
            return nil
        }
    }

    /// Kein öffentliches Feld und keine gespeicherte Eigenschaft des Modells enthält `secret`.
    private func expectSecretAbsent(_ model: ProviderSettingsModel, _ secret: String, storedToo: Bool, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(!(model.errorMessage ?? "").contains(secret), sourceLocation: sourceLocation)
        #expect(!model.testResult.values.contains { $0.contains(secret) }, sourceLocation: sourceLocation)
        #expect(!String(reflecting: model.configs).contains(secret), sourceLocation: sourceLocation)
        #expect(!String(reflecting: model.models).contains(secret), sourceLocation: sourceLocation)
        #expect(!String(reflecting: model.selection).contains(secret), sourceLocation: sourceLocation)
        if storedToo {
            #expect(!model.secretInput.contains(secret), sourceLocation: sourceLocation)
            #expect(!wp0018StoredText(of: model).contains(secret), sourceLocation: sourceLocation)
        }
    }

    @Test("load zeigt Anbieter und Auswahl")
    func loadShowsState() async {
        let setup = makeSetup(configs: [D.providerConfig()])
        setup.providers.selectionValue = D.selection
        await setup.model.load()

        #expect(setup.model.configs == [D.providerConfig()])
        #expect(setup.model.selection == D.selection)
        #expect(setup.model.secretInput.isEmpty)
        #expect(setup.model.errorMessage == nil)
        #expect(setup.providers.count(.save) == 0)
        #expect(setup.providers.count(.select) == 0)
    }

    // Fall 19

    @Test("Anthropic sichern: providers.save erhält Konfiguration und Geheimnis; danach ist secretInput leer und kein Feld enthält das Geheimnis")
    func saveAnthropic() async throws {
        let setup = makeSetup()
        await setup.model.load()
        setup.model.secretInput = D.secret

        let saved = await setup.model.save(kind: .anthropic, name: "Anthropic", baseURL: "https://api.anthropic.com", existing: nil)

        #expect(saved)
        let calls = savedCalls(setup)
        #expect(calls.count == 1)
        let call = try #require(calls.first)
        #expect(call.secret == D.secret)
        #expect(call.config.kind == .anthropic)
        #expect(call.config.name == "Anthropic")
        #expect(call.config.baseURL.scheme == "https")
        #expect(call.config.baseURL.host() == "api.anthropic.com")
        #expect(call.config.credentialAccount?.contains(D.secret) != true)

        #expect(setup.model.secretInput.isEmpty)
        #expect(setup.model.errorMessage == nil)
        #expect(setup.model.configs.map(\.id) == calls.map(\.config.id))
        expectSecretAbsent(setup.model, D.secret, storedToo: true)
    }

    @Test("OpenAI-kompatibel ohne Schlüssel: secret nil, Basis-URL wie eingegeben")
    func saveCompatibleWithoutKey() async {
        let setup = makeSetup()
        await setup.model.load()
        setup.model.secretInput = ""

        let saved = await setup.model.save(kind: .openAICompatible, name: "PC", baseURL: "http://192.168.1.20:11434/v1", existing: nil)

        #expect(saved)
        let calls = savedCalls(setup)
        #expect(calls.count == 1)
        if let call = calls.first {
            #expect(call.secret == nil)
            #expect(call.config.kind == .openAICompatible)
            #expect(call.config.name == "PC")
            #expect(call.config.baseURL == D.url("http://192.168.1.20:11434/v1"))
        }
    }

    @Test("Bestehenden Anbieter sichern behält die ID")
    func saveExistingKeepsID() async {
        let existing = D.providerConfig()
        let setup = makeSetup(configs: [existing])
        await setup.model.load()

        let saved = await setup.model.save(kind: .openAICompatible, name: "PC neu", baseURL: "http://gaming-pc.local:1234/v1", existing: existing.id)

        #expect(saved)
        #expect(savedCalls(setup).map(\.config.id) == [existing.id])
        #expect(savedCalls(setup).first?.config.name == "PC neu")
        #expect(setup.model.configs.map(\.id) == [existing.id])
    }

    @Test("Sichern scheitert: false und Meldung ohne Geheimnis")
    func saveFailure() async {
        let setup = makeSetup()
        await setup.model.load()
        setup.providers.fail(.save, with: DoubleError("Schlüsselbund nicht verfügbar"))
        setup.model.secretInput = D.secret

        let saved = await setup.model.save(kind: .anthropic, name: "Anthropic", baseURL: "https://api.anthropic.com", existing: nil)

        #expect(saved == false)
        #expect(setup.providers.count(.save) == 1)
        #expect(setup.model.errorMessage?.isEmpty == false)
        expectSecretAbsent(setup.model, D.secret, storedToo: false)
    }

    // Fall 20

    @Test(
        "Ungültige Basis-URL: Meldung, kein Aufruf",
        arguments: ["ftp://example.org", "api.anthropic.com", "", "file:///tmp/modell", "kein gültiger Wert", "ws://192.168.1.20:8080"]
    )
    func invalidURLRejected(_ baseURL: String) async {
        let setup = makeSetup()
        await setup.model.load()
        setup.model.secretInput = D.secret

        let saved = await setup.model.save(kind: .openAICompatible, name: "Ungültig", baseURL: baseURL, existing: nil)

        #expect(saved == false)
        #expect(setup.providers.count(.save) == 0)
        #expect(setup.model.errorMessage?.isEmpty == false)
        expectSecretAbsent(setup.model, D.secret, storedToo: false)
    }

    @Test(
        "http zu einem Hostnamen mit Punkt (ausser .local): Meldung mit Hinweis auf https, kein Aufruf",
        arguments: [
            "http://example.org",
            "http://llm.example.org:8080/v1",
            "http://10.0.0.5.nip.io:11434",
            "http://gaming-pc.local.example.org",
            "http://api.anthropic.com",
        ]
    )
    func httpToPublicHostRejected(_ baseURL: String) async {
        let setup = makeSetup()
        await setup.model.load()

        let saved = await setup.model.save(kind: .openAICompatible, name: "Öffentlich", baseURL: baseURL, existing: nil)

        #expect(saved == false)
        #expect(setup.providers.count(.save) == 0)
        #expect(setup.model.errorMessage?.lowercased().contains("https") == true)
    }

    @Test(
        "http zu IP-Adresse, .local-Namen und Namen ohne Punkt sowie https zu beliebigem Host werden angenommen",
        arguments: [
            "http://192.168.1.20:11434",
            "http://10.0.0.5/v1",
            "http://100.64.0.7:8080/v1",
            "http://gaming-pc.local:1234",
            "http://gamingpc:8080",
            "http://localhost:11434",
            "https://llm.example.org/v1",
            "https://203.0.113.7",
        ]
    )
    func allowedURLsAccepted(_ baseURL: String) async {
        let setup = makeSetup()
        await setup.model.load()

        let saved = await setup.model.save(kind: .openAICompatible, name: "PC", baseURL: baseURL, existing: nil)

        #expect(saved)
        #expect(setup.providers.count(.save) == 1)
        #expect(savedCalls(setup).first?.config.baseURL.host() == D.url(baseURL).host())
        #expect(setup.model.errorMessage == nil)
    }

    @Test("http zu einer IPv6-Adresse wird angenommen")
    func httpToIPv6Accepted() async {
        let setup = makeSetup()
        await setup.model.load()

        let saved = await setup.model.save(kind: .openAICompatible, name: "PC", baseURL: "http://[fd00::1]:8080/v1", existing: nil)

        #expect(saved)
        #expect(setup.providers.count(.save) == 1)
    }

    // Fall 21

    @Test("test: Erfolg nennt die Anzahl Modelle und zeigt sie")
    func testSuccess() async {
        let config = D.providerConfig()
        let setup = makeSetup(configs: [config])
        let models = [
            ModelInfo(id: "testmodell-1", displayName: "Testmodell 1"),
            ModelInfo(id: "testmodell-2", displayName: "Testmodell 2"),
            ModelInfo(id: "testmodell-3", displayName: "Testmodell 3"),
        ]
        setup.providers.modelsValue = [config.id: models]
        await setup.model.load()

        await setup.model.test(config.id)

        #expect(setup.providers.calls.filter { $0.method == .models } == [.models(config.id)])
        #expect(setup.model.testResult[config.id]?.contains("3") == true)
        #expect(setup.model.models[config.id] == models)
        #expect(setup.providers.count(.select) == 0)
        #expect(setup.providers.count(.save) == 0)
    }

    @Test("test: Fehler nennen den Grund (unauthorized, unreachable) ohne Geheimnis")
    func testFailureNamesReason() async {
        let setup = makeSetup()
        await setup.model.load()
        setup.model.secretInput = D.secret
        let saved = await setup.model.save(kind: .anthropic, name: "Anthropic", baseURL: "https://api.anthropic.com", existing: nil)
        #expect(saved)
        guard let id = savedCalls(setup).first?.config.id else {
            Issue.record("Kein Anbieter gesichert")
            return
        }

        setup.providers.fail(.models, with: ModelProviderError.unauthorized)
        await setup.model.test(id)
        let unauthorized = setup.model.testResult[id] ?? setup.model.errorMessage
        #expect(unauthorized?.isEmpty == false)
        expectSecretAbsent(setup.model, D.secret, storedToo: true)

        setup.providers.fail(.models, with: ModelProviderError.unreachable("Zeitüberschreitung"))
        await setup.model.test(id)
        let unreachable = setup.model.testResult[id] ?? setup.model.errorMessage
        #expect(unreachable?.isEmpty == false)
        #expect(unauthorized != unreachable)
        expectSecretAbsent(setup.model, D.secret, storedToo: true)
        #expect(setup.providers.count(.models) == 2)
    }

    // Fall 22, 23

    @Test("select ruft providers.select; Auswahl nil trennt das Modell")
    func selectAndDisconnect() async {
        let setup = makeSetup(configs: [D.providerConfig()])
        await setup.model.load()

        await setup.model.select(D.selection)
        #expect(setup.providers.calls.filter { $0.method == .select } == [.select(D.selection)])
        #expect(setup.model.selection == D.selection)

        await setup.model.select(nil)
        #expect(setup.providers.calls.filter { $0.method == .select } == [.select(D.selection), .select(nil)])
        #expect(setup.model.selection == nil)
    }

    @Test("remove ruft providers.remove; der Anbieter verschwindet aus der Anzeige")
    func removeCallsService() async {
        let keep = D.providerConfig(id: D.otherProviderID, name: "Bleibt")
        let gone = D.providerConfig()
        let setup = makeSetup(configs: [gone, keep])
        await setup.model.load()

        await setup.model.remove(gone.id)

        #expect(setup.providers.calls.filter { $0.method == .remove } == [.remove(gone.id)])
        #expect(setup.model.configs.map(\.id) == [keep.id])
    }
}
