import Foundation
import MaatCore
import Observation

/// Liste «Ausstehend» in der Chat-Spalte: offene Vorschläge aus Chat und MCP. Öffnet von
/// selbst nichts; nur `open` (ein Klick des Nutzers) zeigt einen Vorschlag zur Prüfung.
@MainActor @Observable public final class ProposalInboxModel {
    /// Nur Vorschläge mit Status `pending`, neueste zuerst.
    public private(set) var pending: [Proposal]
    public private(set) var errorMessage: String?

    @ObservationIgnored private let environment: AppEnvironment
    @ObservationIgnored private let navigation: NavigationModel

    public init(environment: AppEnvironment, navigation: NavigationModel) {
        self.environment = environment
        self.navigation = navigation
        self.pending = []
        self.errorMessage = nil
    }

    /// Übernimmt eine Lieferung; bestätigte und verworfene Vorschläge fallen weg.
    public func apply(_ pending: [Proposal]) {
        self.pending = pending
            .filter { $0.status == .pending }
            .sorted { lhs, rhs in
                if lhs.createdAt != rhs.createdAt {
                    return lhs.createdAt > rhs.createdAt
                }
                return lhs.id.description < rhs.id.description
            }
    }

    /// Liest den aktuellen Stand und folgt danach `proposals.updates()`, bis der Task endet.
    public func start() async {
        let updates = await environment.proposals.updates()
        do {
            apply(try await environment.proposals.pending())
            errorMessage = nil
        } catch {
            errorMessage = MaatText.failure("Ausstehende Vorschläge konnten nicht geladen werden.", error)
        }
        await follow(updates)
    }

    /// Öffnet einen bekannten, ausstehenden Vorschlag im passenden Fenster; sonst nichts.
    public func open(_ id: MaatID) {
        guard let proposal = pending.first(where: { $0.id == id }) else {
            return
        }
        navigation.present(ProposalRouting.sheet(for: proposal))
    }

    /// Herkunft und Anzahl Aktionen, z. B. «via MCP · Claude · 2 Aktionen».
    public func label(_ proposal: Proposal) -> String {
        let count = proposal.actions.count
        let actions = count == 1 ? "1 Aktion" : "\(count) Aktionen"
        return ProposalRouting.originLabel(proposal.origin) + " · " + actions
    }

    private func follow(_ stream: AsyncStream<[Proposal]>) async {
        for await delivery in stream {
            apply(delivery)
        }
    }
}
