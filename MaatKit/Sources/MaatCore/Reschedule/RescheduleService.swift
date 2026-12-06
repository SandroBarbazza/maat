import Foundation

/// Umplanung über den aktuellen Planungsstand.
/// Stub (WP_0001): `plan` liefert einen Plan mit der Anfrage, ohne Änderungen und Konflikte;
/// `apply` ein leeres Ergebnis. Umsetzung WP_0006.
public actor RescheduleService: Rescheduling {
    private let reading: any PlanningReading
    private let apple: any AppleDataPort
    private let settings: PlanningSettings
    private let clock: any MaatClock
    private let ids: any IDGenerating

    public init(
        reading: any PlanningReading,
        apple: any AppleDataPort,
        settings: PlanningSettings,
        clock: any MaatClock,
        ids: any IDGenerating
    ) {
        self.reading = reading
        self.apple = apple
        self.settings = settings
        self.clock = clock
        self.ids = ids
    }

    public func plan(_ request: MoveRequest) async throws -> ReschedulePlan {
        ReschedulePlan(request: request, changes: [], conflicts: [])
    }

    public func apply(_ plan: ReschedulePlan, selected: Set<MaatID>) async throws -> ApplyResult {
        ApplyResult(applied: [], failed: [:])
    }
}
