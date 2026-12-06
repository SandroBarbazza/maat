import Foundation
import Testing
import MaatCore
import MaatProviders

/// WP_0017, Zu testendes Verhalten 16–17: Modellliste und Fehlerabbildung OpenAI-kompatibler Anbieter.
@Suite("WP_0017 OpenAI-kompatibel: Modellliste und Fehler", .timeLimit(.minutes(1)))
struct WP0017OpenAIErrorTests {
    private typealias F = WP0017Fixture
    private typealias S = WP0017SSE

    static func serviceError(_ message: String) -> String {
        #"{"error":{"message":\#(S.quoted(message)),"type":"invalid_request_error","param":null,"code":null}}"#
    }

    private func streamError(_ reply: WP0017Reply) async throws -> WP0017Collected {
        let provider = try F.openAI(WP0017Transport(reply))
        return try #require(await WP0017Stream.collect(provider.stream(F.request())))
    }

    private func listError(_ reply: WP0017Reply) async throws -> (any Error)? {
        let provider = try F.openAI(WP0017Transport(reply))
        return await WP0017Stream.failure { try await provider.listModels() }
    }

    // MARK: listModels

    private static let modelsBody = #"""
    {"object":"list","data":[
      {"id":"wp0017-pc-a","object":"model","created":1,"owned_by":"wp0017"},
      {"id":"wp0017-pc-b","object":"model","created":2,"owned_by":"wp0017"}
    ]}
    """#

    @Test("16: listModels aus {baseURL}/models; mit und ohne abschliessenden Schrägstrich derselbe Pfad", arguments: [
        WP0017Fixture.openAIBase, WP0017Fixture.openAIBase + "/",
    ])
    func listModelsPath(_ base: String) async throws {
        let transport = WP0017Transport(.json(Self.modelsBody))
        let provider = try F.openAI(transport, config: try F.openAIConfig(base: base))
        _ = try await WP0017Stream.value { try await provider.listModels() }
        let requests = transport.requests
        try #require(requests.count == 1)
        #expect(requests[0].method == "GET")
        #expect(requests[0].url?.absoluteString == "\(F.openAIBase)/models")
    }

    @Test("16: listModels liefert data[].id in Reihenfolge")
    func listModelsMapping() async throws {
        let provider = try F.openAI(WP0017Transport(.json(Self.modelsBody)))
        let models = try await WP0017Stream.value { try await provider.listModels() }
        #expect(models.map(\.id) == ["wp0017-pc-a", "wp0017-pc-b"])
    }

    @Test("16: listModels sendet Authorization nur mit Geheimnis", arguments: [true, false])
    func listModelsAuthorization(_ withSecret: Bool) async throws {
        let transport = WP0017Transport(.json(Self.modelsBody))
        let provider = try F.openAI(transport, secret: withSecret ? F.key : nil)
        _ = try await WP0017Stream.value { try await provider.listModels() }
        let requests = transport.requests
        try #require(requests.count == 1)
        #expect(requests[0].header("Authorization") == (withSecret ? "Bearer \(F.key)" : nil))
    }

    @Test("Unlesbare Modellliste → invalidResponse")
    func unreadableModels() async throws {
        guard case .invalidResponse? = try await listError(.json("kein json wp0017")) as? ModelProviderError else {
            Issue.record("erwartet invalidResponse")
            return
        }
    }

    // MARK: Fehlerabbildung

    @Test("17: 401 und 403 → unauthorized", arguments: [401, 403])
    func unauthorized(_ status: Int) async throws {
        let reply = WP0017Reply.json(Self.serviceError("WP0017 ungültig"), status: status)
        #expect(try await streamError(reply).providerError == .unauthorized)
        #expect(try await listError(reply) as? ModelProviderError == .unauthorized)
    }

    @Test("17: 429 → rateLimited")
    func rateLimited() async throws {
        let reply = WP0017Reply.json(Self.serviceError("WP0017 zu viele"), status: 429)
        #expect(try await streamError(reply).providerError == .rateLimited)
        #expect(try await listError(reply) as? ModelProviderError == .rateLimited)
    }

    @Test("17: 400, 404, 413, 422 → badRequest mit dem Fehlertext des Dienstes", arguments: [400, 404, 413, 422])
    func badRequest(_ status: Int) async throws {
        let reply = WP0017Reply.json(Self.serviceError("WP0017 Dienstfehler: Modell fehlt"), status: status)
        for error in [try await streamError(reply).providerError, try await listError(reply) as? ModelProviderError] {
            guard case .badRequest(let text)? = error else {
                Issue.record("erwartet badRequest, erhalten \(String(describing: error))")
                continue
            }
            #expect(text.contains("WP0017 Dienstfehler: Modell fehlt"))
        }
    }

    @Test("17: 5xx → server(code)", arguments: [500, 502, 503])
    func server(_ status: Int) async throws {
        let reply = WP0017Reply.json(Self.serviceError("WP0017 intern"), status: status)
        #expect(try await streamError(reply).providerError == .server(status))
        #expect(try await listError(reply) as? ModelProviderError == .server(status))
    }

    @Test("17: Verbindung abgelehnt und andere Transportfehler → unreachable",
          arguments: [URLError.Code.cannotConnectToHost, .cannotFindHost, .notConnectedToInternet, .timedOut])
    func unreachable(_ code: URLError.Code) async throws {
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

    @Test("17: Transportfehler mitten im Körper → unreachable, bisherige Ereignisse bleiben")
    func transportMidStream() async throws {
        let partial = S.chunk(#"{"role":"assistant"}"#) + S.contentChunk("WP0017 halb")
        let collected = try await streamError(.sse(partial, ending: .fail(URLError(.networkConnectionLost))))
        #expect(collected.normalized == [.text("WP0017 halb")])
        guard case .unreachable? = collected.providerError else {
            Issue.record("erwartet unreachable, erhalten \(String(describing: collected.error))")
            return
        }
    }
}
