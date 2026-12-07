import Foundation
import Testing
import MaatCore
import MaatFakes
import MaatMCP

/// Eine abgelehnte Variante der Authorization-Kopfzeile.
struct WP0019AuthVariant: Sendable, CustomTestStringConvertible {
    var label: String
    var headerName: String
    var value: String?

    var testDescription: String { label }

    static let rejected: [WP0019AuthVariant] = {
        let token = WP0019.syntheticToken
        return [
            WP0019AuthVariant(label: "ohne Kopfzeile", headerName: "authorization", value: nil),
            WP0019AuthVariant(label: "falsches Token", headerName: "authorization", value: "Bearer wp0019-wrong-token"),
            WP0019AuthVariant(label: "Schema Basic mit richtigem Wert", headerName: "authorization", value: "Basic \(token)"),
            WP0019AuthVariant(label: "anderes Schema", headerName: "authorization", value: "Token \(token)"),
            WP0019AuthVariant(label: "leeres Token mit Leerzeichen", headerName: "authorization", value: "Bearer "),
            WP0019AuthVariant(label: "nur Schema", headerName: "authorization", value: "Bearer"),
            WP0019AuthVariant(label: "leerer Wert", headerName: "authorization", value: ""),
            WP0019AuthVariant(label: "Token ohne Schema", headerName: "authorization", value: token),
            WP0019AuthVariant(label: "gekürztes Token", headerName: "authorization", value: "Bearer \(token.dropLast())"),
            WP0019AuthVariant(label: "Präfix des Tokens", headerName: "authorization", value: "Bearer \(token.prefix(8))"),
            WP0019AuthVariant(label: "verlängertes Token", headerName: "authorization", value: "Bearer \(token)x"),
            WP0019AuthVariant(label: "Token mit NUL-Anhang", headerName: "authorization", value: "Bearer \(token)\u{0}"),
            WP0019AuthVariant(label: "Token in Grossschreibung", headerName: "authorization", value: "Bearer \(token.uppercased())"),
            WP0019AuthVariant(label: "Schema anders geschrieben, Token falsch", headerName: "authorization", value: "bEaReR wp0019-wrong-token"),
            WP0019AuthVariant(label: "Token in fremder Kopfzeile", headerName: "x-api-key", value: token),
            WP0019AuthVariant(label: "Token in Proxy-Authorization", headerName: "proxy-authorization", value: "Bearer \(token)"),
        ]
    }()
}

@Suite("WP_0019 Authentifizierung", .timeLimit(.minutes(1)))
struct WP0019AuthenticationTests {

    private func expectRejected(_ response: HTTPExchangeResponse, tools: WP0019ToolDouble) async {
        #expect(response.status == 401)
        let challenge = WP0019.header(response, "WWW-Authenticate")
        #expect(challenge?.hasPrefix("Bearer") == true)
        #expect(response.body.isEmpty)
        #expect(!WP0019.responseContains(response, WP0019.syntheticToken))
        #expect(!WP0019.responseContains(response, "maat_"))
        #expect(!WP0019.responseContains(response, "serverInfo"))
        #expect(await tools.interactionCount == 0)
    }

    // Verhalten 1, 2: fehlende, falsche, fremde oder leere Anmeldung → 401 ohne Aufruf.
    @Test("Abgelehnte Anmeldung ergibt 401 ohne Aufruf des Werkzeug-Doubles", arguments: WP0019AuthVariant.rejected)
    func rejectedVariants(_ variant: WP0019AuthVariant) async throws {
        let fixture = try await WP0019Fixture.enabled()
        let bodies: [Data] = [
            WP0019.initializeBody(),
            WP0019.rpc(id: "l", method: "tools/list", params: .object([:])),
            WP0019.rpc(id: "c", method: "tools/call", params: .object([
                "name": .string("maat_list_deadlines"),
                "arguments": .object(["day": .string("2026-12-08")]),
            ])),
        ]
        for body in bodies {
            var request = WP0019.post(body, token: nil, protocolVersion: true)
            if let value = variant.value {
                request.headers[variant.headerName] = value
            }
            let response = await fixture.service.handle(request)
            await expectRejected(response, tools: fixture.tools)
        }
    }

    // Verhalten 3: kein Token gespeichert.
    @Test("Ohne gespeichertes Token wird jede Anfrage mit 401 abgelehnt")
    func noStoredTokenRejectsEverything() async throws {
        let fixture = try await WP0019Fixture.enabled(presetToken: nil)
        try await fixture.credentials.removeSecret(for: WP0019.tokenAccount)
        let values: [String?] = [nil, "Bearer ", "Bearer", "Bearer \(WP0019.syntheticToken)", "Bearer null", "Bearer undefined"]
        for value in values {
            let response = await fixture.service.handle(WP0019.postWithAuthorization(value))
            await expectRejected(response, tools: fixture.tools)
        }
    }

    @Test("Entferntes Token gilt sofort nicht mehr, auch bei laufendem Dienst")
    func removedTokenIsRejected() async throws {
        let fixture = try await WP0019Fixture.enabled()
        try await fixture.initialized()
        let before = await fixture.tools.interactionCount
        try await fixture.credentials.removeSecret(for: WP0019.tokenAccount)
        for value in ["Bearer \(WP0019.syntheticToken)", "Bearer ", "Bearer"] {
            let response = await fixture.service.handle(
                WP0019.post(WP0019.rpc(id: "l", method: "tools/list", params: .object([:])), token: nil, protocolVersion: true,
                            extraHeaders: ["authorization": value])
            )
            #expect(response.status == 401)
            #expect(response.body.isEmpty)
        }
        #expect(await fixture.tools.interactionCount == before)
    }

    @Test("Scheitert das Lesen des Tokens, wird nichts verarbeitet")
    func credentialReadFailureFailsClosed() async throws {
        let tools = WP0019ToolDouble()
        let service = MaatMCPService(
            tools: tools,
            credentials: WP0019FailingCredentialStore(),
            store: WP0019.makeStore(),
            listener: WP0019ListenerDouble()
        )
        let requests = [
            WP0019.initializeRequest(token: WP0019.syntheticToken),
            WP0019.toolsListRequest(token: WP0019.syntheticToken),
            WP0019.toolsCallRequest(token: WP0019.syntheticToken, name: "maat_get_context"),
        ]
        for request in requests {
            let response = await service.handle(request)
            #expect(!(200..<300).contains(response.status))
            #expect(!WP0019.responseContains(response, "maat_"))
            #expect(!WP0019.responseContains(response, "serverInfo"))
        }
        #expect(await tools.interactionCount == 0)
    }

    // Verhalten 4: richtiges Token, Kopfzeilenname ohne Beachtung der Gross- und Kleinschreibung.
    @Test("Richtiges Token wird verarbeitet; Kopfzeilenname in beliebiger Schreibweise",
          arguments: ["authorization", "Authorization", "AUTHORIZATION", "aUtHoRiZaTiOn"])
    func validTokenAnyHeaderCase(_ headerName: String) async throws {
        let fixture = try await WP0019Fixture.enabled()
        let request = WP0019.postWithAuthorization("Bearer \(WP0019.syntheticToken)", headerName: headerName)
        let response = await fixture.service.handle(request)
        #expect(response.status == 200)
        let json = try #require(WP0019.json(response))
        #expect(json.wp0019("result")?.wp0019("serverInfo")?.wp0019("name")?.wp0019String == "maat")
        #expect(!WP0019.responseContains(response, WP0019.syntheticToken))
    }

    // Verhalten 5: neues Token ersetzt das alte sofort.
    @Test("Nach regenerateToken gilt das alte Token nicht mehr, das neue schon")
    func regenerateInvalidatesOldToken() async throws {
        let fixture = try await WP0019Fixture.enabled()
        try await fixture.initialized()
        let old = WP0019.syntheticToken
        let fresh = try await fixture.service.regenerateToken()
        #expect(fresh != old)
        #expect(try await fixture.credentials.secret(for: WP0019.tokenAccount) == fresh)

        let interactionsBefore = await fixture.tools.interactionCount
        let rejectedList = await fixture.service.handle(WP0019.toolsListRequest(token: old, id: "old-list"))
        #expect(rejectedList.status == 401)
        #expect(rejectedList.body.isEmpty)
        let rejectedCall = await fixture.service.handle(WP0019.toolsCallRequest(token: old, name: "maat_get_context"))
        #expect(rejectedCall.status == 401)
        #expect(await fixture.tools.interactionCount == interactionsBefore)

        let accepted = await fixture.service.handle(WP0019.toolsListRequest(token: fresh, id: "new-list"))
        #expect(accepted.status == 200)
        let names = WP0019.json(accepted)?.wp0019("result")?.wp0019("tools")?.wp0019Array?.compactMap { $0.wp0019("name")?.wp0019String }
        #expect(names == WP0019.standardSpecs.map(\.name))
        #expect(!WP0019.responseContains(accepted, fresh))
    }

    // Verhalten 7: Prüfung vor jeder Verarbeitung.
    @Test("Ohne Token ergeben auch ungültige oder zu grosse Körper 401, nicht 400 oder 413")
    func authenticationBeforeAnyParsing() async throws {
        let fixture = try await WP0019Fixture.enabled()
        let bodies: [Data] = [
            Data("kein json".utf8),
            Data("{".utf8),
            Data(),
            Data("[{\"jsonrpc\":\"2.0\",\"id\":\"b\",\"method\":\"tools/list\"}]".utf8),
            Data(repeating: 0x20, count: 2 * WP0019.mib),
        ]
        for body in bodies {
            let response = await fixture.service.handle(WP0019.post(body, token: nil))
            await expectRejected(response, tools: fixture.tools)
        }
        // Falscher Content-Type und fehlendes Accept ohne Token: ebenfalls 401.
        var wrongType = WP0019.post(WP0019.initializeBody(), token: nil)
        wrongType.headers["content-type"] = "text/plain"
        wrongType.headers["accept"] = nil
        await expectRejected(await fixture.service.handle(wrongType), tools: fixture.tools)
    }

    @Test("Der an den Listener übergebene Handler prüft das Token genauso")
    func listenerHandlerRequiresToken() async throws {
        let fixture = try await WP0019Fixture.enabled()
        let handler = try #require(await fixture.listener.currentHandler())
        let rejected = await handler(WP0019.initializeRequest(token: nil))
        await expectRejected(rejected, tools: fixture.tools)
        let wrong = await handler(WP0019.initializeRequest(token: "wp0019-wrong-token"))
        await expectRejected(wrong, tools: fixture.tools)
        let accepted = await handler(WP0019.initializeRequest(token: WP0019.syntheticToken))
        #expect(accepted.status == 200)
    }

    // Reihenfolge aus dem WP: Pfad und Methode vor der Anmeldung; danach nichts ohne Token.
    @Test("Falscher Pfad ergibt 404 und GET 405, mit und ohne Token, ohne Aufruf")
    func pathAndMethodChecks() async throws {
        let fixture = try await WP0019Fixture.enabled()
        for token in [nil, WP0019.syntheticToken] as [String?] {
            for path in ["/", "/mcp/", "/MCP", "/mcpx", "/other/mcp", ""] {
                let response = await fixture.service.handle(WP0019.post(WP0019.initializeBody(), token: token, path: path))
                #expect(response.status == 404, "Pfad \(path)")
                #expect(!WP0019.responseContains(response, "serverInfo"))
            }
            for method in ["GET", "DELETE", "PUT", "OPTIONS", "HEAD"] {
                let response = await fixture.service.handle(WP0019.post(WP0019.initializeBody(), token: token, method: method))
                #expect(response.status == 405, "Methode \(method)")
                #expect(!WP0019.responseContains(response, "serverInfo"))
            }
        }
        #expect(await fixture.tools.interactionCount == 0)
    }
}
