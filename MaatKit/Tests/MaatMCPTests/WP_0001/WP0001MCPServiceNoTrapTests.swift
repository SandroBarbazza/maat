import Foundation
import Testing
import MaatCore
import MaatFakes
import MaatMCP

/// Test-Double für `HTTPListening`: merkt sich Aufrufe, öffnet keinen Port.
private actor WP0001ListenerDouble: HTTPListening {
    private(set) var startedPorts: [Int] = []
    private(set) var stopCount = 0

    func start(port: Int, handler: @escaping @Sendable (HTTPExchangeRequest) async -> HTTPExchangeResponse) async throws {
        startedPorts.append(port)
    }

    func stop() async {
        stopCount += 1
    }
}

/// Test-Double für `ModelToolHandling`: keine Werkzeuge, jeder Aufruf ist ein Fehler.
private struct WP0001ToolsDouble: ModelToolHandling {
    func tools() async -> [ToolSpec] { [] }

    func call(_ call: ToolCall, origin: ToolOrigin) async -> ToolOutcome {
        ToolOutcome(content: .object(["error": .object(["code": .string("unavailable"), "message": .string("WP0001")])]),
                    isError: true, sourceTags: [], proposalID: nil)
    }
}

/// Punkt 13 «Kein Abbruch» für `MaatMCPService` mit Test-Double; `LoopbackHTTPListener` wird nie gestartet.
@Suite("WP_0001 Kein Abbruch: MaatMCPService", .timeLimit(.minutes(1)))
struct WP0001MCPServiceNoTrapTests {
    private static let base = Date(timeIntervalSince1970: 1_796_626_800)   // 2026-12-07 07:00 UTC

    private static func request(headers: [String: String], method: String = "POST", path: String = "/mcp") -> HTTPExchangeRequest {
        let body = #"{"jsonrpc":"2.0","id":1,"method":"tools/list","params":{}}"#
        return HTTPExchangeRequest(method: method, path: path, headers: headers, body: Data(body.utf8))
    }

    @Test("Alle öffentlichen Aufrufe kehren zurück")
    func service() async {
        let clock = TestClock(Self.base)
        let service = MaatMCPService(
            tools: WP0001ToolsDouble(),
            credentials: InMemoryCredentialStore(),
            store: InMemoryMaatStore(deviceID: "wp0001-device", clock: clock),
            listener: WP0001ListenerDouble()
        )
        _ = await service.status()
        await service.startIfEnabled()
        _ = await service.handle(Self.request(headers: [:]))
        _ = await service.handle(Self.request(headers: ["Authorization": "Bearer wp0001-falsch", "User-Agent": "WP0001"]))
        _ = await service.handle(Self.request(headers: [:], method: "GET", path: "/anders"))
        await WP0001Probe.returns("accessToken") { try await service.accessToken() }
        await WP0001Probe.returns("regenerateToken") { try await service.regenerateToken() }
        await WP0001Probe.returns("setPort") { try await service.setPort(18_787) }
        await WP0001Probe.returns("setEnabled true") { try await service.setEnabled(true) }
        _ = await service.status()
        await service.startIfEnabled()
        _ = await service.handle(Self.request(headers: [:]))
        await WP0001Probe.returns("setEnabled false") { try await service.setEnabled(false) }
        _ = await service.status()
    }
}
