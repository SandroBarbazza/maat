import Foundation

/// Werkzeugzugang für Chat und MCP, begrenzt durch die Freigabe.
/// Stub (WP_0001): `tools()` liefert `[]`, `call` eine Fehlerantwort mit Code `unavailable`.
/// Umsetzung WP_0016.
public actor ModelGateway: ModelToolHandling {
    private let reading: any PlanningReading
    private let time: any TimeReporting
    private let rescheduling: any Rescheduling
    private let proposals: ProposalService
    private let clock: any MaatClock
    private let ids: any IDGenerating

    public init(
        reading: any PlanningReading,
        time: any TimeReporting,
        rescheduling: any Rescheduling,
        proposals: ProposalService,
        clock: any MaatClock,
        ids: any IDGenerating
    ) {
        self.reading = reading
        self.time = time
        self.rescheduling = rescheduling
        self.proposals = proposals
        self.clock = clock
        self.ids = ids
    }

    public func tools() async -> [ToolSpec] {
        []
    }

    public func call(_ call: ToolCall, origin: ToolOrigin) async -> ToolOutcome {
        ToolOutcome(
            content: .object([
                "error": .object([
                    "code": .string("unavailable"),
                    "message": .string("Die Werkzeuge von maat sind noch nicht verfügbar."),
                ]),
            ]),
            isError: true,
            sourceTags: []
        )
    }
}
