import Foundation
import Testing
import MaatCore
import MaatProviders

/// WP_0017, Zu testendes Verhalten 8 und 10: Fehlerabbildung und Modellliste der Anthropic-Anbindung.
@Suite("WP_0017 Anthropic: Fehler und Modellliste", .timeLimit(.minutes(1)))
struct WP0017AnthropicErrorTests {
    private typealias F = WP0017Fixture
    private typealias S = WP0017SSE

    static func serviceError(type: String, message: String) -> String {
        #"{"type":"error","error":{"type":\#(S.quoted(type)),"message":\#(S.quoted(message))},"request_id":"req_wp0017"}"#
    }

    private func streamError(_ reply: WP0017Reply) async throws -> WP0017Collected {
        let transport = WP0017Transport(reply)
        let provider = try F.anthropic(transport)
        return try #require(await WP0017Stream.collect(provider.stream(F.request())))
    }

    private func listError(_ reply: WP0017Reply) async throws -> (any Error)? {
        let provider = try F.anthropic(WP0017Transport(reply))
        return await WP0017Stream.failure { try await provider.listModels() }
    }

    // MARK: Status

    @Test("8: 401 und 403 → unauthorized", arguments: [401, 403])
    func unauthorized(_ status: Int) async throws {
        let reply = WP0017Reply.json(Self.serviceError(type: "authentication_error", message: "WP0017 ungültig"), status: status)
        #expect(try await streamError(reply).providerError == .unauthorized)
        #expect(try await listError(reply) as? ModelProviderError == .unauthorized)
    }

    @Test("8: 429 → rateLimited")
    func rateLimited() async throws {
        let reply = WP0017Reply.json(Self.serviceError(type: "rate_limit_error", message: "WP0017 zu viele"), status: 429)
        #expect(try await streamError(reply).providerError == .rateLimited)
        #expect(try await listError(reply) as? ModelProviderError == .rateLimited)
    }

    @Test("8: 400, 404, 413, 422 → badRequest mit dem Fehlertext des Dienstes", arguments: [400, 404, 413, 422])
    func badRequest(_ status: Int) async throws {
        let reply = WP0017Reply.json(
            Self.serviceError(type: "invalid_request_error", message: "WP0017 Dienstfehler: Feld fehlt"), status: status)
        for error in [try await streamError(reply).providerError, try await listError(reply) as? ModelProviderError] {
            guard case .badRequest(let text)? = error else {
                Issue.record("erwartet badRequest, erhalten \(String(describing: error))")
                continue
            }
            #expect(text.contains("WP0017 Dienstfehler: Feld fehlt"))
        }
    }

    @Test("8: 5xx → server(code)", arguments: [500, 503, 529])
    func server(_ status: Int) async throws {
        let reply = WP0017Reply.json(Self.serviceError(type: "api_error", message: "WP0017 intern"), status: status)
        #expect(try await streamError(reply).providerError == .server(status))
        #expect(try await listError(reply) as? ModelProviderError == .server(status))
    }

    @Test("8: Fehlerstatus liefert keine Ereignisse")
    func errorStatusYieldsNoEvents() async throws {
        let reply = WP0017Reply.json(Self.serviceError(type: "api_error", message: "WP0017 intern"), status: 500)
        #expect(try await streamError(reply).events.isEmpty)
    }

    // MARK: Transport

    @Test("8: Transportfehler → unreachable", arguments: [URLError.Code.cannotConnectToHost, .notConnectedToInternet, .timedOut])
    func transport(_ code: URLError.Code) async throws {
        let reply = WP0017Reply.failing(URLError(code))
        guard case .unreachable? = try await streamError(reply).providerError else {
            Issue.record("Strom: erwartet unreachable")
            return
        }
        guard case .unreachable? = try await listError(reply) as? ModelProviderError else {
            Issue.record("listModels: erwartet unreachable")
            return
        }
    }

    @Test("8: Transportfehler mitten im Körper → unreachable, bisherige Ereignisse bleiben")
    func transportMidStream() async throws {
        let partial = S.messageStart + S.textBlockStart(0) + S.textDelta(0, "WP0017 halb")
        let reply = WP0017Reply.sse(partial, ending: .fail(URLError(.networkConnectionLost)))
        let collected = try await streamError(reply)
        #expect(collected.normalized == [.text("WP0017 halb")])
        guard case .unreachable? = collected.providerError else {
            Issue.record("erwartet unreachable, erhalten \(String(describing: collected.error))")
            return
        }
    }

    // MARK: error-Ereignis

    @Test("8: error-Ereignis im Strom → Fehler nach Typ; bisherige Ereignisse bleiben", arguments: [
        "overloaded_error", "api_error", "rate_limit_error", "authentication_error", "invalid_request_error",
    ])
    func errorEvent(_ type: String) async throws {
        let sse = S.messageStart + S.textBlockStart(0) + S.textDelta(0, "WP0017 vorher")
            + S.errorEvent(type: type, message: "WP0017 Ereignisfehler")
        let collected = try await streamError(.sse(sse))
        #expect(collected.normalized == [.text("WP0017 vorher")])
        let error = collected.providerError
        switch type {
        case "overloaded_error", "api_error":
            guard case .server? = error else {
                Issue.record("\(type): erwartet server, erhalten \(String(describing: error))")
                return
            }
        case "rate_limit_error":
            #expect(error == .rateLimited)
        case "authentication_error":
            #expect(error == .unauthorized)
        default:
            guard case .badRequest(let text)? = error else {
                Issue.record("\(type): erwartet badRequest, erhalten \(String(describing: error))")
                return
            }
            #expect(text.contains("WP0017 Ereignisfehler"))
        }
    }

    // MARK: Unlesbar

    @Test("Unlesbare Ereignisdaten → invalidResponse")
    func unreadableEvent() async throws {
        let sse = S.messageStart + S.event("content_block_delta", "{kaputt wp0017")
        guard case .invalidResponse? = try await streamError(.sse(sse)).providerError else {
            Issue.record("erwartet invalidResponse")
            return
        }
    }

    @Test("10: Unlesbare Modellliste → invalidResponse")
    func unreadableModels() async throws {
        guard case .invalidResponse? = try await listError(.json("kein json wp0017")) as? ModelProviderError else {
            Issue.record("erwartet invalidResponse")
            return
        }
    }

    // MARK: listModels

    private static let modelsBody = #"""
    {"data":[
      {"type":"model","id":"wp0017-modell-a","display_name":"WP0017 Modell A","created_at":"2026-01-01T00:00:00Z"},
      {"type":"model","id":"wp0017-modell-b","display_name":"WP0017 Modell B ✓","created_at":"2026-01-02T00:00:00Z"}
    ],"has_more":false,"first_id":"wp0017-modell-a","last_id":"wp0017-modell-b"}
    """#

    @Test("10: listModels: GET {baseURL}/v1/models?limit=100 mit x-api-key und anthropic-version")
    func listModelsRequest() async throws {
        let transport = WP0017Transport(.json(Self.modelsBody))
        let provider = try F.anthropic(transport)
        _ = try await WP0017Stream.value { try await provider.listModels() }
        let requests = transport.requests
        try #require(requests.count == 1)
        let sent = requests[0]
        #expect(sent.method == "GET")
        #expect(sent.url?.absoluteString == "\(F.anthropicBase)/v1/models?limit=100")
        #expect(sent.header("x-api-key") == F.key)
        #expect(sent.header("anthropic-version") == "2026-10-21")
        #expect(sent.headerNames.filter { $0.lowercased().contains("beta") }.isEmpty)
    }

    @Test("10: listModels bildet id und display_name ab")
    func listModelsMapping() async throws {
        let provider = try F.anthropic(WP0017Transport(.json(Self.modelsBody)))
        let models = try await WP0017Stream.value { try await provider.listModels() }
        #expect(models == [
            ModelInfo(id: "wp0017-modell-a", displayName: "WP0017 Modell A"),
            ModelInfo(id: "wp0017-modell-b", displayName: "WP0017 Modell B ✓"),
        ])
    }
}
