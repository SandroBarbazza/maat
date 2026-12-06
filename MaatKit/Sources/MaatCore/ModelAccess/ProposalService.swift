import Foundation

/// Vorschläge von Modellen und MCP-Clients sowie die Freigabe.
/// Stub (WP_0001): `pending()` liefert `[]`, `policy()` die leere Freigabe, `updates()` einen
/// endenden Strom; alles Übrige wirft `MaatError.notImplemented`. Umsetzung WP_0016.
public actor ProposalService: ProposalReviewing, AccessPolicyManaging {
    private let store: any MaatStore
    private let reading: any PlanningReading
    private let writing: any PlanningWriting
    private let rescheduling: any Rescheduling
    private let clock: any MaatClock
    private let ids: any IDGenerating

    public init(
        store: any MaatStore,
        reading: any PlanningReading,
        writing: any PlanningWriting,
        rescheduling: any Rescheduling,
        clock: any MaatClock,
        ids: any IDGenerating
    ) {
        self.store = store
        self.reading = reading
        self.writing = writing
        self.rescheduling = rescheduling
        self.clock = clock
        self.ids = ids
    }

    /// Einziger Weg für Modelle, eine Änderung anzustossen.
    public func create(_ actions: [ProposedAction], origin: ToolOrigin, conversationID: MaatID?) async throws -> Proposal {
        throw MaatError.notImplemented("ProposalService.create")
    }

    public func pending() async throws -> [Proposal] {
        []
    }

    public func updates() async -> AsyncStream<[Proposal]> {
        AsyncStream { continuation in
            continuation.finish()
        }
    }

    public func review(_ id: MaatID) async throws -> ProposalReview {
        throw MaatError.notImplemented("ProposalService.review")
    }

    public func confirm(
        _ id: MaatID,
        selected: Set<MaatID>,
        replacing: [MaatID: ActionPayload],
        reviewToken: String,
        by confirmation: UserConfirmation
    ) async throws -> Proposal {
        throw MaatError.notImplemented("ProposalService.confirm")
    }

    public func cancel(_ id: MaatID, by confirmation: UserConfirmation) async throws {
        throw MaatError.notImplemented("ProposalService.cancel")
    }

    public func policy() async throws -> ModelAccessPolicy {
        ModelAccessPolicy(
            id: ModelAccessPolicy.singletonID,
            allowedCalendarIDs: [],
            allowedActions: [],
            updatedAt: clock.now()
        )
    }

    public func setPolicy(_ policy: ModelAccessPolicy) async throws {
        throw MaatError.notImplemented("ProposalService.setPolicy")
    }
}
