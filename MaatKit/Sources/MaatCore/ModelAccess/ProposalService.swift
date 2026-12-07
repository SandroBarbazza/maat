import Foundation

/// Vorschläge von Modellen und MCP-Clients sowie die Freigabe (C10, L22, L25, L26, L37).
///
/// - `create` speichert nur den Vorschlag (`pending`); sonst ändert sich nichts.
/// - Ausgeführt wird ausschliesslich in `confirm`, und nur mit einer `UserConfirmation`, die allein
///   die Oberfläche erzeugen kann. `confirm` und `cancel` laufen je Vorschlag nacheinander, auch
///   über `await` hinweg.
/// - Höchstens einmal (L37): Vor der Ausführung einer Aktion wird `executedAt` gespeichert, danach
///   das Ergebnis. Eine Aktion mit `executedAt` ohne Ergebnis gilt als `failed("unterbrochen")` und
///   wird nie wiederholt.
/// - Der Prüfstand wird im serialisierten Abschnitt unmittelbar vor der Ausführung aus dem aktuellen
///   Stand berechnet; weicht er ab, wirft `confirm` `stale` und führt nichts aus.
public actor ProposalService: ProposalReviewing, AccessPolicyManaging {
    private let store: any MaatStore
    private let reading: any PlanningReading
    private let writing: any PlanningWriting
    private let rescheduling: any Rescheduling
    private let clock: any MaatClock
    private let ids: any IDGenerating

    private var gates: [MaatID: (gate: AsyncSerialGate, users: Int)] = [:]
    private var subscribers: [UUID: AsyncStream<[Proposal]>.Continuation] = [:]

    static let interrupted = "unterbrochen"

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

    // MARK: Vorschläge

    /// Einziger Weg für Modelle, eine Änderung anzustossen. Speichert den Vorschlag mit Status
    /// `pending` in genau einem Journaleintrag; sonst ändert sich nichts.
    public func create(_ actions: [ProposedAction], origin: ToolOrigin, conversationID: MaatID?) async throws -> Proposal {
        let proposal = Proposal(
            id: ids.next(),
            origin: origin,
            createdAt: clock.now(),
            status: .pending,
            actions: actions,
            conversationID: conversationID
        )
        try await store.apply([.upsert(proposal)])
        await publish()
        return proposal
    }

    /// Ausstehende Vorschläge, neueste zuerst. Vorschläge verfallen nicht (L25).
    public func pending() async throws -> [Proposal] {
        try await store.all(Proposal.self)
            .filter { $0.status == .pending }
            .sorted { lhs, rhs in
                if lhs.createdAt != rhs.createdAt { return lhs.createdAt > rhs.createdAt }
                return lhs.id.description < rhs.id.description
            }
    }

    /// Eigener Strom je Aufruf; meldet die ausstehenden Vorschläge nach jeder Änderung durch diesen
    /// Dienst (ohne Anfangselement).
    public func updates() async -> AsyncStream<[Proposal]> {
        let (stream, continuation) = AsyncStream<[Proposal]>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let key = UUID()
        subscribers[key] = continuation
        continuation.onTermination = { [weak self] _ in
            Task { await self?.unsubscribe(key) }
        }
        return stream
    }

    public func review(_ id: MaatID) async throws -> ProposalReview {
        guard let proposal = try await store.get(Proposal.self, id: id) else {
            throw MaatError.notFound("Vorschlag nicht gefunden")
        }
        let snapshot = await currentSnapshot()
        let reviews = ProposalEvaluation.reviews(proposal, snapshot: snapshot)
        return ProposalReview(
            proposal: proposal,
            actions: reviews,
            reviewToken: ProposalEvaluation.token(proposal, reviews: reviews)
        )
    }

    public func confirm(
        _ id: MaatID,
        selected: Set<MaatID>,
        replacing: [MaatID: ActionPayload],
        reviewToken: String,
        by confirmation: UserConfirmation
    ) async throws -> Proposal {
        try await serialized(id) {
            try await self.performConfirm(id, selected: selected, replacing: replacing, reviewToken: reviewToken)
        }
    }

    public func cancel(_ id: MaatID, by confirmation: UserConfirmation) async throws {
        try await serialized(id) {
            try await self.performCancel(id)
        }
    }

    /// Gespeicherter Vorschlag (für den Status im Werkzeug); `nil`, wenn unbekannt.
    func stored(_ id: MaatID) async throws -> Proposal? {
        try await store.get(Proposal.self, id: id)
    }

    // MARK: Freigabe

    /// Ohne gespeicherte Freigabe: leer (L22).
    public func policy() async throws -> ModelAccessPolicy {
        if let stored = try await store.get(ModelAccessPolicy.self, id: ModelAccessPolicy.singletonID) {
            return stored
        }
        return ModelAccessPolicy(
            id: ModelAccessPolicy.singletonID,
            allowedCalendarIDs: [],
            allowedActions: [],
            updatedAt: clock.now()
        )
    }

    /// Genau ein Datensatz unter `singletonID`; wirkt sofort.
    public func setPolicy(_ policy: ModelAccessPolicy) async throws {
        var record = policy
        record.id = ModelAccessPolicy.singletonID
        try await store.apply([.upsert(record)])
    }

    // MARK: Bestätigen

    private func performConfirm(
        _ id: MaatID,
        selected: Set<MaatID>,
        replacing: [MaatID: ActionPayload],
        reviewToken: String
    ) async throws -> Proposal {
        guard var proposal = try await store.get(Proposal.self, id: id) else {
            throw MaatError.notFound("Vorschlag nicht gefunden")
        }
        guard proposal.status == .pending else {
            return proposal
        }

        // Ersetzungen nur für vorhandene Aktionen gleicher Art (und beim Verschieben für denselben
        // Eintrag); sonst ändert sich nichts.
        for (actionID, payload) in replacing {
            guard let action = proposal.actions.first(where: { $0.id == actionID }),
                  Self.sameKind(action.payload, payload) else {
                throw MaatError.invalidInput("Die Ersetzung passt nicht zur Aktion.")
            }
        }

        // Prüfstand aus dem frisch geladenen Stand, unmittelbar vor der Ausführung. Ohne frischen
        // Stand wird nichts ausgeführt; der Vorschlag bleibt ausstehend.
        let snapshot: PlanningSnapshot
        do {
            snapshot = try await reading.refresh()
        } catch {
            throw MaatError.unavailable("Der aktuelle Stand konnte nicht geladen werden.")
        }
        let reviews = ProposalEvaluation.reviews(proposal, snapshot: snapshot)
        guard ProposalEvaluation.token(proposal, reviews: reviews) == reviewToken else {
            throw MaatError.stale("Der Stand hat sich seit der Prüfung geändert.")
        }

        var moveIndices: [Int] = []
        for index in proposal.actions.indices {
            let action = proposal.actions[index]
            if action.outcome != nil {
                continue
            }
            if action.executedAt != nil {
                // Begonnen, aber ohne Ergebnis: nie wiederholen (L37).
                proposal.actions[index].outcome = .failed(Self.interrupted)
                try await save(proposal)
                continue
            }
            guard selected.contains(action.id) else {
                proposal.actions[index].outcome = .skipped
                continue
            }
            if let replacement = replacing[action.id] {
                proposal.actions[index].payload = replacement
            }
            if case .move = proposal.actions[index].payload {
                moveIndices.append(index)
                continue
            }

            proposal.actions[index].executedAt = clock.now()
            try await save(proposal)
            let outcome = await execute(proposal.actions[index], snapshot: snapshot)
            proposal.actions[index].outcome = outcome
            try await save(proposal)
        }

        if !moveIndices.isEmpty {
            try await executeMoves(moveIndices, in: &proposal)
        }

        let allExecuted = proposal.actions.allSatisfy { action in
            if case .executed? = action.outcome { return true }
            return false
        }
        proposal.status = allExecuted ? .confirmed : .partiallyConfirmed
        try await save(proposal)
        await publish()
        return proposal
    }

    private func performCancel(_ id: MaatID) async throws {
        guard var proposal = try await store.get(Proposal.self, id: id) else {
            throw MaatError.notFound("Vorschlag nicht gefunden")
        }
        guard proposal.status == .pending else {
            return
        }
        proposal.status = .cancelled
        try await save(proposal)
        await publish()
    }

    /// Eine Aktion über `PlanningWriting`; Reichweite aus der Aktion, sonst nur dieses Vorkommen.
    private func execute(_ action: ProposedAction, snapshot: PlanningSnapshot) async -> ActionOutcome {
        let span = action.span ?? .thisOccurrence
        do {
            switch action.payload {
            case .createTask(let draft):
                return .executed(try await writing.createTask(draft))
            case .createEvent(let draft):
                return .executed(try await writing.createEvent(draft))
            case .updateTask(let patch):
                let target = try currentTarget(action, snapshot: snapshot)
                try await writing.updateTask(target, patch)
                return .executed(target)
            case .updateEvent(let patch):
                let target = try currentTarget(action, snapshot: snapshot)
                try await writing.updateEvent(target, patch, span: span)
                return .executed(target)
            case .complete(let completed):
                let target = try currentTarget(action, snapshot: snapshot)
                try await writing.setCompleted(target, completed)
                return .executed(target)
            case .move:
                // Verschiebungen laufen gesammelt über `executeMoves`.
                return .failed("ungültige Eingabe")
            }
        } catch {
            return .failed(Self.reason(error))
        }
    }

    /// Alle gewählten Verschiebungen in genau einem `Rescheduling.apply`.
    private func executeMoves(_ indices: [Int], in proposal: inout Proposal) async throws {
        var changes: [ProposedMove] = []
        let now = clock.now()
        for index in indices {
            guard case .move(let change) = proposal.actions[index].payload else { continue }
            changes.append(change)
            proposal.actions[index].executedAt = now
        }
        try await save(proposal)

        let plan = ReschedulePlan(
            request: MoveRequest(moves: changes.map { BlockMove(item: $0.item, newStart: $0.new.start, newEnd: $0.new.end) }),
            changes: changes,
            conflicts: []
        )
        let result: ApplyResult?
        var failure: String?
        do {
            result = try await rescheduling.apply(plan, selected: Set(changes.map(\.id)))
        } catch {
            result = nil
            failure = Self.reason(error)
        }
        for index in indices {
            guard case .move(let change) = proposal.actions[index].payload else { continue }
            if let result, result.applied.contains(change.id) {
                proposal.actions[index].outcome = .executed(change.item)
            } else if let result, let error = result.failed[change.id] {
                proposal.actions[index].outcome = .failed(Self.reason(error))
            } else {
                proposal.actions[index].outcome = .failed(failure ?? "nicht ausgeführt")
            }
        }
        try await save(proposal)
    }

    // MARK: Hilfen

    private func currentTarget(_ action: ProposedAction, snapshot: PlanningSnapshot) throws -> PlanItemID {
        guard let target = action.target else {
            throw MaatError.invalidInput("Ziel fehlt")
        }
        return ProposalEvaluation.item(for: target, in: snapshot)?.id ?? target
    }

    private func save(_ proposal: Proposal) async throws {
        try await store.apply([.upsert(proposal)])
    }

    /// Für die Prüfung: neu laden, sonst der letzte bekannte Stand (nur zur Anzeige).
    private func currentSnapshot() async -> PlanningSnapshot {
        if let fresh = try? await reading.refresh() {
            return fresh
        }
        return await reading.snapshot()
    }

    /// Je Vorschlag nacheinander; der Eintrag entfällt, sobald niemand ihn hält oder darauf wartet.
    private func serialized<T: Sendable>(_ id: MaatID, _ body: @Sendable () async throws -> T) async throws -> T {
        let gate = acquireGate(id)
        defer { releaseGate(id) }
        return try await gate.run(body)
    }

    private func acquireGate(_ id: MaatID) -> AsyncSerialGate {
        if let entry = gates[id] {
            gates[id] = (entry.gate, entry.users + 1)
            return entry.gate
        }
        let gate = AsyncSerialGate()
        gates[id] = (gate, 1)
        return gate
    }

    private func releaseGate(_ id: MaatID) {
        guard let entry = gates[id] else { return }
        gates[id] = entry.users > 1 ? (entry.gate, entry.users - 1) : nil
    }

    private func publish() async {
        guard !subscribers.isEmpty, let list = try? await pending() else { return }
        for continuation in subscribers.values {
            continuation.yield(list)
        }
    }

    private func unsubscribe(_ key: UUID) {
        subscribers[key] = nil
    }

    private static func sameKind(_ lhs: ActionPayload, _ rhs: ActionPayload) -> Bool {
        switch (lhs, rhs) {
        case (.createTask, .createTask), (.createEvent, .createEvent), (.updateTask, .updateTask),
             (.updateEvent, .updateEvent), (.complete, .complete):
            return true
        case (.move(let old), .move(let new)):
            return old.item == new.item && old.id == new.id
        default:
            return false
        }
    }

    /// Kurzer Grund ohne Inhalte und ohne Kennungen.
    static func reason(_ error: any Error) -> String {
        guard let error = error as? MaatError else {
            return "fehlgeschlagen"
        }
        switch error {
        case .accessDenied: return "kein Zugriff"
        case .readOnly: return "schreibgeschützt"
        case .notFound: return "nicht gefunden"
        case .ambiguous: return "mehrdeutig"
        case .saveFailed: return "Speichern fehlgeschlagen"
        case .invalidInput: return "ungültige Eingabe"
        case .policyDenied: return "nicht erlaubt"
        case .stale: return "veraltet"
        case .persistence: return "Speichern fehlgeschlagen"
        case .unavailable: return "nicht verfügbar"
        case .notImplemented: return "nicht verfügbar"
        }
    }
}
