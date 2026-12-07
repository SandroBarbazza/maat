import Foundation
import Testing
import MaatCore
import MaatFakes

/// Zu testendes Verhalten 19 und 20: Schlüsselspeicher, Skript-Anbieter und Fabrik. Nur erfundene Platzhalterwerte.
@Suite("WP_0002 InMemoryCredentialStore und ScriptedModelProvider", .timeLimit(.minutes(1)))
struct WP0002CredentialAndProviderTests {

    // MARK: 19 Schlüsselspeicher

    @Test("Setzen, Lesen, Ersetzen, Entfernen; accounts() nennt die Einträge")
    func credentialStore() async throws {
        let store = InMemoryCredentialStore()
        #expect(await store.accounts().isEmpty)
        #expect(try await store.secret(for: "anbieter.a") == nil)

        try await store.setSecret("platzhalter-1", for: "anbieter.a")
        try await store.setSecret("platzhalter-2", for: "anbieter.b")
        #expect(try await store.secret(for: "anbieter.a") == "platzhalter-1")
        #expect(try await store.secret(for: "anbieter.b") == "platzhalter-2")
        #expect(Set(await store.accounts()) == ["anbieter.a", "anbieter.b"])
        #expect(await store.accounts().count == 2)

        try await store.setSecret("platzhalter-3", for: "anbieter.a")
        #expect(try await store.secret(for: "anbieter.a") == "platzhalter-3")
        #expect(await store.accounts().count == 2)

        try await store.removeSecret(for: "anbieter.a")
        #expect(try await store.secret(for: "anbieter.a") == nil)
        #expect(await store.accounts() == ["anbieter.b"])
        #expect(try await store.secret(for: "anbieter.b") == "platzhalter-2")
    }

    // MARK: 20 Skript-Anbieter

    private static func request(_ text: String) -> ModelRequest {
        let message = ChatMessage(id: MaatID(UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, UInt8(text.count % 255)))),
                                  conversationID: MaatID(UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0))),
                                  index: 0, role: .user, parts: [.text(text)])
        return ModelRequest(modelID: "modell-a", system: "System", messages: [message], tools: [], maxOutputTokens: 512)
    }

    private struct Drained {
        var events: [ModelEvent] = []
        var error: (any Error)?
    }

    private static func drain(_ stream: AsyncThrowingStream<ModelEvent, any Error>) async -> Drained {
        var result = Drained()
        do {
            for try await event in stream {
                result.events.append(event)
                if result.events.count > 100 { break }
            }
        } catch {
            result.error = error
        }
        return result
    }

    @Test("listModels liefert die vorgegebenen Modelle")
    func listModels() async throws {
        let models = [ModelInfo(id: "modell-a", displayName: "Modell A"), ModelInfo(id: "modell-b", displayName: "Modell B")]
        let provider = ScriptedModelProvider(models: models, turns: [])
        #expect(try await provider.listModels() == models)
    }

    @Test("Züge in Reihenfolge; Fehlerzug wirft nach seinen Ereignissen; Anfragen werden aufgezeichnet; Erschöpfung wirft invalidResponse")
    func scriptedTurns() async throws {
        let call = ToolCall(id: "aufruf-1", name: "maat_get_context", arguments: .object(["tag": .string("2026-12-07")]))
        let firstTurn: [ModelEvent] = [.textDelta("Hallo"), .textDelta(" Welt"), .toolCall(call),
                                       .completed(stop: .toolUse, opaque: nil)]
        let secondTurn: [ModelEvent] = [.textDelta("Teil")]
        let provider = ScriptedModelProvider(
            models: [ModelInfo(id: "modell-a", displayName: "Modell A")],
            turns: [ScriptedTurn(events: firstTurn, error: nil), ScriptedTurn(events: secondTurn, error: .rateLimited)]
        )
        let first = Self.request("eins")
        let second = Self.request("zwei")
        let third = Self.request("drei")

        let one = await Self.drain(provider.stream(first))
        #expect(one.events == firstTurn)
        #expect(one.error == nil)

        let two = await Self.drain(provider.stream(second))
        #expect(two.events == secondTurn)
        #expect((two.error as? ModelProviderError) == .rateLimited)

        #expect(provider.requests() == [first, second])

        let three = await Self.drain(provider.stream(third))
        #expect(three.events.isEmpty)
        let exhausted = three.error as? ModelProviderError
        if case .invalidResponse = exhausted {
        } else {
            Issue.record("Erschöpfte Folge muss invalidResponse werfen, erhalten: \(String(describing: three.error))")
        }
        #expect(Array(provider.requests().prefix(2)) == [first, second])
    }

    @Test("Leeres Skript wirft beim ersten Aufruf invalidResponse")
    func emptyScript() async {
        let provider = ScriptedModelProvider(models: [], turns: [])
        let result = await Self.drain(provider.stream(Self.request("eins")))
        #expect(result.events.isEmpty)
        if case .invalidResponse = result.error as? ModelProviderError {
        } else {
            Issue.record("Leeres Skript muss invalidResponse werfen, erhalten: \(String(describing: result.error))")
        }
    }

    @Test("ScriptedProviderFactory liefert den Anbieter und zeichnet Konfiguration und Geheimnis auf")
    func factoryRecords() async throws {
        let provider = ScriptedModelProvider(models: [ModelInfo(id: "modell-a", displayName: "Modell A")], turns: [])
        let factory = ScriptedProviderFactory(provider: provider)
        #expect(factory.received().isEmpty)
        #expect(factory.receivedSecrets().isEmpty)

        let ids = SequentialIDGenerator()
        let anthropic = ProviderConfig(id: ids.next(), kind: .anthropic, name: "Anbieter A",
                                       baseURL: try #require(URL(string: "https://anbieter-a.invalid")),
                                       credentialAccount: "anbieter.a", defaultModelID: "modell-a")
        let local = ProviderConfig(id: ids.next(), kind: .openAICompatible, name: "Anbieter B",
                                   baseURL: try #require(URL(string: "http://anbieter-b.local:11434/v1")),
                                   credentialAccount: nil, defaultModelID: nil)

        let made = try factory.make(anthropic, secret: "platzhalter-geheimnis")
        _ = try factory.make(local, secret: nil)
        #expect((made as? ScriptedModelProvider) === provider)
        #expect(factory.received() == [anthropic, local])
        #expect(factory.receivedSecrets() == ["platzhalter-geheimnis", nil])
        #expect(try await made.listModels() == [ModelInfo(id: "modell-a", displayName: "Modell A")])
    }
}
