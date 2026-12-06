import Foundation
import Testing
import MaatCore
import MaatFakes
import MaatUI

/// Test-Double für `MCPControlling`: `MaatMCPService` liegt in MaatMCP, das MaatUITests nicht einbindet.
private actor WP0001MCPDouble: MCPControlling {
    func status() async -> MCPStatus { .disabled }
    func setEnabled(_ enabled: Bool) async throws {}
    func setPort(_ port: Int) async throws {}
    func accessToken() async throws -> String { "wp0001-token" }
    func regenerateToken() async throws -> String { "wp0001-token-2" }
}

@Suite("WP_0001 C14 AppEnvironment")
@MainActor
struct WP0001AppEnvironmentTests {
    private static let base = Date(timeIntervalSince1970: 1_796_626_800)   // 2026-12-07 07:00 UTC

    private static func makeEnvironment(isDemo: Bool, startupIssue: String?) -> (AppEnvironment, TestClock) {
        let clock = TestClock(base)
        let ids = SequentialIDGenerator()
        let apple = InMemoryAppleData(clock: clock)
        let store = InMemoryMaatStore(deviceID: "wp0001-device", clock: clock)
        let credentials = InMemoryCredentialStore()
        let factory = ScriptedProviderFactory(provider: ScriptedModelProvider(models: [], turns: []))
        let registry = ItemRegistry(apple: apple, store: store, clock: clock, ids: ids)
        let series = SeriesService(apple: apple, store: store, clock: clock, ids: ids)
        let engine = PlanningEngine(apple: apple, store: store, clock: clock, ids: ids, series: series)
        let operations = PlanningOperations(apple: apple, store: store, registry: registry, reading: engine,
                                            clock: clock, ids: ids)
        let reschedule = RescheduleService(reading: engine, apple: apple, settings: .standard, clock: clock, ids: ids)
        let timer = TimerService(store: store, registry: registry, reading: engine, rescheduling: reschedule,
                                 clock: clock, ids: ids)
        let proposals = ProposalService(store: store, reading: engine, writing: operations, rescheduling: reschedule,
                                        clock: clock, ids: ids)
        let gateway = ModelGateway(reading: engine, time: timer, rescheduling: reschedule, proposals: proposals,
                                   clock: clock, ids: ids)
        let providers = ProviderSettingsService(store: store, credentials: credentials, factory: factory, ids: ids)
        let chat = ChatService(store: store, settings: providers, credentials: credentials, factory: factory,
                               tools: gateway, policy: proposals, clock: clock, ids: ids)
        let environment = AppEnvironment(
            reading: engine, writing: operations, timer: timer, time: timer, rescheduling: reschedule,
            proposals: proposals, policy: proposals, chat: chat, providers: providers, mcp: WP0001MCPDouble(),
            clock: clock, isDemo: isDemo, startupIssue: startupIssue
        )
        return (environment, clock)
    }

    @Test("Lässt sich aus Stub-Diensten und In-Memory-Ports vollständig erzeugen")
    func buildsFromStubs() {
        let (environment, clock) = Self.makeEnvironment(isDemo: true, startupIssue: "WP0001 Hinweis")
        #expect(environment.isDemo)
        #expect(environment.startupIssue == "WP0001 Hinweis")
        #expect(environment.clock.now() == clock.now())
        #expect(environment.clock.now() == Self.base)
    }

    @Test("Ohne Demo und ohne Startproblem")
    func buildsWithoutIssue() {
        let (environment, _) = Self.makeEnvironment(isDemo: false, startupIssue: nil)
        #expect(!environment.isDemo)
        #expect(environment.startupIssue == nil)
    }
}
