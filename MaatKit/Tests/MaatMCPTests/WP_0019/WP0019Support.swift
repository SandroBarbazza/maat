import Foundation
import Testing
import MaatCore
import MaatFakes
import MaatMCP

// Gemeinsame Hilfen der Tests von WP_0019. Alle Daten sind synthetisch; kein Test öffnet
// einen Port, startet `LoopbackHTTPListener` oder berührt Keychain, Netz oder Apple-Daten.

// MARK: - Double für ModelToolHandling

struct WP0019RecordedCall: Sendable, Equatable {
    var call: ToolCall
    var origin: ToolOrigin
}

/// Werkzeug-Double: liefert vorgegebene Werkzeuge und Antworten und zeichnet jeden Aufruf auf.
actor WP0019ToolDouble: ModelToolHandling {
    private var specs: [ToolSpec]
    private var outcomes: [String: ToolOutcome] = [:]
    private(set) var toolsCount = 0
    private(set) var calls: [WP0019RecordedCall] = []

    init(specs: [ToolSpec] = WP0019.standardSpecs) {
        self.specs = specs
    }

    func setSpecs(_ specs: [ToolSpec]) {
        self.specs = specs
    }

    func setOutcome(_ outcome: ToolOutcome, for name: String) {
        outcomes[name] = outcome
    }

    /// Anzahl aller Zugriffe auf das Double (`tools()` und `call`).
    var interactionCount: Int {
        toolsCount + calls.count
    }

    func tools() async -> [ToolSpec] {
        toolsCount += 1
        return specs
    }

    func call(_ call: ToolCall, origin: ToolOrigin) async -> ToolOutcome {
        calls.append(WP0019RecordedCall(call: call, origin: origin))
        if let outcome = outcomes[call.name] {
            return outcome
        }
        return ToolOutcome(
            content: .object(["error": .object([
                "code": .string("unknown_id"),
                "message": .string("synthetische Fehlerantwort"),
            ])]),
            isError: true,
            sourceTags: []
        )
    }
}

// MARK: - Double für HTTPListening

/// Listener-Double: öffnet nie einen Port, zeichnet `start` und `stop` auf und hält den Handler.
actor WP0019ListenerDouble: HTTPListening {
    struct StartFailure: Error, Equatable {}

    private(set) var startedPorts: [Int] = []
    private(set) var stopCount = 0
    private(set) var isRunning = false
    private var handler: (@Sendable (HTTPExchangeRequest) async -> HTTPExchangeResponse)?
    private var failNextStarts = 0

    /// Die nächsten `count` Startversuche scheitern (z. B. Port belegt).
    func failStarts(_ count: Int) {
        failNextStarts = count
    }

    var startAttempts: Int {
        startedPorts.count
    }

    func currentHandler() -> (@Sendable (HTTPExchangeRequest) async -> HTTPExchangeResponse)? {
        handler
    }

    func start(port: Int, handler: @escaping @Sendable (HTTPExchangeRequest) async -> HTTPExchangeResponse) async throws {
        startedPorts.append(port)
        if failNextStarts > 0 {
            failNextStarts -= 1
            isRunning = false
            throw StartFailure()
        }
        self.handler = handler
        isRunning = true
    }

    func stop() async {
        stopCount += 1
        isRunning = false
        handler = nil
    }
}

// MARK: - Credential-Store, der beim Lesen scheitert

actor WP0019FailingCredentialStore: CredentialStore {
    struct ReadFailure: Error {}

    func secret(for account: String) async throws -> String? {
        throw ReadFailure()
    }

    func setSecret(_ secret: String, for account: String) async throws {
        throw ReadFailure()
    }

    func removeSecret(for account: String) async throws {
        throw ReadFailure()
    }
}

// MARK: - Aufbau

struct WP0019Fixture {
    let tools: WP0019ToolDouble
    let credentials: InMemoryCredentialStore
    let store: InMemoryMaatStore
    let listener: WP0019ListenerDouble
    let service: MaatMCPService

    /// Neuer Dienst. `presetToken` wird als `mcp.bearer` hinterlegt (synthetisch).
    static func make(
        presetToken: String? = WP0019.syntheticToken,
        tools: WP0019ToolDouble = WP0019ToolDouble(),
        credentials: InMemoryCredentialStore = InMemoryCredentialStore(),
        store: InMemoryMaatStore? = nil,
        listener: WP0019ListenerDouble = WP0019ListenerDouble()
    ) async throws -> WP0019Fixture {
        let resolvedStore = store ?? WP0019.makeStore()
        if let presetToken {
            try await credentials.setSecret(presetToken, for: WP0019.tokenAccount)
        }
        let service = MaatMCPService(tools: tools, credentials: credentials, store: resolvedStore, listener: listener)
        return WP0019Fixture(tools: tools, credentials: credentials, store: resolvedStore, listener: listener, service: service)
    }

    /// Wie `make`, danach `setEnabled(true)`.
    static func enabled(
        presetToken: String? = WP0019.syntheticToken,
        tools: WP0019ToolDouble = WP0019ToolDouble()
    ) async throws -> WP0019Fixture {
        let fixture = try await make(presetToken: presetToken, tools: tools)
        try await fixture.service.setEnabled(true)
        return fixture
    }

    /// `initialize` und `notifications/initialized` mit gültigem Token.
    func initialized(token: String = WP0019.syntheticToken, userAgent: String? = WP0019.userAgent) async throws {
        let response = await service.handle(WP0019.initializeRequest(token: token, userAgent: userAgent))
        try #require(response.status == 200)
        let notification = await service.handle(WP0019.post(
            WP0019.rpcNotification(method: "notifications/initialized"),
            token: token,
            userAgent: userAgent,
            protocolVersion: true
        ))
        try #require(notification.status == 202 || notification.status == 200)
    }
}

// MARK: - Anfragen und Antworten

enum WP0019 {
    static let tokenAccount = "mcp.bearer"
    /// Offensichtlich synthetisches Platzhalter-Token, kein Geheimnis.
    static let syntheticToken = "wp0019-synthetic-placeholder-token-0123456789AB"
    static let userAgent = "WP0019SyntheticClient"
    static let protocolVersion = "2025-06-18"
    static let mib = 1_048_576

    static func makeStore() -> InMemoryMaatStore {
        InMemoryMaatStore(deviceID: "wp0019-device", clock: TestClock(Date(timeIntervalSince1970: 1_796_000_000)))
    }

    static let emptyObjectSchema: JSONValue = .object([
        "type": .string("object"),
        "properties": .object([:]),
        "additionalProperties": .bool(false),
    ])

    static let contextSpec = ToolSpec(
        name: "maat_get_context",
        description: "Synthetische Beschreibung: Zeit und Zeitzone.",
        inputSchema: emptyObjectSchema,
        isWrite: false,
        requires: []
    )

    static let deadlinesSpec = ToolSpec(
        name: "maat_list_deadlines",
        description: "Synthetische Beschreibung: Abgaben eines Tages.",
        inputSchema: .object([
            "type": .string("object"),
            "properties": .object(["day": .object(["type": .string("string")])]),
            "required": .array([.string("day")]),
            "additionalProperties": .bool(false),
        ]),
        isWrite: false,
        requires: [.readReminders]
    )

    static let createTaskSpec = ToolSpec(
        name: "maat_propose_create_task",
        description: "Synthetische Beschreibung: Aufgabe vorschlagen.",
        inputSchema: .object([
            "type": .string("object"),
            "properties": .object([
                "title": .object(["type": .string("string")]),
                "estimate_minutes": .object(["type": .string("integer"), "minimum": .number(1)]),
            ]),
            "required": .array([.string("title")]),
            "additionalProperties": .bool(false),
        ]),
        isWrite: true,
        requires: [.proposeCreate]
    )

    static let standardSpecs = [contextSpec, deadlinesSpec, createTaskSpec]

    static let readOutcome = ToolOutcome(
        content: .object([
            "day": .string("2026-12-08"),
            "deadlines": .array([.object([
                "id": .string("h-synthetic-1"),
                "title": .string("Synthetische Abgabe"),
                "due": .string("2026-12-08"),
                "kind": .string("task"),
                "areas": .array([]),
                "completed": .bool(false),
            ])]),
        ]),
        isError: false,
        sourceTags: ["list:synthetic"]
    )

    static let proposalID = MaatID(UUID(uuid: (0x19, 0, 0, 0, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 0, 0x01)))

    static let proposalOutcome = ToolOutcome(
        content: .object([
            "status": .string("confirmation_pending"),
            "proposal_id": .string(proposalID.description),
            "preview": .object(["actions": .array([])]),
        ]),
        isError: false,
        sourceTags: [],
        proposalID: proposalID
    )

    static let notAllowedOutcome = ToolOutcome(
        content: .object(["error": .object([
            "code": .string("not_allowed"),
            "message": .string("Synthetisch: nicht freigegeben."),
        ])]),
        isError: true,
        sourceTags: []
    )

    static func encode(_ value: JSONValue) -> Data {
        (try? JSONEncoder().encode(value)) ?? Data()
    }

    static func rpc(id: String, method: String, params: JSONValue? = nil) -> Data {
        var object: [String: JSONValue] = [
            "jsonrpc": .string("2.0"),
            "id": .string(id),
            "method": .string(method),
        ]
        if let params {
            object["params"] = params
        }
        return encode(.object(object))
    }

    static func rpcNotification(method: String) -> Data {
        encode(.object(["jsonrpc": .string("2.0"), "method": .string(method)]))
    }

    static func initializeBody(id: String = "init-1") -> Data {
        rpc(id: id, method: "initialize", params: .object([
            "protocolVersion": .string(protocolVersion),
            "capabilities": .object([:]),
            "clientInfo": .object([
                "name": .string("wp0019-client-info"),
                "version": .string("0.0.1"),
            ]),
        ]))
    }

    /// POST /mcp mit Kopfzeilen in Kleinschreibung, wie sie `HTTPWire.parse` liefert.
    static func post(
        _ body: Data,
        token: String?,
        userAgent: String? = WP0019.userAgent,
        protocolVersion: Bool = false,
        extraHeaders: [String: String] = [:],
        method: String = "POST",
        path: String = "/mcp"
    ) -> HTTPExchangeRequest {
        var headers: [String: String] = [
            "host": "127.0.0.1:8787",
            "content-type": "application/json",
            "accept": "application/json, text/event-stream",
            "content-length": String(body.count),
        ]
        if let token {
            headers["authorization"] = "Bearer \(token)"
        }
        if let userAgent {
            headers["user-agent"] = userAgent
        }
        if protocolVersion {
            headers["mcp-protocol-version"] = WP0019.protocolVersion
        }
        for (name, value) in extraHeaders {
            headers[name] = value
        }
        return HTTPExchangeRequest(method: method, path: path, headers: headers, body: body)
    }

    /// Anfrage mit frei gesetzter Authorization-Kopfzeile (nil = keine).
    static func postWithAuthorization(_ authorization: String?, headerName: String = "authorization", body: Data = initializeBody()) -> HTTPExchangeRequest {
        var request = post(body, token: nil)
        if let authorization {
            request.headers[headerName] = authorization
        }
        return request
    }

    static func initializeRequest(token: String?, userAgent: String? = WP0019.userAgent, extraHeaders: [String: String] = [:]) -> HTTPExchangeRequest {
        post(initializeBody(), token: token, userAgent: userAgent, extraHeaders: extraHeaders)
    }

    static func toolsListRequest(token: String?, id: String = "list-1", extraHeaders: [String: String] = [:]) -> HTTPExchangeRequest {
        post(rpc(id: id, method: "tools/list", params: .object([:])), token: token, protocolVersion: true, extraHeaders: extraHeaders)
    }

    static func toolsCallRequest(
        token: String?,
        name: String,
        arguments: JSONValue = .object([:]),
        id: String = "call-1",
        userAgent: String? = WP0019.userAgent
    ) -> HTTPExchangeRequest {
        post(
            rpc(id: id, method: "tools/call", params: .object(["name": .string(name), "arguments": arguments])),
            token: token,
            userAgent: userAgent,
            protocolVersion: true
        )
    }

    static func json(_ response: HTTPExchangeResponse) -> JSONValue? {
        try? JSONDecoder().decode(JSONValue.self, from: response.body)
    }

    static func header(_ response: HTTPExchangeResponse, _ name: String) -> String? {
        response.headers.first { $0.key.lowercased() == name.lowercased() }?.value
    }

    static func bodyText(_ response: HTTPExchangeResponse) -> String {
        String(decoding: response.body, as: UTF8.self)
    }

    /// Enthält die Antwort (Körper oder Kopfzeilen) die Zeichenkette?
    static func responseContains(_ response: HTTPExchangeResponse, _ needle: String) -> Bool {
        if bodyText(response).contains(needle) { return true }
        return response.headers.contains { $0.key.contains(needle) || $0.value.contains(needle) }
    }

    static func isBase64URL(_ text: String) -> Bool {
        let allowed = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")
        return !text.isEmpty && text.allSatisfy { allowed.contains($0) }
    }
}

extension JSONValue {
    func wp0019(_ key: String) -> JSONValue? {
        if case .object(let object) = self { return object[key] }
        return nil
    }

    var wp0019String: String? {
        if case .string(let value) = self { return value }
        return nil
    }

    var wp0019Array: [JSONValue]? {
        if case .array(let value) = self { return value }
        return nil
    }

    var wp0019Bool: Bool? {
        if case .bool(let value) = self { return value }
        return nil
    }

    var wp0019Number: Double? {
        if case .number(let value) = self { return value }
        return nil
    }
}
