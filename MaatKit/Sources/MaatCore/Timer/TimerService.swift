import Foundation

/// Timer und Zeitbuchung.
/// Stub (WP_0001): `state()` liefert `.idle`, `report` einen leeren Bericht, `updates()`
/// einen sofort endenden Strom; verändernde Methoden werfen `MaatError.notImplemented`.
/// Umsetzung WP_0009.
public actor TimerService: TimerControlling, TimeReporting {
    private let store: any MaatStore
    private let registry: ItemRegistry
    private let reading: any PlanningReading
    private let rescheduling: any Rescheduling
    private let clock: any MaatClock
    private let ids: any IDGenerating

    public init(
        store: any MaatStore,
        registry: ItemRegistry,
        reading: any PlanningReading,
        rescheduling: any Rescheduling,
        clock: any MaatClock,
        ids: any IDGenerating
    ) {
        self.store = store
        self.registry = registry
        self.reading = reading
        self.rescheduling = rescheduling
        self.clock = clock
        self.ids = ids
    }

    public func state() async -> TimerState {
        .idle(asOf: clock.now())
    }

    public func updates() async -> AsyncStream<TimerState> {
        AsyncStream { continuation in
            continuation.finish()
        }
    }

    public func start(_ target: TimerTarget, plannedMinutes: Int?) async throws {
        throw MaatError.notImplemented("TimerService.start")
    }

    public func pause() async throws {
        throw MaatError.notImplemented("TimerService.pause")
    }

    public func resume() async throws {
        throw MaatError.notImplemented("TimerService.resume")
    }

    public func stop() async throws {
        throw MaatError.notImplemented("TimerService.stop")
    }

    public func switchTask(_ task: PlanItemID?) async throws {
        throw MaatError.notImplemented("TimerService.switchTask")
    }

    public func extendBlock(until end: Date) async throws -> ExtensionOutcome {
        throw MaatError.notImplemented("TimerService.extendBlock")
    }

    public func report(_ query: TimeQuery) async throws -> TimeReport {
        TimeReport(perTask: [:], perBlock: [:], perArea: [:], combinedSeconds: 0)
    }
}
