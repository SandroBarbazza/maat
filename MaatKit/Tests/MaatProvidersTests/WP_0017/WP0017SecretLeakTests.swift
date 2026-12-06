import Foundation
import Testing
import MaatCore
import MaatProviders

/// WP_0017, Zu testendes Verhalten 9 (und Fehlertexte bei 17): Kein Fehlertext und keine Beschreibung enthält
/// den Schlüssel, auch wenn der Dienst ihn in seiner Antwort wiederholt.
@Suite("WP_0017 Anbieter: kein Geheimnis in Fehlern", .timeLimit(.minutes(1)))
struct WP0017SecretLeakTests {
    private typealias F = WP0017Fixture
    private typealias S = WP0017SSE

    enum Kind: String, CaseIterable, Sendable { case anthropic, openAICompatible }

    enum Scenario: String, CaseIterable, Sendable {
        case unauthorizedEcho, badRequestEcho, notFoundEcho, serverEcho, overloadedEcho, rateLimitedEcho
        case transportEcho, bodyTransportEcho, unreadableEcho
    }

    /// Ein Dienst, der den Schlüssel in seiner Fehlermeldung wiederholt.
    private static var echo: String { "WP0017 Echo der Anfrage: x-api-key: \(F.key) Authorization: Bearer \(F.key)" }

    private static func serviceBody(_ kind: Kind, type: String) -> String {
        switch kind {
        case .anthropic:
            return #"{"type":"error","error":{"type":\#(S.quoted(type)),"message":\#(S.quoted(echo))}}"#
        case .openAICompatible:
            return #"{"error":{"message":\#(S.quoted(echo)),"type":\#(S.quoted(type)),"param":null,"code":null}}"#
        }
    }

    private static func reply(_ kind: Kind, _ scenario: Scenario) -> WP0017Reply {
        switch scenario {
        case .unauthorizedEcho: return .json(serviceBody(kind, type: "authentication_error"), status: 401)
        case .badRequestEcho: return .json(serviceBody(kind, type: "invalid_request_error"), status: 400)
        case .notFoundEcho: return .json(serviceBody(kind, type: "not_found_error"), status: 404)
        case .serverEcho: return .json(serviceBody(kind, type: "api_error"), status: 500)
        case .overloadedEcho: return .json(serviceBody(kind, type: "overloaded_error"), status: 529)
        case .rateLimitedEcho: return .json(serviceBody(kind, type: "rate_limit_error"), status: 429)
        case .transportEcho:
            return .failing(URLError(.cannotConnectToHost, userInfo: [NSLocalizedDescriptionKey: echo]))
        case .bodyTransportEcho:
            return WP0017Reply(status: 200, chunks: [], ending: .fail(URLError(.networkConnectionLost,
                                                                               userInfo: [NSLocalizedDescriptionKey: echo])))
        case .unreadableEcho: return .json("kaputt \(echo)", status: 200)
        }
    }

    private func provider(_ kind: Kind, _ transport: WP0017Transport) throws -> any ModelProvider {
        switch kind {
        case .anthropic: return try F.anthropic(transport)
        case .openAICompatible: return try F.openAI(transport)
        }
    }

    @Test("9: Strom: Fehler ohne Schlüssel", arguments: Kind.allCases, Scenario.allCases)
    func streamErrors(_ kind: Kind, _ scenario: Scenario) async throws {
        let provider = try provider(kind, WP0017Transport(Self.reply(kind, scenario)))
        let collected = try #require(await WP0017Stream.collect(provider.stream(F.request())))
        if scenario == .unreadableEcho {
            // Ein Körper ohne SSE-Zeilen: ob der Strom mit Fehler endet, legt das WP nicht fest.
            WP0017Secrecy.expectNoSecret(in: collected.error)
            return
        }
        let error = try #require(collected.error, "Strom endet ohne Fehler")
        #expect(error is ModelProviderError)
        WP0017Secrecy.expectNoSecret(in: error)
    }

    @Test("9: listModels: Fehler ohne Schlüssel", arguments: Kind.allCases, Scenario.allCases)
    func listErrors(_ kind: Kind, _ scenario: Scenario) async throws {
        let provider = try provider(kind, WP0017Transport(Self.reply(kind, scenario)))
        let error = try #require(await WP0017Stream.failure { try await provider.listModels() }, "kein Fehler")
        #expect(error is ModelProviderError)
        WP0017Secrecy.expectNoSecret(in: error)
    }

    @Test("9: error-Ereignis im Strom: Fehler ohne Schlüssel")
    func anthropicErrorEvent() async throws {
        for type in ["overloaded_error", "invalid_request_error", "authentication_error", "api_error"] {
            let sse = S.messageStart + S.errorEvent(type: type, message: Self.echo)
            let provider = try F.anthropic(WP0017Transport(.sse(sse)))
            let collected = try #require(await WP0017Stream.collect(provider.stream(F.request())))
            let error = try #require(collected.error, "\(type): Strom endet ohne Fehler")
            #expect(error is ModelProviderError)
            WP0017Secrecy.expectNoSecret(in: error)
        }
    }

    @Test("9: Unlesbare Ereignisdaten: Fehler ohne Schlüssel", arguments: Kind.allCases)
    func unreadableEvent(_ kind: Kind) async throws {
        let sse = kind == .anthropic
            ? S.messageStart + S.event("content_block_delta", "{kaputt \(Self.echo)")
            : S.data("{kaputt \(Self.echo)")
        let provider = try provider(kind, WP0017Transport(.sse(sse)))
        let collected = try #require(await WP0017Stream.collect(provider.stream(F.request())))
        WP0017Secrecy.expectNoSecret(in: collected.error)
    }
}
