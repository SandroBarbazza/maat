import Foundation
import MaatCore
import Observation

/// Zustand der Bereichsansicht: Termine, Aufgaben, Fristen, gebuchte Zeit und Verlauf eines
/// Bereichs, unverändert aus `Projections.overview`. Schreibt nur über die Schreibfassade.
@MainActor @Observable public final class AreaModel {
    /// `nil`, wenn der Bereich nicht mehr existiert.
    public private(set) var area: Area?
    public private(set) var overview: AreaOverview?
    /// Verknüpfte Kalender und Listen in der Reihenfolge von `snapshot.calendars`.
    public private(set) var sources: [AppleCalendar]
    public private(set) var errorMessage: String?

    @ObservationIgnored private let areaID: MaatID
    @ObservationIgnored private let environment: AppEnvironment
    @ObservationIgnored private let navigation: NavigationModel
    @ObservationIgnored private var snapshot: PlanningSnapshot
    @ObservationIgnored let format: KanbanAreaFormat

    public init(areaID: MaatID, environment: AppEnvironment, navigation: NavigationModel) {
        self.areaID = areaID
        self.environment = environment
        self.navigation = navigation
        self.area = nil
        self.overview = nil
        self.sources = []
        self.errorMessage = nil
        self.snapshot = .empty
        self.format = KanbanAreaFormat(clock: environment.clock)
    }

    // MARK: - Stand

    public func apply(_ snapshot: PlanningSnapshot) {
        self.snapshot = snapshot
        guard let area = snapshot.areas.first(where: { $0.id == areaID }) else {
            self.area = nil
            overview = nil
            sources = []
            return
        }
        self.area = area
        overview = Projections.overview(areaIDs: [areaID], in: snapshot)
        let linked = Set(snapshot.areaSources.filter { $0.areaID == areaID }.map(\.calendarID))
        var seen = Set<String>()
        sources = snapshot.calendars.filter { linked.contains($0.id) && seen.insert($0.id).inserted }
    }

    /// Liest den aktuellen Stand und folgt danach `reading.updates()` im aufrufenden Task.
    /// Endet mit dem Abbruch des Tasks oder wenn der Strom endet.
    public func start() async {
        let updates = await environment.reading.updates()
        apply(await environment.reading.snapshot())
        await follow(updates)
    }

    // MARK: - Handlungen

    public func newTask() {
        errorMessage = nil
        navigation.present(.editor(.newTask(NewTaskSeed(areaID: areaID))))
    }

    /// Ohne Zeiten: Zeitpunkt und Dauer legt der Nutzer im Editor selbst fest.
    public func newEvent() {
        errorMessage = nil
        navigation.present(
            .editor(.newEvent(NewEventSeed(start: nil, end: nil, areaID: areaID, isWorkBlock: false, tasks: [])))
        )
    }

    public func open(_ id: PlanItemID) {
        errorMessage = nil
        navigation.present(.editor(.edit(id)))
    }

    /// Hakt nur diese Aufgabe ab oder wieder auf.
    public func toggleCompleted(_ id: PlanItemID) async {
        errorMessage = nil
        guard let item = item(id), item.entity == .reminder else {
            return
        }
        let completed = item.reminder?.isCompleted ?? (item.kanban == .done)
        do {
            try await environment.writing.setCompleted(id, !completed)
        } catch {
            errorMessage = MaatText.failure("Die Aufgabe konnte nicht abgehakt werden.", error)
        }
    }

    /// Entfernt die Zuordnung zu diesem Bereich; der Eintrag selbst bleibt bestehen.
    public func unassign(_ id: PlanItemID) async {
        errorMessage = nil
        guard item(id) != nil else {
            return
        }
        do {
            try await environment.writing.setAssignment(id, areaID: areaID, assigned: false)
        } catch {
            errorMessage = MaatText.failure("Die Aufgabe konnte nicht aus dem Bereich entfernt werden.", error)
        }
    }

    // MARK: - Hilfen der Ansicht

    func isOverdue(_ item: PlanItem) -> Bool {
        format.isOverdue(item, now: environment.clock.now())
    }

    // MARK: - Intern

    private func item(_ id: PlanItemID) -> PlanItem? {
        snapshot.items.first { $0.id == id }
    }

    private func follow(_ stream: AsyncStream<PlanningSnapshot>) async {
        for await snapshot in stream {
            apply(snapshot)
        }
    }
}
