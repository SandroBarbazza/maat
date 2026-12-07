import Foundation
import Testing
@_spi(UserInterface) import MaatCore
import MaatFakes
import MaatMCP

// WP_0020, P10 MCP-Weg, Dienstseite. Echte Fachdienste wie in `Composition.assemble` über der
// In-Memory-Welt, dazu `MaatMCPService` mit einem Listener-Double, das nie einen Port öffnet.
// Nur synthetische Daten; das Zugriffstoken entsteht im In-Memory-Schlüsselspeicher.

/// Listener-Double: öffnet nie einen Port.
actor WP0020ListenerDouble: HTTPListening {
    private(set) var isRunning = false

    func start(port: Int, handler: @escaping @Sendable (HTTPExchangeRequest) async -> HTTPExchangeResponse) async throws {
        isRunning = true
    }

    func stop() async {
        isRunning = false
    }
}

struct WP0020MCPWorld {
    static let studyList = AppleCalendar(
        id: "wp20-studium", sourceID: "wp20-lokal", sourceTitle: "Lokal", entity: .reminder,
        title: "Studium", allowsModifications: true
    )
    static let homeList = AppleCalendar(
        id: "wp20-haushalt", sourceID: "wp20-lokal", sourceTitle: "Lokal", entity: .reminder,
        title: "Haushalt", allowsModifications: true
    )
    static let privateCalendar = AppleCalendar(
        id: "wp20-privat", sourceID: "wp20-lokal", sourceTitle: "Lokal", entity: .event,
        title: "Privat", allowsModifications: true
    )
    static let userAgent = "WP0020SyntheticClient"
    static let protocolVersion = "2025-06-18"

    let clock: TestClock
    let apple: InMemoryAppleData
    let store: InMemoryMaatStore
    let engine: PlanningEngine
    let proposals: ProposalService
    let gateway: ModelGateway
    let service: MaatMCPService

    static func make() async throws -> WP0020MCPWorld {
        var components = DateComponents()
        components.year = 2026
        components.month = 12
        components.day = 7
        components.hour = 8
        let clock = TestClock(try #require(TestClock.zurich.date(from: components)))
        let ids = SequentialIDGenerator()
        let apple = InMemoryAppleData(clock: clock)
        for calendar in [studyList, homeList, privateCalendar] {
            await apple.addCalendar(calendar)
        }
        await apple.setDefaultCalendar(homeList.id, for: .reminder)
        await apple.setDefaultCalendar(privateCalendar.id, for: .event)
        let store = InMemoryMaatStore(deviceID: "wp20-mac", clock: clock)
        let credentials = InMemoryCredentialStore()

        let registry = ItemRegistry(apple: apple, store: store, clock: clock, ids: ids)
        let series = SeriesService(apple: apple, store: store, clock: clock, ids: ids)
        let engine = PlanningEngine(apple: apple, store: store, clock: clock, ids: ids, series: series)
        let operations = PlanningOperations(apple: apple, store: store, registry: registry, reading: engine, clock: clock, ids: ids)
        let rescheduling = RescheduleService(reading: engine, apple: apple, settings: .standard, clock: clock, ids: ids)
        let timer = TimerService(store: store, registry: registry, reading: engine, rescheduling: rescheduling, clock: clock, ids: ids)
        let proposals = ProposalService(store: store, reading: engine, writing: operations, rescheduling: rescheduling, clock: clock, ids: ids)
        let gateway = ModelGateway(reading: engine, time: timer, rescheduling: rescheduling, proposals: proposals, clock: clock, ids: ids)
        let service = MaatMCPService(tools: gateway, credentials: credentials, store: store, listener: WP0020ListenerDouble())
        return WP0020MCPWorld(
            clock: clock, apple: apple, store: store, engine: engine,
            proposals: proposals, gateway: gateway, service: service
        )
    }

    // MARK: HTTP und JSON-RPC

    static func encode(_ value: JSONValue) -> Data {
        (try? JSONEncoder().encode(value)) ?? Data()
    }

    static func post(_ body: JSONValue, token: String?, protocolHeader: Bool = true) -> HTTPExchangeRequest {
        let data = encode(body)
        var headers: [String: String] = [
            "host": "127.0.0.1:8787",
            "content-type": "application/json",
            "accept": "application/json, text/event-stream",
            "content-length": String(data.count),
            "user-agent": userAgent,
        ]
        if let token {
            headers["authorization"] = "Bearer \(token)"
        }
        if protocolHeader {
            headers["mcp-protocol-version"] = protocolVersion
        }
        return HTTPExchangeRequest(method: "POST", path: "/mcp", headers: headers, body: data)
    }

    static func rpc(id: String, method: String, params: JSONValue) -> JSONValue {
        .object(["jsonrpc": .string("2.0"), "id": .string(id), "method": .string(method), "params": params])
    }

    func initialize(token: String) async throws {
        let response = await service.handle(Self.post(Self.rpc(id: "init-1", method: "initialize", params: .object([
            "protocolVersion": .string(Self.protocolVersion),
            "capabilities": .object([:]),
            "clientInfo": .object(["name": .string("wp0020-client"), "version": .string("0.0.1")]),
        ])), token: token, protocolHeader: false))
        try #require(response.status == 200)
        let notification = await service.handle(Self.post(
            .object(["jsonrpc": .string("2.0"), "method": .string("notifications/initialized")]),
            token: token
        ))
        try #require(notification.status == 202 || notification.status == 200)
    }

    func callTool(_ name: String, _ arguments: [String: JSONValue], token: String?, id: String) async -> HTTPExchangeResponse {
        await service.handle(Self.post(
            Self.rpc(id: id, method: "tools/call", params: .object(["name": .string(name), "arguments": .object(arguments)])),
            token: token
        ))
    }

    /// `result.structuredContent` einer Werkzeugantwort.
    static func structured(_ response: HTTPExchangeResponse) -> JSONValue? {
        guard let json = try? JSONDecoder().decode(JSONValue.self, from: response.body) else { return nil }
        return json.wp0020MCP("result")?.wp0020MCP("structuredContent")
    }
}

extension JSONValue {
    func wp0020MCP(_ key: String) -> JSONValue? {
        if case .object(let object) = self { return object[key] }
        return nil
    }

    var wp0020MCPString: String? {
        if case .string(let value) = self { return value }
        return nil
    }
}

@Suite("WP_0020 P10 MCP Dienstseite")
struct WP0020MCPServiceTests {
    // P10 MCP, Dienstseite: Aufruf eines schreibenden Werkzeugs über `MaatMCPService.handle` mit
    // Token ergibt «Bestätigung ausstehend»; der Vorschlag steht mit Herkunft MCP im Speicher, der
    // Apple-Bestand ist unverändert; nach Bestätigung über `ProposalService.confirm` genau eine
    // Änderung und Status «bestätigt» über `maat_get_proposal_status`; ohne Token 401.
    @Test("P10 MCP: Vorschlag ausstehend, genau eine Änderung nach Bestätigung, ohne Token 401", .timeLimit(.minutes(1)))
    func mcpWriteNeedsConfirmation() async throws {
        let title = "Prüfung anmelden"
        let world = try await WP0020MCPWorld.make()
        try await world.proposals.setPolicy(ModelAccessPolicy(
            id: ModelAccessPolicy.singletonID,
            allowedCalendarIDs: [WP0020MCPWorld.studyList.id],
            allowedActions: [.readReminders, .proposeCreate],
            updatedAt: world.clock.now()
        ))
        _ = try await world.engine.refresh()
        try await world.service.setEnabled(true)
        let token = try await world.service.accessToken()
        try await world.initialize(token: token)

        // Handle der freigegebenen Liste.
        let sourcesResponse = await world.callTool("maat_list_sources", [:], token: token, id: "call-quellen")
        #expect(sourcesResponse.status == 200)
        guard case .array(let sources)? = WP0020MCPWorld.structured(sourcesResponse)?.wp0020MCP("sources") else {
            Issue.record("keine Quellenliste")
            return
        }
        let handle = try #require(sources.first { $0.wp0020MCP("title")?.wp0020MCPString == "Studium" }?.wp0020MCP("id")?.wp0020MCPString)

        let writesBefore = await world.apple.writeCount()
        let response = await world.callTool("maat_propose_create_task", [
            "title": .string(title),
            "list_id": .string(handle),
            "due": .string("2026-12-11"),
        ], token: token, id: "call-schreiben")
        #expect(response.status == 200)
        let content = try #require(WP0020MCPWorld.structured(response))
        #expect(content.wp0020MCP("status")?.wp0020MCPString == "confirmation_pending")
        let proposalText = try #require(content.wp0020MCP("proposal_id")?.wp0020MCPString)
        let proposalID = MaatID(try #require(UUID(uuidString: proposalText)))

        // Vorschlag mit Herkunft MCP im Speicher, Apple-Bestand unverändert.
        let stored = try #require(try await world.store.get(Proposal.self, id: proposalID))
        #expect(stored.status == .pending)
        if case .mcp = stored.origin {} else {
            Issue.record("Herkunft ist nicht MCP")
        }
        #expect(await world.apple.writeCount() == writesBefore)
        #expect(await world.apple.storedReminders().filter { $0.title == title }.isEmpty)

        // Ohne Token: 401, nichts entsteht.
        let unauthorized = await world.callTool("maat_propose_create_task", [
            "title": .string("Ohne Token"),
            "list_id": .string(handle),
        ], token: nil, id: "call-ohne-token")
        #expect(unauthorized.status == 401)
        let statusWithoutToken = await world.callTool(
            "maat_get_proposal_status", ["proposal_id": .string(proposalText)], token: nil, id: "call-status-ohne-token"
        )
        #expect(statusWithoutToken.status == 401)
        #expect(try await world.store.all(Proposal.self).count == 1)

        // Bestätigung über ProposalService.confirm: genau eine Änderung.
        let review = try await world.proposals.review(proposalID)
        let confirmed = try await world.proposals.confirm(
            proposalID,
            selected: Set(review.proposal.actions.map(\.id)),
            replacing: [:],
            reviewToken: review.reviewToken,
            by: UserConfirmation()
        )
        #expect(confirmed.status == .confirmed)
        let created = await world.apple.storedReminders().filter { $0.title == title }
        #expect(created.count == 1)
        #expect(created.first?.key.calendarID == WP0020MCPWorld.studyList.id)
        #expect(await world.apple.writeCount() == writesBefore + 1)

        let statusResponse = await world.callTool(
            "maat_get_proposal_status", ["proposal_id": .string(proposalText)], token: token, id: "call-status"
        )
        #expect(statusResponse.status == 200)
        #expect(WP0020MCPWorld.structured(statusResponse)?.wp0020MCP("status")?.wp0020MCPString == "confirmed")
    }
}
