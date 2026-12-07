import Foundation
import MaatCore
import Synchronization

/// Double für `ProposalReviewing` (C10).
///
/// - `pending()` liefert `pendingValue`; `updates()` je Aufruf einen eigenen Strom aus `pendingUpdates`.
/// - `review(_:)` liefert `reviewAnswers[id]`; sonst für einen Vorschlag aus `pendingValue` eine
///   Durchsicht mit ausführbaren, aktuellen Aktionen und dem Token `defaultReviewToken`; sonst
///   `MaatError.notFound`.
/// - `confirm` liefert `confirmAnswer`, sonst den Vorschlag aus `pendingValue` mit Status
///   `.confirmed`; sonst `MaatError.notFound`. `cancel` zeichnet nur auf.
/// - Die `UserConfirmation` wird nicht aufgezeichnet; `confirm`/`cancel` erscheinen trotzdem in `calls`.
final class ProposalReviewingDouble: ProposalReviewing, RecordingDouble {
    static let defaultReviewToken = "review-token-1"

    enum Call: DoubleCall, Equatable {
        case pending
        case updates
        case review(MaatID)
        case confirm(MaatID, selected: Set<MaatID>, replacing: [MaatID: ActionPayload], reviewToken: String)
        case cancel(MaatID)

        enum Method: Hashable, Sendable, CaseIterable {
            case pending, updates, review, confirm, cancel
        }

        var method: Method {
            switch self {
            case .pending: .pending
            case .updates: .updates
            case .review: .review
            case .confirm: .confirm
            case .cancel: .cancel
            }
        }
    }

    private struct Answers {
        var pending: [Proposal]
        var reviews: [MaatID: ProposalReview] = [:]
        var confirm: Proposal?
    }

    let core = DoubleCore<Call>()
    /// Quelle der Ströme aus `updates()`.
    let pendingUpdates = ControllableStream<[Proposal]>()
    private let answers: Mutex<Answers>

    init(pending: [Proposal] = []) {
        answers = Mutex(Answers(pending: pending))
    }

    var pendingValue: [Proposal] {
        get { answers.withLock { $0.pending } }
        set { answers.withLock { $0.pending = newValue } }
    }

    var reviewAnswers: [MaatID: ProposalReview] {
        get { answers.withLock { $0.reviews } }
        set { answers.withLock { $0.reviews = newValue } }
    }

    var confirmAnswer: Proposal? {
        get { answers.withLock { $0.confirm } }
        set { answers.withLock { $0.confirm = newValue } }
    }

    /// Anzahl der Aufrufe von `confirm` und `cancel` zusammen.
    var decisionCount: Int {
        count(.confirm) + count(.cancel)
    }

    func pending() async throws -> [Proposal] {
        try await core.enter(.pending)
        return pendingValue
    }

    func updates() async -> AsyncStream<[Proposal]> {
        let stream = pendingUpdates.makeStream()
        await core.pass(.updates)
        return stream
    }

    func review(_ id: MaatID) async throws -> ProposalReview {
        try await core.enter(.review(id))
        let (explicit, proposal) = answers.withLock { answers in
            (answers.reviews[id], answers.pending.first { $0.id == id })
        }
        if let explicit {
            return explicit
        }
        guard let proposal else {
            throw MaatError.notFound("Vorschlag \(id)")
        }
        let actions = proposal.actions.map {
            ActionReview(actionID: $0.id, current: $0.original, isStale: false, conflicts: [], isExecutable: true)
        }
        return ProposalReview(proposal: proposal, actions: actions, reviewToken: Self.defaultReviewToken)
    }

    func confirm(
        _ id: MaatID,
        selected: Set<MaatID>,
        replacing: [MaatID: ActionPayload],
        reviewToken: String,
        by confirmation: UserConfirmation
    ) async throws -> Proposal {
        try await core.enter(.confirm(id, selected: selected, replacing: replacing, reviewToken: reviewToken))
        let (explicit, proposal) = answers.withLock { answers in
            (answers.confirm, answers.pending.first { $0.id == id })
        }
        if let explicit {
            return explicit
        }
        guard var proposal else {
            throw MaatError.notFound("Vorschlag \(id)")
        }
        proposal.status = .confirmed
        return proposal
    }

    func cancel(_ id: MaatID, by confirmation: UserConfirmation) async throws {
        try await core.enter(.cancel(id))
    }
}

/// Double für `AccessPolicyManaging` (C10). `policy()` liefert `policyValue` (Vorgabe: nichts
/// freigegeben, L22); `setPolicy` zeichnet nur auf und ändert `policyValue` nicht.
final class AccessPolicyDouble: AccessPolicyManaging, RecordingDouble {
    enum Call: DoubleCall, Equatable {
        case policy
        case setPolicy(ModelAccessPolicy)

        enum Method: Hashable, Sendable, CaseIterable {
            case policy, setPolicy
        }

        var method: Method {
            switch self {
            case .policy: .policy
            case .setPolicy: .setPolicy
            }
        }
    }

    static let emptyPolicy = ModelAccessPolicy(
        id: ModelAccessPolicy.singletonID,
        allowedCalendarIDs: [],
        allowedActions: [],
        updatedAt: Date(timeIntervalSince1970: 0)
    )

    let core = DoubleCore<Call>()
    private let answer: Mutex<ModelAccessPolicy>

    init(policy: ModelAccessPolicy = AccessPolicyDouble.emptyPolicy) {
        answer = Mutex(policy)
    }

    var policyValue: ModelAccessPolicy {
        get { answer.withLock { $0 } }
        set { answer.withLock { $0 = newValue } }
    }

    /// Alle an `setPolicy` übergebenen Freigaben, in Reihenfolge.
    var savedPolicies: [ModelAccessPolicy] {
        calls.compactMap { call in
            if case .setPolicy(let policy) = call { return policy }
            return nil
        }
    }

    func policy() async throws -> ModelAccessPolicy {
        try await core.enter(.policy)
        return policyValue
    }

    func setPolicy(_ policy: ModelAccessPolicy) async throws {
        try await core.enter(.setPolicy(policy))
    }
}
