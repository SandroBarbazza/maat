import Foundation
import Testing
import MaatCore
import MaatFakes

/// Hilfen der Tests von v1/WP_0001. Nur synthetische Daten, nur In-Memory-Ports.
enum WP0001Probe {
    /// Ruft `body` auf und akzeptiert einen Wert oder einen Fehler vom Typ `MaatError` bzw. `ModelProviderError`.
    /// Der Wert wird bewusst nicht geprüft: Stubs dürfen später echt umgesetzt werden.
    static func returns<T>(
        _ label: String,
        sourceLocation: SourceLocation = #_sourceLocation,
        _ body: () async throws -> T
    ) async {
        do {
            _ = try await body()
        } catch is MaatError {
        } catch is ModelProviderError {
        } catch {
            Issue.record(
                "\(label): Fehler ausserhalb von MaatError/ModelProviderError: \(type(of: error))",
                sourceLocation: sourceLocation
            )
        }
    }

    /// Liest einen endlichen Strom bis zum Ende oder bis `limit` Elemente; Fehler wie bei `returns`.
    static func drain<Element>(
        _ label: String,
        _ stream: AsyncThrowingStream<Element, any Error>,
        limit: Int = 100,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async {
        var count = 0
        do {
            for try await _ in stream {
                count += 1
                if count >= limit { break }
            }
        } catch is MaatError {
        } catch is ModelProviderError {
        } catch {
            Issue.record(
                "\(label): Strom endet mit Fehler ausserhalb von MaatError/ModelProviderError: \(type(of: error))",
                sourceLocation: sourceLocation
            )
        }
    }

    static func roundTrip<T: Codable>(_ value: T) throws -> T {
        try JSONDecoder().decode(T.self, from: JSONEncoder().encode(value))
    }
}

enum WP0001Fixture {
    /// 2026-12-07 08:00 in Europe/Zurich (07:00 UTC).
    static let base = Date(timeIntervalSince1970: 1_796_626_800)

    static func zurichCalendar() throws -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Europe/Zurich"))
        calendar.firstWeekday = 2
        return calendar
    }

    static func eventKey(_ suffix: String = "1") -> AppleItemKey {
        AppleItemKey(
            entity: .event,
            localID: "wp0001-event-local-\(suffix)",
            externalID: "wp0001-event-external-\(suffix)",
            calendarID: "wp0001-calendar",
            sourceID: "wp0001-source",
            occurrenceDate: nil
        )
    }

    static func reminderKey(_ suffix: String = "1") -> AppleItemKey {
        AppleItemKey(
            entity: .reminder,
            localID: "wp0001-reminder-local-\(suffix)",
            externalID: nil,
            calendarID: "wp0001-list",
            sourceID: "wp0001-source",
            occurrenceDate: nil
        )
    }
}

/// Alle Stub-Dienste aus C5–C11 auf In-Memory-Ports, verdrahtet wie in der Komposition.
struct WP0001World {
    let clock: TestClock
    let ids: SequentialIDGenerator
    let apple: InMemoryAppleData
    let store: InMemoryMaatStore
    let credentials: InMemoryCredentialStore
    let factory: ScriptedProviderFactory
    let registry: ItemRegistry
    let series: SeriesService
    let engine: PlanningEngine
    let operations: PlanningOperations
    let reschedule: RescheduleService
    let timer: TimerService
    let proposals: ProposalService
    let gateway: ModelGateway
    let providerSettings: ProviderSettingsService
    let chat: ChatService

    init() throws {
        let calendar = try WP0001Fixture.zurichCalendar()
        clock = TestClock(WP0001Fixture.base, calendar: calendar)
        ids = SequentialIDGenerator()
        apple = InMemoryAppleData(clock: clock)
        store = InMemoryMaatStore(deviceID: "wp0001-device", clock: clock)
        credentials = InMemoryCredentialStore()
        factory = ScriptedProviderFactory(
            provider: ScriptedModelProvider(models: [], turns: [])
        )
        registry = ItemRegistry(apple: apple, store: store, clock: clock, ids: ids)
        series = SeriesService(apple: apple, store: store, clock: clock, ids: ids)
        engine = PlanningEngine(apple: apple, store: store, clock: clock, ids: ids, series: series)
        operations = PlanningOperations(
            apple: apple, store: store, registry: registry, reading: engine, clock: clock, ids: ids
        )
        reschedule = RescheduleService(
            reading: engine, apple: apple, settings: .standard, clock: clock, ids: ids
        )
        timer = TimerService(
            store: store, registry: registry, reading: engine, rescheduling: reschedule, clock: clock, ids: ids
        )
        proposals = ProposalService(
            store: store, reading: engine, writing: operations, rescheduling: reschedule, clock: clock, ids: ids
        )
        gateway = ModelGateway(
            reading: engine, time: timer, rescheduling: reschedule, proposals: proposals, clock: clock, ids: ids
        )
        providerSettings = ProviderSettingsService(
            store: store, credentials: credentials, factory: factory, ids: ids
        )
        chat = ChatService(
            store: store, settings: providerSettings, credentials: credentials, factory: factory,
            tools: gateway, policy: proposals, clock: clock, ids: ids
        )
    }
}
