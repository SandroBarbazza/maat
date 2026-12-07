import Foundation
import Testing
@_spi(UserInterface) import MaatCore
import MaatFakes
import MaatMCP

/// Dienst über dem echten `ModelGateway` (WP_0016) und der In-Memory-Welt (P10).
private struct WP0019World {
    let apple: InMemoryAppleData
    let store: InMemoryMaatStore
    let proposals: ProposalService
    let gateway: ModelGateway
    let service: MaatMCPService

    static let listID = "wp0019-list"
    static let agent = "WP0019Agent"

    static func make(allowed: Set<ModelAction>) async throws -> WP0019World {
        let clock = TestClock(Date(timeIntervalSince1970: 1_796_630_400))
        let ids = SequentialIDGenerator()
        let apple = InMemoryAppleData(clock: clock)
        await apple.addCalendar(AppleCalendar(
            id: listID,
            sourceID: "wp0019-source",
            sourceTitle: "Synthetische Quelle",
            entity: .reminder,
            title: "Synthetische Liste",
            allowsModifications: true
        ))
        await apple.setDefaultCalendar(listID, for: .reminder)
        await apple.setAccess(.fullAccess, for: .reminder)
        await apple.setAccess(.fullAccess, for: .event)
        let store = InMemoryMaatStore(deviceID: "wp0019-device", clock: clock)

        let registry = ItemRegistry(apple: apple, store: store, clock: clock, ids: ids)
        let series = SeriesService(apple: apple, store: store, clock: clock, ids: ids)
        let engine = PlanningEngine(apple: apple, store: store, clock: clock, ids: ids, series: series)
        let operations = PlanningOperations(apple: apple, store: store, registry: registry, reading: engine, clock: clock, ids: ids)
        let rescheduling = RescheduleService(reading: engine, apple: apple, settings: .standard, clock: clock, ids: ids)
        let timer = TimerService(store: store, registry: registry, reading: engine, rescheduling: rescheduling, clock: clock, ids: ids)
        let proposals = ProposalService(
            store: store, reading: engine, writing: operations, rescheduling: rescheduling, clock: clock, ids: ids
        )
        let gateway = ModelGateway(
            reading: engine, time: timer, rescheduling: rescheduling, proposals: proposals, clock: clock, ids: ids
        )
        if !allowed.isEmpty {
            try await proposals.setPolicy(ModelAccessPolicy(
                id: ModelAccessPolicy.singletonID,
                allowedCalendarIDs: [listID],
                allowedActions: allowed,
                updatedAt: clock.now()
            ))
        }
        let credentials = InMemoryCredentialStore()
        try await credentials.setSecret(WP0019.syntheticToken, for: WP0019.tokenAccount)
        let service = MaatMCPService(tools: gateway, credentials: credentials, store: store, listener: WP0019ListenerDouble())
        try await service.setEnabled(true)

        let initialize = await service.handle(WP0019.initializeRequest(token: WP0019.syntheticToken, userAgent: agent))
        try #require(initialize.status == 200)
        _ = await service.handle(WP0019.post(
            WP0019.rpcNotification(method: "notifications/initialized"),
            token: WP0019.syntheticToken, userAgent: agent, protocolVersion: true
        ))
        return WP0019World(apple: apple, store: store, proposals: proposals, gateway: gateway, service: service)
    }

    func call(_ name: String, _ arguments: JSONValue, id: String) async -> HTTPExchangeResponse {
        await service.handle(WP0019.toolsCallRequest(
            token: WP0019.syntheticToken, name: name, arguments: arguments, id: id, userAgent: WP0019World.agent
        ))
    }

    func toolNames() async -> [String] {
        let response = await service.handle(WP0019.toolsListRequest(token: WP0019.syntheticToken))
        return WP0019.json(response)?.wp0019("result")?.wp0019("tools")?.wp0019Array?
            .compactMap { $0.wp0019("name")?.wp0019String } ?? []
    }
}

@Suite("WP_0019 Integration mit dem Modell-Gateway (P10)", .timeLimit(.minutes(1)))
struct WP0019GatewayIntegrationTests {

    private func structured(_ response: HTTPExchangeResponse) -> JSONValue? {
        WP0019.json(response)?.wp0019("result")?.wp0019("structuredContent")
    }

    // Verhalten 10 über dem echten Gateway.
    @Test("Leere Freigabe: tools/list nennt nur maat_get_context")
    func emptyPolicyListsOnlyContext() async throws {
        let world = try await WP0019World.make(allowed: [])
        #expect(await world.toolNames() == ["maat_get_context"])
    }

    // Verhalten 14 über dem echten Gateway.
    @Test("Nicht freigegebenes Werkzeug: not_allowed mit isError, HTTP 200, nichts gelesen")
    func deniedToolIsNotAllowed() async throws {
        let world = try await WP0019World.make(allowed: [])
        let response = await world.call("maat_list_deadlines", .object(["day": .string("2026-12-08")]), id: "deny-1")
        #expect(response.status == 200)
        let result = WP0019.json(response)?.wp0019("result")
        #expect(result?.wp0019("isError")?.wp0019Bool == true)
        #expect(structured(response)?.wp0019("error")?.wp0019("code")?.wp0019String == "not_allowed")
        #expect(structured(response)?.wp0019("deadlines") == nil)
    }

    // Verhalten 12 und 13 (P10).
    @Test("Schreibwerkzeug über MCP: Vorschlag mit Herkunft MCP, Apple unverändert, Status nach Bestätigung confirmed")
    func proposalFlowViaMCP() async throws {
        let world = try await WP0019World.make(allowed: [.readReminders, .proposeCreate])
        let names = await world.toolNames()
        #expect(names.contains("maat_propose_create_task"))
        #expect(names.contains("maat_get_proposal_status"))
        #expect(await world.apple.storedReminders().isEmpty)
        let writesBefore = await world.apple.writeCount()

        // Ziel ausdrücklich über den Handle der freigegebenen Liste (Regel für das Standardziel offen, O7).
        let sources = await world.call("maat_list_sources", .object([:]), id: "src-1")
        let listHandle = try #require(
            structured(sources)?.wp0019("sources")?.wp0019Array?
                .first { $0.wp0019("type")?.wp0019String == "list" }?
                .wp0019("id")?.wp0019String
        )

        let title = "Synthetische MCP-Aufgabe"
        let created = await world.call(
            "maat_propose_create_task",
            .object(["title": .string(title), "list_id": .string(listHandle)]),
            id: "p-1"
        )
        #expect(created.status == 200)
        #expect(WP0019.json(created)?.wp0019("result")?.wp0019("isError")?.wp0019Bool != true)
        #expect(structured(created)?.wp0019("status")?.wp0019String == "confirmation_pending")
        let proposalText = try #require(structured(created)?.wp0019("proposal_id")?.wp0019String)
        let proposalUUID = try #require(UUID(uuidString: proposalText))
        let proposalID = MaatID(proposalUUID)

        // Nichts geändert vor der Bestätigung.
        #expect(await world.apple.storedReminders().isEmpty)
        #expect(await world.apple.writeCount() == writesBefore)

        // Vorschlag mit Herkunft MCP im Speicher.
        let stored = try await world.store.all(Proposal.self)
        #expect(stored.count == 1)
        #expect(stored.first?.id == proposalID)
        #expect(stored.first?.origin == .mcp(clientName: WP0019World.agent))
        #expect(stored.first?.status == .pending)

        let pendingStatus = await world.call("maat_get_proposal_status", .object(["proposal_id": .string(proposalText)]), id: "s-1")
        #expect(structured(pendingStatus)?.wp0019("status")?.wp0019String == "confirmation_pending")
        #expect(await world.apple.storedReminders().isEmpty)

        // Bestätigung durch die App.
        let review = try await world.proposals.review(proposalID)
        _ = try await world.proposals.confirm(
            proposalID,
            selected: Set(review.proposal.actions.map(\.id)),
            replacing: [:],
            reviewToken: review.reviewToken,
            by: UserConfirmation()
        )

        let confirmedStatus = await world.call("maat_get_proposal_status", .object(["proposal_id": .string(proposalText)]), id: "s-2")
        #expect(confirmedStatus.status == 200)
        #expect(structured(confirmedStatus)?.wp0019("status")?.wp0019String == "confirmed")
        let reminders = await world.apple.storedReminders()
        #expect(reminders.count == 1)
        #expect(reminders.first?.title == title)
    }
}
