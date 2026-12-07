import Foundation
import Testing
import MaatCore
import MaatFakes
import MaatUI

// Testkomposition von WP_0020: verdrahtet die echten Fachdienste in der Reihenfolge von
// `Composition.assemble` über der In-Memory-Welt. Nur synthetische Daten.
//
// Abweichungen von der Kompositionswurzel, bewusst und nur für Determinismus bzw. Target-Grenzen:
// - `engine.start()` wird nicht aufgerufen; jedes «Laden» ist ein explizites `engine.refresh()`.
//   Hintergrundladen auf Änderungssignale würde die Reihenfolge von Uhr und Ladevorgang (z. B. die
//   60-s-Bestätigung einer Löschung) vom Scheduler abhängig machen.
// - Statt `MaatMCPService` steht `MCPControllingDouble` aus Support (MaatUITests kennt MaatMCP nicht);
//   der MCP-Weg über `MaatMCPService.handle` liegt in MaatMCPTests/WP_0020.
// - Statt `ScriptedProviderFactory` steht `WP0020ProviderFactory` (liefert ebenfalls einen
//   `ScriptedModelProvider`), damit die Züge nach dem Aufbau mit bekannten Handles gesetzt werden.

enum WP0020Time {
    static let calendar = TestClock.zurich

    /// Lokale Zeit in Europe/Zurich.
    static func at(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) throws -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        components.minute = minute
        components.second = 0
        return try #require(calendar.date(from: components))
    }

    /// Fälligkeit ohne Uhrzeit: lokaler Tagesbeginn.
    static func dayDue(_ year: Int, _ month: Int, _ day: Int) throws -> DueDate {
        DueDate(date: try at(year, month, day), hasTime: false)
    }

    static func dayKey(_ date: Date) -> DayKey {
        DayKey(date, calendar: calendar)
    }

    /// Montag, 7. Dezember 2026, 08:00 — Ausgangszeit aller Szenarien.
    static func reference() throws -> Date {
        try at(2026, 12, 7, 8, 0)
    }
}

/// Alle Dienste wie in `Composition.assemble`, über `InMemoryAppleData`, `InMemoryMaatStore`,
/// `InMemoryCredentialStore`, `TestClock` und `SequentialIDGenerator`.
@MainActor
final class WP0020World {
    static let source = "wp20-lokal"
    static let inbox = AppleCalendar(
        id: "wp20-erinnerungen", sourceID: source, sourceTitle: "Lokal", entity: .reminder,
        title: "Erinnerungen", allowsModifications: true
    )
    static let studyList = AppleCalendar(
        id: "wp20-studium", sourceID: source, sourceTitle: "Lokal", entity: .reminder,
        title: "Studium", allowsModifications: true
    )
    static let homeList = AppleCalendar(
        id: "wp20-haushalt", sourceID: source, sourceTitle: "Lokal", entity: .reminder,
        title: "Haushalt", allowsModifications: true
    )
    static let privateCalendar = AppleCalendar(
        id: "wp20-privat", sourceID: source, sourceTitle: "Lokal", entity: .event,
        title: "Privat", allowsModifications: true
    )
    static let lectureCalendar = AppleCalendar(
        id: "wp20-vorlesungen", sourceID: source, sourceTitle: "Lokal", entity: .event,
        title: "Vorlesungen", allowsModifications: true
    )
    static let studyCalendar = AppleCalendar(
        id: "wp20-studium-termine", sourceID: source, sourceTitle: "Lokal", entity: .event,
        title: "Studium Termine", allowsModifications: true
    )

    // Gemeinsam über einen «Neustart» hinweg.
    let clock: TestClock
    let ids: SequentialIDGenerator
    let apple: InMemoryAppleData
    let store: InMemoryMaatStore
    let credentials: InMemoryCredentialStore
    let providerFactory: WP0020ProviderFactory

    // Je Start neu.
    let registry: ItemRegistry
    let series: SeriesService
    let engine: PlanningEngine
    let operations: PlanningOperations
    let rescheduling: RescheduleService
    let timer: TimerService
    let proposals: ProposalService
    let gateway: ModelGateway
    let providerSettings: ProviderSettingsService
    let chat: ChatService
    let mcp: MCPControllingDouble
    let environment: AppEnvironment
    let navigation: NavigationModel

    private init(
        clock: TestClock,
        ids: SequentialIDGenerator,
        apple: InMemoryAppleData,
        store: InMemoryMaatStore,
        credentials: InMemoryCredentialStore,
        providerFactory: WP0020ProviderFactory
    ) {
        self.clock = clock
        self.ids = ids
        self.apple = apple
        self.store = store
        self.credentials = credentials
        self.providerFactory = providerFactory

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
        let mcp = MCPControllingDouble()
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
            isDemo: false,
            startupIssue: nil
        )
        self.registry = registry
        self.series = series
        self.engine = engine
        self.operations = operations
        self.rescheduling = rescheduling
        self.timer = timer
        self.proposals = proposals
        self.gateway = gateway
        self.providerSettings = providerSettings
        self.chat = chat
        self.mcp = mcp
        self.environment = environment
        self.navigation = NavigationModel(today: DayKey(clock.now(), calendar: clock.calendar))
    }

    /// Apple-Bestand mit Listen und Kalendern; Standardliste «Erinnerungen», Standardkalender
    /// «Privat». `prepareApple` legt Einträge an, die schon vor der ersten Nutzung bestehen.
    static func make(
        rollMode: ReminderRollMode = .spawnsNext,
        prepareApple: (InMemoryAppleData) async throws -> Void = { _ in }
    ) async throws -> WP0020World {
        let clock = TestClock(try WP0020Time.reference())
        let ids = SequentialIDGenerator()
        let apple = InMemoryAppleData(clock: clock)
        for calendar in [inbox, studyList, homeList, privateCalendar, lectureCalendar, studyCalendar] {
            await apple.addCalendar(calendar)
        }
        await apple.setDefaultCalendar(inbox.id, for: .reminder)
        await apple.setDefaultCalendar(privateCalendar.id, for: .event)
        await apple.setReminderRollMode(rollMode)
        try await prepareApple(apple)
        return WP0020World(
            clock: clock,
            ids: ids,
            apple: apple,
            store: InMemoryMaatStore(deviceID: "wp20-mac", clock: clock),
            credentials: InMemoryCredentialStore(),
            providerFactory: WP0020ProviderFactory(provider: ScriptedModelProvider(models: [], turns: []))
        )
    }

    /// «Neustart»: alle Dienste und View-Modelle neu über demselben Speicher und Apple-Bestand.
    func restarted() -> WP0020World {
        WP0020World(
            clock: clock,
            ids: ids,
            apple: apple,
            store: store,
            credentials: credentials,
            providerFactory: providerFactory
        )
    }

    // MARK: Ablauf

    /// Ein Ladevorgang der Planung (wie beim Öffnen bzw. nach einem Änderungssignal).
    @discardableResult
    func load() async throws -> PlanningSnapshot {
        try await engine.refresh()
    }

    /// P10 «ohne Modell»: Jedes Szenario läuft ohne eingetragenes Modell.
    func expectNoModel() async {
        #expect(await environment.chat.availability() == .notConfigured)
        #expect(await credentials.accounts().isEmpty)
        #expect(provider.requests().isEmpty)
    }

    /// Zuletzt eingesetzter Skript-Anbieter.
    var provider: ScriptedModelProvider {
        providerFactory.provider
    }

    /// Freigabe (Obergrenze für Chat und MCP) über die Einstellungsfassade.
    func approve(calendars: Set<String>, actions: Set<ModelAction>) async throws {
        try await environment.policy.setPolicy(ModelAccessPolicy(
            id: ModelAccessPolicy.singletonID,
            allowedCalendarIDs: calendars,
            allowedActions: actions,
            updatedAt: clock.now()
        ))
    }

    /// Richtet ein Modell ein (ohne Geheimnis) und setzt den Skript-Anbieter mit diesen Zügen.
    @discardableResult
    func configureModel(turns: [ScriptedTurn]) async throws -> ModelSelection {
        let configID = ids.next()
        let url = try #require(URL(string: "http://127.0.0.1:9/v1"))
        try await environment.providers.save(
            ProviderConfig(id: configID, kind: .openAICompatible, name: "Skript", baseURL: url, defaultModelID: "wp20-modell"),
            secret: nil
        )
        let selection = ModelSelection(providerID: configID, modelID: "wp20-modell")
        try await environment.providers.select(selection)
        providerFactory.script(ScriptedModelProvider(
            models: [ModelInfo(id: "wp20-modell", displayName: "Skriptmodell")],
            turns: turns
        ))
        return selection
    }

    /// Ein Werkzeugaufruf über das Gateway (wie Chat bzw. MCP ihn stellen).
    func callTool(_ name: String, _ arguments: [String: JSONValue] = [:], origin: ToolOrigin) async -> ToolOutcome {
        await gateway.call(ToolCall(id: "wp20-" + name, name: name, arguments: .object(arguments)), origin: origin)
    }

    /// Handle der freigegebenen Quelle mit diesem Titel aus `maat_list_sources`.
    func sourceHandle(titled title: String, origin: ToolOrigin) async throws -> String {
        let outcome = await callTool("maat_list_sources", origin: origin)
        #expect(!outcome.isError)
        guard case .object(let root) = outcome.content, case .array(let sources)? = root["sources"] else {
            Issue.record("maat_list_sources ohne Quellenliste")
            throw MaatError.notFound("Quelle")
        }
        for case .object(let source) in sources {
            if case .string(let sourceTitle)? = source["title"], sourceTitle == title,
               case .string(let handle)? = source["id"] {
                return handle
            }
        }
        Issue.record("Quelle \(title) nicht freigegeben gelistet")
        throw MaatError.notFound("Quelle")
    }

    func makeArea(_ name: String, sortIndex: Int = 0, targetListID: String? = nil) async throws -> Area {
        let area = Area(id: ids.next(), name: name, targetListID: targetListID, sortIndex: sortIndex)
        try await environment.writing.saveArea(area)
        return area
    }

    func task(
        _ title: String,
        list: String? = nil,
        due: DueDate? = nil,
        estimate: Int? = nil,
        isDeadline: Bool = false
    ) async throws -> PlanItemID {
        try await environment.writing.createTask(TaskDraft(
            title: title,
            listID: list,
            due: due,
            priority: 0,
            estimateMinutes: estimate,
            isDeadline: isDeadline
        ))
    }

    /// Bucht Zeit über eine Timer-Sitzung auf genau diese Aufgabe (Start, Uhr vor, Stopp).
    func book(_ id: PlanItemID, minutes: Int) async throws {
        try await environment.timer.start(.task(id), plannedMinutes: nil)
        clock.advance(TimeInterval(minutes * 60))
        try await environment.timer.stop()
    }

    // MARK: Abfragen

    static func item(_ id: PlanItemID, in snapshot: PlanningSnapshot) throws -> PlanItem {
        try #require(snapshot.items.first { $0.id == id })
    }

    static func items(titled title: String, in snapshot: PlanningSnapshot) -> [PlanItem] {
        snapshot.items.filter { $0.title == title }
    }

    func storedReminders(titled title: String) async -> [AppleReminder] {
        await apple.storedReminders().filter { $0.title == title }
    }

    func storedEvents(titled title: String) async -> [MaatCore.AppleEvent] {
        await apple.storedEvents().filter { $0.title == title }
    }
}


/// Fabrik für die Testkomposition: liefert den jeweils eingesetzten `ScriptedModelProvider` und
/// zählt die Aufrufe. Austauschbar, weil die Handles erst nach dem Aufbau des Gateways bekannt sind.
final class WP0020ProviderFactory: ModelProviderFactory, @unchecked Sendable {
    private let lock = NSLock()
    private var current: ScriptedModelProvider
    private var makes = 0

    init(provider: ScriptedModelProvider) {
        self.current = provider
    }

    var provider: ScriptedModelProvider {
        lock.withLock { current }
    }

    var makeCount: Int {
        lock.withLock { makes }
    }

    func script(_ provider: ScriptedModelProvider) {
        lock.withLock { current = provider }
    }

    func make(_ config: ProviderConfig, secret: String?) throws -> any ModelProvider {
        lock.withLock {
            makes += 1
            return current
        }
    }
}

extension JSONValue {
    func wp0020(_ key: String) -> JSONValue? {
        if case .object(let object) = self { return object[key] }
        return nil
    }

    var wp0020String: String? {
        if case .string(let value) = self { return value }
        return nil
    }
}
