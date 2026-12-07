import Foundation
import MaatApple
import MaatCore
import MaatFakes
import MaatKeychain
import MaatMCP
import MaatPersistence
import MaatProviders
import MaatUI

/// Ergebnis der Komposition: Fassaden für die Oberfläche und der Start im Hintergrund.
@MainActor struct Composed {
    let environment: AppEnvironment
    let bootstrap: @Sendable () async -> Void
}

/// Kompositionswurzel. `--demo` → In-Memory-Welt (L5); sonst echte Adapter.
/// Bricht nie ab: Scheitert das Öffnen des Speichers, läuft die App mit `InMemoryMaatStore`
/// und `startupIssue`.
enum Composition {
    static let keychainService = "ch.sandrobarbazza.maat"

    @MainActor static func make(arguments: [String]) -> Composed {
        let clock = SystemClock()
        let ids = RandomIDGenerator()
        if arguments.contains("--demo") {
            return makeDemo(clock: clock, ids: ids)
        }
        return makeLive(clock: clock, ids: ids)
    }

    @MainActor private static func makeLive(clock: SystemClock, ids: RandomIDGenerator) -> Composed {
        let apple = EventKitAppleData()
        let store: any MaatStore
        var startupIssue: String?
        var sync: FolderSyncService?
        do {
            let persistent = try SwiftDataMaatStore(storeURL: storeURL(), clock: clock)
            store = persistent
            // Abgleich nur über den geöffneten Speicher (L39); sonst bleibt `DisabledSync`.
            sync = FolderSyncService(store: persistent, merging: persistent, folder: FileSyncFolder(), clock: clock)
        } catch {
            store = InMemoryMaatStore(deviceID: "ohne-speicher", clock: clock)
            startupIssue = "Der Speicher von maat konnte nicht geöffnet werden. Änderungen an maat-Daten gehen beim Beenden verloren."
        }
        return assemble(
            apple: apple,
            store: store,
            credentials: KeychainCredentialStore(service: keychainService),
            providerFactory: ProviderFactory(),
            listener: LoopbackHTTPListener(),
            clock: clock,
            ids: ids,
            isDemo: false,
            startupIssue: startupIssue,
            sync: startupIssue == nil ? sync : nil,
            prepare: nil
        )
    }

    @MainActor private static func makeDemo(clock: SystemClock, ids: RandomIDGenerator) -> Composed {
        let world = DemoWorld(clock: clock, ids: ids)
        return assemble(
            apple: world.apple,
            store: world.store,
            credentials: world.credentials,
            providerFactory: world.providerFactory,
            listener: DisabledHTTPListener(),
            clock: clock,
            ids: ids,
            isDemo: true,
            startupIssue: nil,
            sync: nil,
            prepare: {
                try? await world.seed()
            }
        )
    }

    /// Verdrahtung in der Reihenfolge aus WP_0001, Punkt 9: ItemRegistry, SeriesService,
    /// PlanningEngine, PlanningOperations, RescheduleService, TimerService, ProposalService,
    /// ModelGateway, ProviderSettingsService, ChatService, MaatMCPService, AppEnvironment.
    /// `sync` ist nur im Live-Modus mit geöffnetem Speicher gesetzt (WP_0022); sonst `DisabledSync`.
    @MainActor private static func assemble(
        apple: any AppleDataPort,
        store: any MaatStore,
        credentials: any CredentialStore,
        providerFactory: any ModelProviderFactory,
        listener: any HTTPListening,
        clock: any MaatClock,
        ids: any IDGenerating,
        isDemo: Bool,
        startupIssue: String?,
        sync: FolderSyncService?,
        prepare: (@Sendable () async -> Void)?
    ) -> Composed {
        let registry = ItemRegistry(apple: apple, store: store, clock: clock, ids: ids)
        let series = SeriesService(apple: apple, store: store, clock: clock, ids: ids)
        let engine = PlanningEngine(apple: apple, store: store, clock: clock, ids: ids, series: series)
        let operations = PlanningOperations(
            apple: apple,
            store: store,
            registry: registry,
            reading: engine,
            clock: clock,
            ids: ids
        )
        let rescheduling = RescheduleService(
            reading: engine,
            apple: apple,
            settings: .standard,
            clock: clock,
            ids: ids
        )
        let timer = TimerService(
            store: store,
            registry: registry,
            reading: engine,
            rescheduling: rescheduling,
            clock: clock,
            ids: ids
        )
        let proposals = ProposalService(
            store: store,
            reading: engine,
            writing: operations,
            rescheduling: rescheduling,
            clock: clock,
            ids: ids
        )
        let gateway = ModelGateway(
            reading: engine,
            time: timer,
            rescheduling: rescheduling,
            proposals: proposals,
            clock: clock,
            ids: ids
        )
        let providerSettings = ProviderSettingsService(
            store: store,
            credentials: credentials,
            factory: providerFactory,
            ids: ids
        )
        let chat = ChatService(
            store: store,
            settings: providerSettings,
            credentials: credentials,
            factory: providerFactory,
            tools: gateway,
            policy: proposals,
            clock: clock,
            ids: ids
        )
        let mcp = MaatMCPService(tools: gateway, credentials: credentials, store: store, listener: listener)
        let environment = AppEnvironment(
            reading: engine,
            writing: operations,
            timer: timer,
            time: timer,
            rescheduling: rescheduling,
            proposals: proposals,
            policy: proposals,
            chat: chat,
            providers: providerSettings,
            mcp: mcp,
            clock: clock,
            isDemo: isDemo,
            startupIssue: startupIssue,
            sync: sync ?? DisabledSync()
        )
        let bootstrap: @Sendable () async -> Void = {
            if let prepare {
                await prepare()
            }
            await engine.start()
            await mcp.startIfEnabled()
            if let sync {
                await sync.start()
            }
        }
        return Composed(environment: environment, bootstrap: bootstrap)
    }

    /// `~/Library/Application Support/maat/maat.store` (L4).
    private static func storeURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
                .appendingPathComponent("Library/Application Support", isDirectory: true)
        return base
            .appendingPathComponent("maat", isDirectory: true)
            .appendingPathComponent("maat.store", isDirectory: false)
    }
}

/// Listener für den Demo-Modus: kein Netz (L5).
private struct DisabledHTTPListener: HTTPListening {
    func start(port: Int, handler: @escaping @Sendable (HTTPExchangeRequest) async -> HTTPExchangeResponse) async throws {
        throw MaatError.unavailable("Im Demo-Modus ist der MCP-Dienst nicht verfügbar.")
    }

    func stop() async {}
}
