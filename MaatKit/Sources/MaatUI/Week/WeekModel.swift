import Foundation
import MaatCore
import Observation

/// Wochenansicht: Zeitblöcke und Fristen von Montag bis Sonntag der Woche von
/// `navigation.focusDay` (S10). Verschieben schreibt nie; es öffnet die Umplanung.
@MainActor @Observable public final class WeekModel {
    public private(set) var week: WeekPlan
    /// Zeitgebundene Einträge der Woche, die einen anderen schneiden.
    public private(set) var overlapping: Set<PlanItemID>
    public private(set) var errorMessage: String?

    /// Zeitpunkt der letzten Rechnung; für die Kennzeichnung laufender Einträge.
    private(set) var now: Date

    @ObservationIgnored private let environment: AppEnvironment
    @ObservationIgnored private let navigation: NavigationModel
    /// Zuletzt übernommener Stand; `nil` vor dem ersten.
    @ObservationIgnored private var snapshot: PlanningSnapshot?

    public init(environment: AppEnvironment, navigation: NavigationModel) {
        self.environment = environment
        self.navigation = navigation
        self.week = Projections.week(containing: navigation.focusDay, in: .empty, calendar: environment.clock.calendar)
        self.overlapping = []
        self.errorMessage = nil
        self.now = environment.clock.now()
        self.snapshot = nil
    }

    /// Rechnet die Woche von `navigation.focusDay`.
    public func apply(_ snapshot: PlanningSnapshot) {
        self.snapshot = snapshot
        let week = Projections.week(containing: navigation.focusDay, in: snapshot, calendar: environment.clock.calendar)
        self.week = week
        overlapping = PlanDisplay.overlapping(week.days.flatMap(\.timed))
        now = environment.clock.now()
    }

    /// Liest den aktuellen Stand und folgt danach `reading.updates()`; endet mit dem Abbruch des
    /// Tasks oder wenn der Strom endet.
    public func start() async {
        let updates = await environment.reading.updates()
        apply(await environment.reading.snapshot())
        await follow(updates)
    }

    /// Liegt die gezeigte Woche (Montag 00:00 bis folgender Montag 00:00) nicht vollständig im
    /// geladenen Fenster, lädt genau ein `setWindow` sie; sonst rechnet es den letzten Stand neu.
    public func ensureWindow() async {
        let interval = PlanDisplay.weekInterval(containing: navigation.focusDay, calendar: environment.clock.calendar)
        if let snapshot, PlanDisplay.covers(snapshot.window, interval) {
            apply(snapshot)
            return
        }
        do {
            let loaded = try await environment.reading.setWindow(interval)
            // Ein abgebrochener Aufruf gehört zu einer inzwischen verlassenen Woche.
            guard !Task.isCancelled else {
                return
            }
            apply(loaded)
        } catch {
            errorMessage = MaatText.failure("Die Woche konnte nicht geladen werden.", error)
        }
    }

    public func open(_ id: PlanItemID) {
        errorMessage = nil
        navigation.present(.editor(.edit(id)))
    }

    /// Öffnet die Umplanung; schreibt nichts und ruft keine Fassade auf.
    public func requestMove(_ id: PlanItemID, toStart: Date) {
        errorMessage = nil
        navigation.present(PlanDisplay.moveRequest(id, toStart: toStart, snapshot: snapshot))
    }

    /// Neuer Termin; Beginn und Dauer nur aus einer Geste des Nutzers, sonst leer.
    public func newEvent(start: Date?, minutes: Int?) {
        errorMessage = nil
        navigation.present(PlanDisplay.newEventRequest(start: start, minutes: minutes))
    }

    /// Zeigt den Tag in «Heute».
    public func showDay(_ day: DayKey) {
        errorMessage = nil
        navigation.focusDay = day
        navigation.show(.today)
    }

    // MARK: Für die Ansicht

    /// Aktualisiert die Uhrzeit für die Kennzeichnung laufender Einträge.
    func refreshNow() {
        now = environment.clock.now()
    }

    var calendar: Calendar {
        environment.clock.calendar
    }

    /// Montag der gezeigten Woche; Schlüssel für das Nachladen beim Blättern.
    var weekStart: DayKey {
        PlanDisplay.weekDays(containing: navigation.focusDay, calendar: environment.clock.calendar).first
            ?? navigation.focusDay
    }

    var today: DayKey {
        ShellActions.today(in: environment)
    }

    func shiftWeek(by weeks: Int) {
        navigation.shiftWeek(by: weeks, calendar: environment.clock.calendar)
    }

    func goToToday() {
        navigation.goToToday(today)
    }

    private func follow(_ stream: AsyncStream<PlanningSnapshot>) async {
        for await snapshot in stream {
            apply(snapshot)
        }
    }
}
