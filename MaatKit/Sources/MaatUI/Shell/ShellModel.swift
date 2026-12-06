import Foundation
import MaatCore
import Observation

/// Zustand der Schale: Bereiche der Seitenleiste, Hinweise, Zähler ausstehender Vorschläge.
/// Öffnet neu eintreffende MCP-Vorschläge im gewohnten Fenster (S19), bestätigt aber nie.
@MainActor @Observable public final class ShellModel {
    /// Nicht archivierte Bereiche nach `sortIndex` (bei Gleichstand nach Name, dann ID).
    public private(set) var areas: [Area]
    public private(set) var issues: [PlanningIssue]
    public private(set) var pendingProposalCount: Int
    public private(set) var errorMessage: String?

    @ObservationIgnored private let environment: AppEnvironment
    @ObservationIgnored private let navigation: NavigationModel
    /// Jede Vorschlags-ID, die das Modell je erhalten hat; eine bekannte ID öffnet nie wieder.
    @ObservationIgnored private var knownProposalIDs: Set<MaatID>
    @ObservationIgnored private var hasReceivedProposals: Bool

    public init(environment: AppEnvironment, navigation: NavigationModel) {
        self.environment = environment
        self.navigation = navigation
        self.areas = []
        self.issues = []
        self.pendingProposalCount = 0
        self.errorMessage = nil
        self.knownProposalIDs = []
        self.hasReceivedProposals = false
    }

    public func apply(_ snapshot: PlanningSnapshot) {
        areas = snapshot.areas
            .filter { $0.archivedAt == nil }
            .sorted(by: Self.areaOrder)
        issues = snapshot.issues
    }

    /// Setzt den Zähler. Die erste Lieferung öffnet nichts. Danach öffnet der erste neue
    /// Vorschlag mit Herkunft MCP sein Sheet, sofern kein Sheet offen ist. Herkunft Chat
    /// öffnet nie; bekannte Vorschläge öffnen nie wieder.
    public func apply(pending: [Proposal]) {
        pendingProposalCount = pending.count
        let isFirstDelivery = !hasReceivedProposals
        hasReceivedProposals = true

        var arrivedFromMCP: Proposal?
        for proposal in pending where !knownProposalIDs.contains(proposal.id) {
            knownProposalIDs.insert(proposal.id)
            if arrivedFromMCP == nil, case .mcp = proposal.origin {
                arrivedFromMCP = proposal
            }
        }

        guard !isFirstDelivery, let proposal = arrivedFromMCP, navigation.sheet == nil else {
            return
        }
        navigation.present(ProposalRouting.sheet(for: proposal))
    }

    /// Liest den aktuellen Stand und folgt danach `reading.updates()` und `proposals.updates()`.
    /// Endet mit dem Abbruch des Tasks oder wenn beide Ströme enden.
    public func start() async {
        let snapshots = await environment.reading.updates()
        let proposals = await environment.proposals.updates()

        apply(await environment.reading.snapshot())
        do {
            apply(pending: try await environment.proposals.pending())
        } catch {
            errorMessage = MaatText.failure("Ausstehende Vorschläge konnten nicht geladen werden.", error)
        }

        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                await self.follow(snapshots)
            }
            group.addTask {
                await self.follow(proposals)
            }
        }
    }

    /// Legt «Neuer Bereich» am Ende der Liste an und zeigt ihn.
    public func addArea() async {
        let area = Area(
            id: MaatID(),
            name: "Neuer Bereich",
            sortIndex: nextSortIndex(),
            archivedAt: nil
        )
        do {
            try await environment.writing.saveArea(area)
            errorMessage = nil
            navigation.show(.area(area.id))
        } catch {
            errorMessage = MaatText.failure("Der Bereich konnte nicht angelegt werden.", error)
        }
    }

    private func follow(_ stream: AsyncStream<PlanningSnapshot>) async {
        for await snapshot in stream {
            apply(snapshot)
        }
    }

    private func follow(_ stream: AsyncStream<[Proposal]>) async {
        for await pending in stream {
            apply(pending: pending)
        }
    }

    private func nextSortIndex() -> Int {
        guard let largest = areas.map(\.sortIndex).max() else {
            return 0
        }
        let next = largest.addingReportingOverflow(1)
        return next.overflow ? largest : next.partialValue
    }

    private static func areaOrder(_ lhs: Area, _ rhs: Area) -> Bool {
        if lhs.sortIndex != rhs.sortIndex {
            return lhs.sortIndex < rhs.sortIndex
        }
        if lhs.name != rhs.name {
            return lhs.name < rhs.name
        }
        return lhs.id.raw.uuidString < rhs.id.raw.uuidString
    }
}
