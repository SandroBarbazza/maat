import Foundation

/// Lädt Apple- und maat-Daten zu einem `PlanningSnapshot`.
/// Stub (WP_0001): liefert `.empty` mit dem Zugriffsstand des Ports; `requestAccess`
/// reicht an den Port durch. Umsetzung WP_0005.
public actor PlanningEngine: PlanningReading {
    private let apple: any AppleDataPort
    private let store: any MaatStore
    private let clock: any MaatClock
    private let ids: any IDGenerating
    private let series: (any SeriesMaintaining)?

    public init(
        apple: any AppleDataPort,
        store: any MaatStore,
        clock: any MaatClock,
        ids: any IDGenerating,
        series: (any SeriesMaintaining)?
    ) {
        self.apple = apple
        self.store = store
        self.clock = clock
        self.ids = ids
        self.series = series
    }

    /// Abonniert Apple- und Store-Änderungen. Stub: tut nichts.
    public func start() async {}

    public func snapshot() async -> PlanningSnapshot {
        await emptySnapshotWithAccess()
    }

    public func refresh() async throws -> PlanningSnapshot {
        await emptySnapshotWithAccess()
    }

    public func setWindow(_ interval: DateInterval) async throws -> PlanningSnapshot {
        await emptySnapshotWithAccess()
    }

    public func updates() async -> AsyncStream<PlanningSnapshot> {
        AsyncStream { continuation in
            continuation.finish()
        }
    }

    public func requestAccess(_ entity: AppleEntity) async throws -> AccessState {
        try await apple.requestAccess(for: entity)
    }

    private func emptySnapshotWithAccess() async -> PlanningSnapshot {
        var access: [AppleEntity: AccessState] = [:]
        for entity in AppleEntity.allCases {
            access[entity] = await apple.accessState(for: entity)
        }
        var snapshot = PlanningSnapshot.empty
        snapshot.access = access
        return snapshot
    }
}
