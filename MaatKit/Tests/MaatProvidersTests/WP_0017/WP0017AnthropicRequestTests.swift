import Foundation
import Testing
import MaatCore
import MaatProviders

/// WP_0017, Zu testendes Verhalten 1–4 und 11: Anfrage an die Anthropic Messages API.
@Suite("WP_0017 Anthropic: Anfrage", .timeLimit(.minutes(1)))
struct WP0017AnthropicRequestTests {
    private typealias F = WP0017Fixture

    /// Sendet `request` und liefert die aufgezeichnete Anfrage.
    private func send(_ request: ModelRequest, config: ProviderConfig? = nil) async throws -> WP0017RecordedRequest {
        let transport = WP0017Transport(.sse(WP0017SSE.anthropicText(["ok"])))
        let provider = try F.anthropic(transport, config: config)
        let collected = await WP0017Stream.collect(provider.stream(request))
        #expect(collected?.error == nil)
        let requests = transport.requests
        try #require(requests.count == 1)
        return requests[0]
    }

    @Test("1: POST auf {baseURL}/v1/messages mit genau den drei Headern")
    func methodPathHeaders() async throws {
        let sent = try await send(F.request())
        #expect(sent.method == "POST")
        #expect(sent.url?.absoluteString == "\(F.anthropicBase)/v1/messages")
        #expect(sent.header("x-api-key") == F.key)
        #expect(sent.header("anthropic-version") == "2026-10-21")
        #expect(sent.header("content-type") == "application/json")
    }

    @Test("1: Körper mit model, max_tokens, stream, system, messages und tools samt input_schema und eager_input_streaming")
    func body() async throws {
        let request = F.request()
        let body = try await send(request).json()
        #expect(body["model"].string == F.modelID)
        let maxTokens = try #require(body["max_tokens"].number, "max_tokens fehlt oder ist keine Zahl")
        #expect(maxTokens > 0)
        #expect(body["stream"].bool == true)
        #expect(body["system"].flattenedText == F.system)
        #expect(body["messages"].array != nil)

        let tools = try #require(body["tools"].array, "tools fehlt")
        try #require(tools.count == 2)
        for (tool, spec) in zip(tools, request.tools) {
            #expect(tool["name"].string == spec.name)
            #expect(tool["description"].string == spec.description)
            #expect(tool["input_schema"].value == spec.inputSchema)
            #expect(tool["eager_input_streaming"].bool == true)
        }
    }

    @Test("2: Keine Sampling-Parameter, kein tool_choice, thinking, fallbacks; kein Beta-Header")
    func forbiddenFields() async throws {
        let sent = try await send(F.request())
        let keys = try #require(try sent.json().keys, "Körper ist kein Objekt")
        for field in ["temperature", "top_p", "top_k", "tool_choice", "thinking", "fallbacks"] {
            #expect(!keys.contains(field), "verbotenes Feld \(field)")
        }
        let betaHeaders = sent.headerNames.filter { $0.lowercased().contains("beta") }
        #expect(betaHeaders.isEmpty)
    }

    @Test("Geheimnis nur im Header x-api-key, nicht in URL, Körper oder anderen Headern")
    func secretOnlyInApiKeyHeader() async throws {
        let sent = try await send(F.request())
        #expect(sent.url?.absoluteString.contains(F.key) == false)
        #expect(!sent.bodyText.contains(F.key))
        let others = sent.headers.filter { $0.key.lowercased() != "x-api-key" && $0.value.contains(F.key) }
        #expect(others.isEmpty)
    }

    @Test("3: Nutzertext als text-Block")
    func userTextBlock() async throws {
        let body = try await send(F.request([F.userText("WP0017 Grüezi ✓")])).json()
        let messages = try #require(body["messages"].array)
        try #require(messages.count == 1)
        #expect(messages[0]["role"].string == "user")
        let content = try #require(messages[0]["content"].array, "content ist keine Liste von Blöcken")
        try #require(content.count == 1)
        #expect(content[0]["type"].string == "text")
        #expect(content[0]["text"].string == "WP0017 Grüezi ✓")
    }

    /// Verlauf mit einer Werkzeugrunde; die Ergebnisse stehen in einer `tool`-Nachricht oder in zweien.
    private func toolRoundHistory(resultsInOneMessage: Bool) -> [ChatMessage] {
        let other = ModelSelection(providerID: MaatID(), modelID: "wp0017-anderes-modell")
        var messages = [
            F.userText(index: 0),
            F.message(.assistant, [.text("WP0017 Ich schaue nach."), .toolCall(F.callA), .toolCall(F.callB)],
                      index: 1, origin: other),
        ]
        let partA = ChatPart.toolResult(callID: F.callA.id, content: F.resultA, isError: false, sourceTags: ["events"])
        let partB = ChatPart.toolResult(callID: F.callB.id, content: F.resultB, isError: true, sourceTags: [])
        if resultsInOneMessage {
            messages.append(F.message(.tool, [partA, partB], index: 2))
        } else {
            messages.append(F.message(.tool, [partA], index: 2))
            messages.append(F.message(.tool, [partB], index: 3))
        }
        return messages
    }

    @Test("3: Werkzeugaufrufe als tool_use; zwei Ergebnisse einer Runde in einer user-Nachricht; is_error übernommen",
          arguments: [true, false])
    func toolRound(resultsInOneMessage: Bool) async throws {
        let body = try await send(F.request(toolRoundHistory(resultsInOneMessage: resultsInOneMessage))).json()
        let messages = try #require(body["messages"].array)
        try #require(messages.count == 3, "erwartet: user, assistant, user mit beiden Ergebnissen")

        #expect(messages[0]["role"].string == "user")

        #expect(messages[1]["role"].string == "assistant")
        let assistant = try #require(messages[1]["content"].array)
        try #require(assistant.count == 3)
        #expect(assistant[0]["type"].string == "text")
        #expect(assistant[0]["text"].string == "WP0017 Ich schaue nach.")
        for (block, call) in zip(assistant[1...], [F.callA, F.callB]) {
            #expect(block["type"].string == "tool_use")
            #expect(block["id"].string == call.id)
            #expect(block["name"].string == call.name)
            #expect(block["input"].value == call.arguments)
        }

        #expect(messages[2]["role"].string == "user")
        let results = try #require(messages[2]["content"].array)
        try #require(results.count == 2)
        #expect(results[0]["type"].string == "tool_result")
        #expect(results[0]["tool_use_id"].string == F.callA.id)
        #expect(WP0017JSON.parse(results[0]["content"].string).value == F.resultA, "content als JSON-Text")
        #expect(results[0]["is_error"].bool != true)
        #expect(results[1]["type"].string == "tool_result")
        #expect(results[1]["tool_use_id"].string == F.callB.id)
        #expect(WP0017JSON.parse(results[1]["content"].string).value == F.resultB, "content als JSON-Text")
        #expect(results[1]["is_error"].bool == true)
    }

    enum OpaqueCase: String, CaseIterable, Sendable {
        case sameSelection, otherModel, otherProvider, noOrigin, sameSelectionWithoutOpaque
    }

    @Test("4: opaque derselben Auswahl unverändert als content; sonst nur die neutralen Teile",
          arguments: OpaqueCase.allCases)
    func opaqueReplay(_ variant: OpaqueCase) async throws {
        let config = try F.anthropicConfig()
        let same = ModelSelection(providerID: config.id, modelID: F.modelID)
        let origin: ModelSelection?
        var opaque: Data? = Data(F.opaqueBlocks.utf8)
        switch variant {
        case .sameSelection: origin = same
        case .otherModel: origin = ModelSelection(providerID: config.id, modelID: "wp0017-anderes-modell")
        case .otherProvider: origin = ModelSelection(providerID: MaatID(), modelID: F.modelID)
        case .noOrigin: origin = nil
        case .sameSelectionWithoutOpaque:
            origin = same
            opaque = nil
        }
        let history = [
            F.userText(index: 0),
            F.message(.assistant, [.text("WP0017 Ich schaue nach."), .toolCall(F.callA)], index: 1,
                      origin: origin, opaque: opaque),
            F.message(.tool, [.toolResult(callID: F.callA.id, content: F.resultA, isError: false, sourceTags: [])],
                      index: 2),
        ]
        let body = try await send(F.request(history), config: config).json()
        let messages = try #require(body["messages"].array)
        try #require(messages.count == 3)
        #expect(messages[1]["role"].string == "assistant")

        if variant == .sameSelection {
            let expected = try #require(WP0017JSON.parse(F.opaqueBlocks).value)
            #expect(messages[1]["content"].value == expected)
        } else {
            let content = try #require(messages[1]["content"].array)
            #expect(content.map { $0["type"].string } == ["text", "tool_use"])
            #expect(content.first?["text"].string == "WP0017 Ich schaue nach.")
            #expect(content.last?["id"].string == F.callA.id)
            #expect(content.last?["input"].value == F.callA.arguments)
            #expect(!(try #require(sent(body)).contains("wp0017-opaque-marke")))
            #expect(!(try #require(sent(body)).contains("wp0017-signatur-alt")))
        }
    }

    /// Körper als Text zur Prüfung, dass fremde Blöcke nicht vorkommen.
    private func sent(_ body: WP0017JSON) -> String? {
        guard let value = body.value, let data = try? JSONEncoder().encode(value) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    @Test("11: make ohne Geheimnis wirft notConfigured")
    func missingSecret() throws {
        let factory = ProviderFactory(transport: WP0017Transport())
        #expect(throws: ModelProviderError.notConfigured) {
            _ = try factory.make(try F.anthropicConfig(), secret: nil)
        }
    }

    @Test("make ohne Geheimnis sendet keine Anfrage")
    func missingSecretSendsNothing() throws {
        let transport = WP0017Transport()
        _ = try? ProviderFactory(transport: transport).make(try F.anthropicConfig(), secret: nil)
        #expect(transport.requests.isEmpty)
    }
}
