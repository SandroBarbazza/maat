import Foundation
import MaatCore
import Observation

/// Zustand der Kanban-Ansicht. Die Spalte ist abgeleitet (L14): Brett und Zusammenfassung
/// stammen unverändert aus `Projections`; das Modell verschiebt nie selbst eine Karte, sondern
/// ruft nur die erlaubten Schreiboperationen auf und wartet auf den nächsten Planungsstand.
@MainActor @Observable public final class KanbanModel {
    public private(set) var board: KanbanBoard
    /// Nicht archivierte Bereiche nach `sortIndex`, dann Name.
    public private(set) var areas: [Area]
    /// Leer = alle Aufgaben, auch ohne Bereich.
    public private(set) var selectedAreaIDs: Set<MaatID>
    /// Für die Auswahl; jede Identität einmal. Ohne Auswahl: über alle Bereiche.
    public private(set) var summary: AreaOverview?
    public private(set) var errorMessage: String?

    @ObservationIgnored private let environment: AppEnvironment
    @ObservationIgnored private let navigation: NavigationModel
    @ObservationIgnored private var snapshot: PlanningSnapshot
    /// Namen aller Bereiche des Stands, auch archivierter, für die Karten.
    @ObservationIgnored private var areaNamesByID: [MaatID: String]
    @ObservationIgnored let format: KanbanAreaFormat

    public init(environment: AppEnvironment, navigation: NavigationModel) {
        self.environment = environment
        self.navigation = navigation
        self.board = KanbanBoard(open: [], inProgress: [], blocked: [], done: [])
        self.areas = []
        self.selectedAreaIDs = []
        self.summary = nil
        self.errorMessage = nil
        self.snapshot = .empty
        self.areaNamesByID = [:]
        self.format = KanbanAreaFormat(clock: environment.clock)
    }

    // MARK: - Stand

    public func apply(_ snapshot: PlanningSnapshot) {
        self.snapshot = snapshot
        areas = snapshot.areas
            .filter { $0.archivedAt == nil }
            .sorted(by: Self.areaOrder)
        var names: [MaatID: String] = [:]
        for area in snapshot.areas where names[area.id] == nil {
            names[area.id] = area.name
        }
        areaNamesByID = names
        recompute()
    }

    /// Liest den aktuellen Stand und folgt danach `reading.updates()` im aufrufenden Task.
    /// Endet mit dem Abbruch des Tasks oder wenn der Strom endet.
    public func start() async {
        let updates = await environment.reading.updates()
        apply(await environment.reading.snapshot())
        await follow(updates)
    }

    public func select(_ areaIDs: Set<MaatID>) {
        errorMessage = nil
        selectedAreaIDs = areaIDs
        recompute()
    }

    // MARK: - Abfragen

    /// «Wartet auf: A, B» in der Reihenfolge der Blocker; `nil` ohne Blocker.
    public func blockerText(for item: PlanItem) -> String? {
        guard !item.blockers.isEmpty else {
            return nil
        }
        return "Wartet auf: " + item.blockers.map(\.title).joined(separator: ", ")
    }

    /// Erlaubt: Offen/Geblockt → In Arbeit; Offen/In Arbeit/Geblockt → Erledigt;
    /// Erledigt → Offen/In Arbeit. Termine sind nie verschiebbar.
    public func canMove(_ item: PlanItem, to column: KanbanColumn) -> Bool {
        guard let from = Self.column(of: item) else {
            return false
        }
        switch (from, column) {
        case (.open, .inProgress), (.blocked, .inProgress):
            return true
        case (.open, .done), (.inProgress, .done), (.blocked, .done):
            return true
        case (.done, .open), (.done, .inProgress):
            return true
        default:
            return false
        }
    }

    // MARK: - Handlungen

    public func move(_ id: PlanItemID, to column: KanbanColumn) async {
        errorMessage = nil
        guard let item = item(id), let from = Self.column(of: item), canMove(item, to: column) else {
            return
        }
        do {
            if from == .done {
                try await environment.writing.setCompleted(id, false)
            } else if column == .done {
                try await environment.writing.setCompleted(id, true)
            } else {
                try await environment.writing.startManually(id)
            }
        } catch {
            errorMessage = MaatText.failure("Die Aufgabe konnte nicht verschoben werden.", error)
        }
    }

    /// Beginnt eine offene oder geblockte Aufgabe; der Blockerhinweis bleibt danach bestehen.
    public func begin(_ id: PlanItemID) async {
        errorMessage = nil
        guard let item = item(id), canBegin(item) else {
            return
        }
        do {
            try await environment.writing.startManually(id)
        } catch {
            errorMessage = MaatText.failure("Die Aufgabe konnte nicht begonnen werden.", error)
        }
    }

    /// Hakt nur diese Aufgabe ab oder wieder auf; die übergeordnete Aufgabe bleibt unberührt.
    public func toggleCompleted(_ id: PlanItemID) async {
        errorMessage = nil
        guard let item = item(id), let completed = Self.isCompleted(item) else {
            return
        }
        do {
            try await environment.writing.setCompleted(id, !completed)
        } catch {
            errorMessage = MaatText.failure("Die Aufgabe konnte nicht abgehakt werden.", error)
        }
    }

    public func startTimer(_ id: PlanItemID) async {
        errorMessage = nil
        guard let item = item(id), item.entity == .reminder else {
            return
        }
        do {
            try await environment.timer.start(.task(id), plannedMinutes: nil)
        } catch {
            errorMessage = MaatText.failure("Der Timer konnte nicht gestartet werden.", error)
        }
    }

    public func open(_ id: PlanItemID) {
        errorMessage = nil
        navigation.present(.editor(.edit(id)))
    }

    // MARK: - Hilfen der Ansicht

    /// «Beginnen» nur aus «Offen» oder «Geblockt».
    func canBegin(_ item: PlanItem) -> Bool {
        canMove(item, to: .inProgress) && Self.column(of: item) != .done
    }

    /// Ziele für «Verschieben nach …» in Spaltenreihenfolge.
    func moveTargets(for item: PlanItem) -> [KanbanColumn] {
        KanbanColumn.allCases.filter { canMove(item, to: $0) }
    }

    func items(in column: KanbanColumn) -> [PlanItem] {
        switch column {
        case .open: return board.open
        case .inProgress: return board.inProgress
        case .blocked: return board.blocked
        case .done: return board.done
        }
    }

    /// Namen der Bereiche eines Eintrags, alphabetisch.
    func areaNames(for item: PlanItem) -> [String] {
        item.areaIDs.compactMap { areaNamesByID[$0] }.sorted()
    }

    func isOverdue(_ item: PlanItem) -> Bool {
        format.isOverdue(item, now: environment.clock.now())
    }

    func isCompleted(_ item: PlanItem) -> Bool {
        Self.isCompleted(item) ?? false
    }

    /// Lesbarer Kennzeichner für Ziehen und Ablegen; `nil`, wenn er sich nicht bilden lässt.
    func dragToken(for id: PlanItemID) -> String? {
        guard let data = try? JSONEncoder().encode(id) else {
            return nil
        }
        return Self.dragPrefix + data.base64EncodedString()
    }

    /// Ablegen: nur ein Kennzeichner dieses Modells mit einem erlaubten Zug wird angenommen.
    func drop(_ tokens: [String], on column: KanbanColumn) -> Bool {
        guard tokens.count == 1, let token = tokens.first, token.hasPrefix(Self.dragPrefix),
              let data = Data(base64Encoded: String(token.dropFirst(Self.dragPrefix.count))),
              let id = try? JSONDecoder().decode(PlanItemID.self, from: data),
              let item = item(id), canMove(item, to: column) else {
            return false
        }
        Task {
            await move(id, to: column)
        }
        return true
    }

    static func title(of column: KanbanColumn) -> String {
        switch column {
        case .open: return "Offen"
        case .inProgress: return "In Arbeit"
        case .blocked: return "Geblockt"
        case .done: return "Erledigt"
        }
    }

    // MARK: - Intern

    private static let dragPrefix = "maat-kanban:"

    private func recompute() {
        if selectedAreaIDs.isEmpty {
            board = Projections.kanban(areaIDs: nil, in: snapshot)
            summary = Projections.overview(areaIDs: Set(snapshot.areas.map(\.id)), in: snapshot)
        } else {
            board = Projections.kanban(areaIDs: selectedAreaIDs, in: snapshot)
            summary = Projections.overview(areaIDs: selectedAreaIDs, in: snapshot)
        }
    }

    private func item(_ id: PlanItemID) -> PlanItem? {
        snapshot.items.first { $0.id == id }
    }

    private func follow(_ stream: AsyncStream<PlanningSnapshot>) async {
        for await snapshot in stream {
            apply(snapshot)
        }
    }

    /// Spalte einer Aufgabe wie in `Projections.kanban`; `nil` bei Terminen.
    private static func column(of item: PlanItem) -> KanbanColumn? {
        guard item.entity == .reminder else {
            return nil
        }
        return item.kanban
            ?? KanbanRules.column(
                isCompleted: item.reminder?.isCompleted ?? false,
                hasOpenPrerequisite: !item.blockers.isEmpty,
                startedAt: item.record?.startedAt
            )
    }

    /// Erledigt-Stand einer Aufgabe; `nil` bei Terminen.
    private static func isCompleted(_ item: PlanItem) -> Bool? {
        guard item.entity == .reminder else {
            return nil
        }
        if let reminder = item.reminder {
            return reminder.isCompleted
        }
        return column(of: item) == .done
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
