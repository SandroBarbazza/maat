import Foundation
import Testing
import MaatCore
import MaatFakes
import MaatMCP

@Suite("WP_0019 Betrieb und Token", .timeLimit(.minutes(1)))
struct WP0019OperationTests {

    private func settings(_ store: InMemoryMaatStore) async throws -> [String: String] {
        var result: [String: String] = [:]
        for setting in try await store.all(AppSetting.self) {
            result[setting.key] = setting.value
        }
        return result
    }

    private func isInvalidInput(_ error: any Error) -> Bool {
        if case .invalidInput? = error as? MaatError { return true }
        return false
    }

    // MARK: Betrieb

    // Verhalten 17.
    @Test("Vorgabe: Dienst aus, startIfEnabled startet nichts")
    func defaultIsDisabled() async throws {
        let fixture = try await WP0019Fixture.make()
        #expect(await fixture.service.status() == .disabled)
        await fixture.service.startIfEnabled()
        #expect(await fixture.service.status() == .disabled)
        #expect(await fixture.listener.startAttempts == 0)
        #expect(await fixture.listener.isRunning == false)
    }

    // Verhalten 18.
    @Test("setEnabled(true) startet auf 8787; die Wahl überlebt einen neuen Dienst")
    func enablePersistsAndStarts() async throws {
        let fixture = try await WP0019Fixture.make()
        try await fixture.service.setEnabled(true)
        #expect(await fixture.listener.startedPorts == [8787])
        #expect(await fixture.listener.isRunning)
        #expect(await fixture.service.status() == .running(port: 8787))
        #expect(try await settings(fixture.store)["mcp.enabled"] != nil)

        let listener = WP0019ListenerDouble()
        let reborn = MaatMCPService(tools: fixture.tools, credentials: fixture.credentials, store: fixture.store, listener: listener)
        #expect(await reborn.status() == .disabled)
        await reborn.startIfEnabled()
        #expect(await listener.startedPorts == [8787])
        #expect(await reborn.status() == .running(port: 8787))
    }

    @Test("setEnabled(true) zweimal: genau ein laufender Listener, Stand stimmt")
    func enableIsIdempotent() async throws {
        let fixture = try await WP0019Fixture.make()
        try await fixture.service.setEnabled(true)
        try await fixture.service.setEnabled(true)
        let starts = await fixture.listener.startAttempts
        let stops = await fixture.listener.stopCount
        #expect(starts - stops == 1)
        #expect(await fixture.listener.isRunning)
        #expect(await fixture.service.status() == .running(port: 8787))
    }

    // Verhalten 21.
    @Test("setEnabled(false) stoppt den Listener; die Wahl bleibt gespeichert")
    func disableStopsAndPersists() async throws {
        let fixture = try await WP0019Fixture.make()
        try await fixture.service.setEnabled(true)
        try await fixture.service.setEnabled(false)
        #expect(await fixture.listener.stopCount >= 1)
        #expect(await fixture.listener.isRunning == false)
        #expect(await fixture.service.status() == .disabled)
        // Wiederholt: ohne Fehler, Stand unverändert.
        try await fixture.service.setEnabled(false)
        #expect(await fixture.service.status() == .disabled)

        let listener = WP0019ListenerDouble()
        let reborn = MaatMCPService(tools: fixture.tools, credentials: fixture.credentials, store: fixture.store, listener: listener)
        await reborn.startIfEnabled()
        #expect(await listener.startAttempts == 0)
        #expect(await reborn.status() == .disabled)
    }

    // Verhalten 19.
    @Test("setPort bei laufendem Dienst: gespeichert und neu gestartet")
    func setPortRestartsRunningService() async throws {
        let fixture = try await WP0019Fixture.make()
        try await fixture.service.setEnabled(true)
        try await fixture.service.setPort(9123)
        #expect(await fixture.listener.startedPorts.last == 9123)
        #expect(await fixture.listener.stopCount >= 1)
        #expect(await fixture.listener.isRunning)
        #expect(await fixture.service.status() == .running(port: 9123))
        #expect(try await settings(fixture.store)["mcp.port"] == "9123")

        let listener = WP0019ListenerDouble()
        let reborn = MaatMCPService(tools: fixture.tools, credentials: fixture.credentials, store: fixture.store, listener: listener)
        await reborn.startIfEnabled()
        #expect(await listener.startedPorts == [9123])
    }

    @Test("setPort bei ausgeschaltetem Dienst: gespeichert, nichts gestartet")
    func setPortWhileDisabled() async throws {
        let fixture = try await WP0019Fixture.make()
        try await fixture.service.setPort(1024)
        #expect(await fixture.listener.startAttempts == 0)
        #expect(await fixture.service.status() == .disabled)
        try await fixture.service.setPort(65535)
        #expect(try await settings(fixture.store)["mcp.port"] == "65535")
        try await fixture.service.setEnabled(true)
        #expect(await fixture.listener.startedPorts == [65535])
        #expect(await fixture.service.status() == .running(port: 65535))
    }

    @Test("Ungültiger Port ergibt invalidInput und ändert nichts", arguments: [0, -1, 80, 1023, 65536, 100_000])
    func invalidPortIsRejected(_ port: Int) async throws {
        let fixture = try await WP0019Fixture.make()
        try await fixture.service.setEnabled(true)
        let startsBefore = await fixture.listener.startAttempts
        let stopsBefore = await fixture.listener.stopCount
        do {
            try await fixture.service.setPort(port)
            Issue.record("Port \(port) wurde angenommen")
        } catch {
            #expect(isInvalidInput(error))
            #expect(!String(describing: error).contains(WP0019.syntheticToken))
        }
        #expect(await fixture.listener.startAttempts == startsBefore)
        #expect(await fixture.listener.stopCount == stopsBefore)
        #expect(await fixture.service.status() == .running(port: 8787))
        #expect(try await settings(fixture.store)["mcp.port"] != String(port))
    }

    // Verhalten 20.
    @Test("Startfehler: Stand failed mit Grund, kein Abbruch, erneuter Versuch möglich")
    func startFailureIsReportedAndRetryable() async throws {
        let fixture = try await WP0019Fixture.make()
        await fixture.listener.failStarts(1)
        try? await fixture.service.setEnabled(true)
        guard case .failed(let reason) = await fixture.service.status() else {
            Issue.record("Stand ist nicht failed")
            return
        }
        #expect(!reason.isEmpty)
        #expect(!reason.contains(WP0019.syntheticToken))
        #expect(await fixture.listener.isRunning == false)

        try await fixture.service.setEnabled(true)
        #expect(await fixture.listener.startAttempts == 2)
        #expect(await fixture.listener.isRunning)
        #expect(await fixture.service.status() == .running(port: 8787))
    }

    @Test("Startfehler beim App-Start: startIfEnabled meldet failed ohne Abbruch")
    func startIfEnabledFailureIsReported() async throws {
        let fixture = try await WP0019Fixture.make()
        try await fixture.service.setEnabled(true)
        let listener = WP0019ListenerDouble()
        await listener.failStarts(1)
        let reborn = MaatMCPService(tools: fixture.tools, credentials: fixture.credentials, store: fixture.store, listener: listener)
        await reborn.startIfEnabled()
        #expect(await listener.startAttempts == 1)
        guard case .failed(let reason) = await reborn.status() else {
            Issue.record("Stand ist nicht failed")
            return
        }
        #expect(!reason.isEmpty)
    }

    @Test("Der Listener erhält nur den Port; Start und Stopp nur über den Dienst")
    func listenerReceivesOnlyConfiguredPort() async throws {
        let fixture = try await WP0019Fixture.make()
        try await fixture.service.setEnabled(true)
        try await fixture.service.setPort(8788)
        try await fixture.service.setEnabled(false)
        let ports = await fixture.listener.startedPorts
        #expect(ports.allSatisfy { (1024...65535).contains($0) })
        #expect(ports.first == 8787)
        #expect(ports.last == 8788)
        #expect(await fixture.listener.isRunning == false)
    }

    // MARK: Token

    // Verhalten 22.
    @Test("accessToken: mindestens 43 Zeichen Base64-URL, stabil, im Eintrag mcp.bearer")
    func accessTokenShapeAndStability() async throws {
        let fixture = try await WP0019Fixture.make(presetToken: nil)
        let token = try await fixture.service.accessToken()
        #expect(token.count >= 43)
        #expect(WP0019.isBase64URL(token))
        #expect(!token.contains("="))
        #expect(try await fixture.service.accessToken() == token)
        #expect(try await fixture.credentials.secret(for: WP0019.tokenAccount) == token)
        #expect(await fixture.credentials.accounts() == [WP0019.tokenAccount])
    }

    @Test("Zwei Dienste mit getrennten Speichern erhalten verschiedene Token")
    func separateServicesGetDistinctTokens() async throws {
        let first = try await WP0019Fixture.make(presetToken: nil)
        let second = try await WP0019Fixture.make(presetToken: nil)
        let a = try await first.service.accessToken()
        let b = try await second.service.accessToken()
        #expect(a != b)
    }

    @Test("Ein gespeichertes Token wird übernommen, auch von einem neuen Dienst")
    func storedTokenIsReused() async throws {
        let fixture = try await WP0019Fixture.make()
        #expect(try await fixture.service.accessToken() == WP0019.syntheticToken)
        let reborn = MaatMCPService(
            tools: fixture.tools, credentials: fixture.credentials, store: fixture.store, listener: WP0019ListenerDouble()
        )
        #expect(try await reborn.accessToken() == WP0019.syntheticToken)
    }

    @Test("regenerateToken liefert jedes Mal ein neues Token und speichert es")
    func regenerateProducesFreshTokens() async throws {
        let fixture = try await WP0019Fixture.make(presetToken: nil)
        var seen: Set<String> = [try await fixture.service.accessToken()]
        for _ in 0..<3 {
            let fresh = try await fixture.service.regenerateToken()
            #expect(fresh.count >= 43)
            #expect(WP0019.isBase64URL(fresh))
            #expect(!seen.contains(fresh))
            seen.insert(fresh)
            #expect(try await fixture.service.accessToken() == fresh)
            #expect(try await fixture.credentials.secret(for: WP0019.tokenAccount) == fresh)
        }
        #expect(await fixture.credentials.accounts() == [WP0019.tokenAccount])
    }

    @Test("regenerateToken ohne vorhandenes Token legt eines an")
    func regenerateWithoutExistingToken() async throws {
        let fixture = try await WP0019Fixture.make(presetToken: nil)
        let token = try await fixture.service.regenerateToken()
        #expect(token.count >= 43)
        #expect(try await fixture.credentials.secret(for: WP0019.tokenAccount) == token)
    }

    // Verhalten 6.
    @Test("Das Token steht in keiner Antwort, keinem Stand und keinem Datensatz")
    func tokenNeverLeaks() async throws {
        let fixture = try await WP0019Fixture.make(presetToken: nil)
        await fixture.tools.setOutcome(WP0019.notAllowedOutcome, for: "maat_list_deadlines")
        await fixture.tools.setOutcome(WP0019.proposalOutcome, for: "maat_propose_create_task")
        try await fixture.service.setEnabled(true)
        let token = try await fixture.service.accessToken()
        try await fixture.service.setPort(9001)
        try? await fixture.service.setPort(1)

        var responses: [HTTPExchangeResponse] = []
        responses.append(await fixture.service.handle(WP0019.initializeRequest(token: token)))
        responses.append(await fixture.service.handle(WP0019.post(
            WP0019.rpcNotification(method: "notifications/initialized"), token: token, protocolVersion: true
        )))
        responses.append(await fixture.service.handle(WP0019.toolsListRequest(token: token)))
        responses.append(await fixture.service.handle(WP0019.toolsCallRequest(
            token: token, name: "maat_list_deadlines", arguments: .object(["day": .string("2026-12-08")])
        )))
        responses.append(await fixture.service.handle(WP0019.toolsCallRequest(
            token: token, name: "maat_propose_create_task", arguments: .object(["title": .string("x")]), id: "call-2"
        )))
        responses.append(await fixture.service.handle(WP0019.post(Data("{".utf8), token: token)))
        responses.append(await fixture.service.handle(WP0019.post(
            WP0019.rpc(id: "u", method: "maat/unknown"), token: token, protocolVersion: true
        )))
        responses.append(await fixture.service.handle(WP0019.initializeRequest(token: token, extraHeaders: ["origin": "https://evil.example"])))
        responses.append(await fixture.service.handle(WP0019.initializeRequest(token: String(token.dropLast()))))
        responses.append(await fixture.service.handle(WP0019.post(WP0019.initializeBody(), token: token, path: "/x")))
        responses.append(await fixture.service.handle(WP0019.post(WP0019.initializeBody(), token: token, method: "GET")))
        responses.append(await fixture.service.handle(WP0019.post(Data(repeating: 0x20, count: WP0019.mib + 1), token: token)))
        for response in responses {
            #expect(!WP0019.responseContains(response, token))
            #expect(!WP0019.responseContains(response, String(token.prefix(16))))
        }

        let status = await fixture.service.status()
        #expect(!String(describing: status).contains(token))

        let journal = try await fixture.store.journal(after: 0)
        for entry in journal {
            let payload = String(decoding: entry.payload ?? Data(), as: UTF8.self)
            #expect(!payload.contains(token))
        }
        for setting in try await fixture.store.all(AppSetting.self) {
            #expect(!setting.value.contains(token))
            #expect(!setting.key.contains(token))
        }
        #expect(await fixture.credentials.accounts() == [WP0019.tokenAccount])
    }

    @Test("Startfehler und Portfehler enthalten das Token nicht")
    func errorsDoNotContainToken() async throws {
        let fixture = try await WP0019Fixture.make(presetToken: nil)
        let token = try await fixture.service.accessToken()
        await fixture.listener.failStarts(1)
        do {
            try await fixture.service.setEnabled(true)
        } catch {
            #expect(!String(describing: error).contains(token))
        }
        #expect(!String(describing: await fixture.service.status()).contains(token))
        do {
            try await fixture.service.setPort(70_000)
            Issue.record("Port 70000 wurde angenommen")
        } catch {
            #expect(!String(describing: error).contains(token))
        }
    }
}
