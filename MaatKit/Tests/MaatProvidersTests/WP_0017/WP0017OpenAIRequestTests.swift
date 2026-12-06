import Foundation
import Testing
import MaatCore
import MaatProviders

/// WP_0017, Zu testendes Verhalten 12–13: Anfrage an OpenAI-kompatible Chat Completions.
@Suite("WP_0017 OpenAI-kompatibel: Anfrage", .timeLimit(.minutes(1)))
struct WP0017OpenAIRequestTests {
    private typealias F = WP0017Fixture

    private func send(_ request: ModelRequest, secret: String? = WP0017Fixture.key,
                      config: ProviderConfig? = nil) async throws -> WP0017RecordedRequest {
        let transport = WP0017Transport(.sse(WP0017SSE.openAIText(["ok"])))
        let provider = try F.openAI(transport, secret: secret, config: config)
        let collected = await WP0017Stream.collect(provider.stream(request))
        #expect(collected?.error == nil)
        let requests = transport.requests
        try #require(requests.count == 1)
        return requests[0]
    }

    @Test("12: make ohne Geheimnis liefert einen Anbieter")
    func makeWithoutSecret() throws {
        _ = try ProviderFactory(transport: WP0017Transport()).make(try F.openAIConfig(), secret: nil)
    }

    @Test("12: POST auf {baseURL}/chat/completions", arguments: [
        WP0017Fixture.openAIBase, "https://wp0017-openai.invalid/v1",
    ])
    func methodAndPath(_ base: String) async throws {
        let sent = try await send(F.request(), config: try F.openAIConfig(base: base))
        #expect(sent.method == "POST")
        #expect(sent.url?.absoluteString == "\(base)/chat/completions")
    }

    @Test("12: Authorization: Bearer <Geheimnis> mit Geheimnis")
    func authorizationWithSecret() async throws {
        let sent = try await send(F.request(), secret: F.key)
        #expect(sent.header("Authorization") == "Bearer \(F.key)")
        #expect(!sent.bodyText.contains(F.key))
        #expect(sent.url?.absoluteString.contains(F.key) == false)
        let others = sent.headers.filter { $0.key.lowercased() != "authorization" && $0.value.contains(F.key) }
        #expect(others.isEmpty)
    }

    @Test("12: Kein Authorization-Header ohne Geheimnis")
    func noAuthorizationWithoutSecret() async throws {
        let sent = try await send(F.request(), secret: nil)
        #expect(sent.header("Authorization") == nil)
    }

    @Test("12: Körper mit model, stream, messages, tools in Funktionsform; kein Token-Limit, keine Sampling-Parameter")
    func body() async throws {
        let request = F.request()
        let body = try await send(request).json()
        #expect(body["model"].string == F.modelID)
        #expect(body["stream"].bool == true)
        #expect(body["messages"].array != nil)

        let tools = try #require(body["tools"].array, "tools fehlt")
        try #require(tools.count == 2)
        for (tool, spec) in zip(tools, request.tools) {
            #expect(tool["type"].string == "function")
            #expect(tool["function"]["name"].string == spec.name)
            #expect(tool["function"]["description"].string == spec.description)
            #expect(tool["function"]["parameters"].value == spec.inputSchema)
        }

        let keys = try #require(body.keys)
        for field in ["max_tokens", "max_completion_tokens", "temperature", "top_p", "top_k"] {
            #expect(!keys.contains(field), "verbotenes Feld \(field)")
        }
    }

    /// Verlauf mit einer Werkzeugrunde; ein Ergebnis je `tool`-Nachricht oder beide in einer.
    private func history(resultsInOneMessage: Bool, assistantOrigin: ModelSelection?, opaque: Data?) -> [ChatMessage] {
        var messages = [
            F.userText("WP0017 Nutzerfrage ✓", index: 0),
            F.message(.assistant, [.text("WP0017 Ich schaue nach."), .toolCall(F.callA), .toolCall(F.callB)],
                      index: 1, origin: assistantOrigin, opaque: opaque),
        ]
        let partA = ChatPart.toolResult(callID: F.callA.id, content: F.resultA, isError: false, sourceTags: [])
        let partB = ChatPart.toolResult(callID: F.callB.id, content: F.resultB, isError: true, sourceTags: [])
        if resultsInOneMessage {
            messages.append(F.message(.tool, [partA, partB], index: 2))
        } else {
            messages.append(F.message(.tool, [partA], index: 2))
            messages.append(F.message(.tool, [partB], index: 3))
        }
        return messages
    }

    @Test("13: Systemtext zuerst; Assistent mit tool_calls; je Ergebnis eine tool-Nachricht mit tool_call_id",
          arguments: [true, false])
    func messages(resultsInOneMessage: Bool) async throws {
        let request = F.request(history(resultsInOneMessage: resultsInOneMessage, assistantOrigin: nil, opaque: nil))
        let messages = try #require(try await send(request).json()["messages"].array)
        try #require(messages.count == 5, "erwartet: system, user, assistant, tool, tool")

        #expect(messages[0]["role"].string == "system")
        #expect(messages[0]["content"].flattenedText == F.system)

        #expect(messages[1]["role"].string == "user")
        #expect(messages[1]["content"].flattenedText == "WP0017 Nutzerfrage ✓")

        #expect(messages[2]["role"].string == "assistant")
        #expect(messages[2]["content"].flattenedText == "WP0017 Ich schaue nach.")
        let calls = try #require(messages[2]["tool_calls"].array)
        try #require(calls.count == 2)
        for (entry, call) in zip(calls, [F.callA, F.callB]) {
            #expect(entry["id"].string == call.id)
            #expect(entry["type"].string != nil)
            #expect(entry["function"]["name"].string == call.name)
            let arguments = try #require(entry["function"]["arguments"].string, "arguments ist kein JSON-Text")
            #expect(WP0017JSON.parse(arguments).value == call.arguments)
        }

        #expect(messages[3]["role"].string == "tool")
        #expect(messages[3]["tool_call_id"].string == F.callA.id)
        #expect(messages[4]["role"].string == "tool")
        #expect(messages[4]["tool_call_id"].string == F.callB.id)
    }

    @Test("13: opaque wird nicht verwendet, auch nicht bei derselben Auswahl")
    func opaqueIgnored() async throws {
        let config = try F.openAIConfig()
        let same = ModelSelection(providerID: config.id, modelID: F.modelID)
        let request = F.request(history(resultsInOneMessage: false, assistantOrigin: same,
                                        opaque: Data(F.opaqueBlocks.utf8)))
        let sent = try await send(request, config: config)
        #expect(!sent.bodyText.contains("wp0017-opaque-marke"))
        #expect(!sent.bodyText.contains("wp0017-signatur-alt"))
        let messages = try #require(try sent.json()["messages"].array)
        try #require(messages.count == 5)
        #expect(messages[2]["tool_calls"].array?.compactMap { $0["id"].string } == [F.callA.id, F.callB.id])
    }
}
