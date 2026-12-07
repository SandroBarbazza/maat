import Foundation
import MaatCore
import Observation

/// Tagesansicht «Heute»: Termine und Arbeitsblöcke mit fälligen, vorgemerkten und überfälligen
/// Aufgaben für `navigation.focusDay` (S10, S11).
///
/// Eigenschaften, die im Modell liegen und nicht in der Ansicht:
/// - Verschieben schreibt nie; es öffnet die Umplanung mit genau einem Block.
/// - Abhaken zeigt nie einen Erfolg vor dem Dienst; die Anzeige folgt dem nächsten Stand.
/// - Neue Termine erhalten Zeiten nur aus einer Geste des Nutzers.
/// - «Jetzt», «Als Nächstes» und «heute» rechnen mit der Uhr und ihrem Kalender.
@MainActor @Observable public final class TodayModel {
    public private(set) var day: DayKey
    public private(set) var plan: DayPlan
    /// Zeitgebundener Eintrag, der `clock.now()` enthält; bei mehreren der früheste.
    public private(set) var current: PlanItem?
    /// Nächster zeitgebundener Eintrag des Tages nach `clock.now()`.
    public private(set) var next: PlanItem?
    /// Zeitgebundene Einträge des Tages, die einen anderen schneiden.
    public private(set) var overlapping: Set<PlanItemID>
    /// Nur wenn der gezeigte Tag heute ist.
    public private(set) var showsOverdue: Bool
    public private(set) var access: [AppleEntity: AccessState]
    public private(set) var issues: [PlanningIssue]
    public private(set) var errorMessage: String?

    /// Zeitpunkt der letzten Rechnung; für die Jetzt-Linie der Ansicht.
    private(set) var now: Date

    @ObservationIgnored private let environment: AppEnvironment
    @ObservationIgnored private let navigation: NavigationModel
    /// Zuletzt übernommener Stand; `nil` vor dem ersten.
    @ObservationIgnored private var snapshot: PlanningSnapshot?
    /// Einträge, deren Abhaken gerade läuft; ein zweiter Klick sendet nichts.
    @ObservationIgnored private var completing: Set<PlanItemID>

    public init(environment: AppEnvironment, navigation: NavigationModel) {
        self.environment = environment
        self.navigation = navigation
        let focus = navigation.focusDay
        let now = environment.clock.now()
        self.day = focus
        self.plan = DayPlan(day: focus, timed: [], allDay: [], due: [], earmarked: [], overdue: [])
        self.current = nil
        self.next = nil
        self.overlapping = []
        self.showsOverdue = DayKey(now, calendar: environment.clock.calendar) == focus
        self.access = [:]
        self.issues = []
        self.errorMessage = nil
        self.now = now
        self.snapshot = nil
        self.completing = []
    }

    /// Rechnet den Stand für `navigation.focusDay` und die aktuelle Uhrzeit.
    public func apply(_ snapshot: PlanningSnapshot) {
        self.snapshot = snapshot
        let calendar = environment.clock.calendar
        let focus = navigation.focusDay
        let plan = Projections.day(focus, in: snapshot, calendar: calendar)
        day = focus
        self.plan = plan
        access = snapshot.access
        issues = snapshot.issues
        overlapping = PlanDisplay.overlapping(plan.timed)
        refreshNow()
    }

    /// Liest den aktuellen Stand und folgt danach `reading.updates()`; endet mit dem Abbruch des
    /// Tasks oder wenn der Strom endet.
    public func start() async {
        let updates = await environment.reading.updates()
        apply(await environment.reading.snapshot())
        await follow(updates)
    }

    public func toggleCompleted(_ id: PlanItemID) async {
        errorMessage = nil
        guard !completing.contains(id) else {
            return
        }
        guard let item = PlanDisplay.lookup(id, in: snapshot) else {
            errorMessage = "Der Eintrag wurde nicht gefunden."
            return
        }
        let completed = !(item.reminder?.isCompleted ?? false)
        completing.insert(id)
        defer { completing.remove(id) }
        do {
            try await environment.writing.setCompleted(id, completed)
        } catch {
            let action = completed
                ? "Der Eintrag konnte nicht abgehakt werden."
                : "Der Eintrag konnte nicht wieder geöffnet werden."
            errorMessage = MaatText.failure(action, error)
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

    /// Neue Aufgabe ohne Vorgaben (keine Zeitvorschläge).
    public func newTask() {
        errorMessage = nil
        navigation.present(.editor(.newTask(NewTaskSeed())))
    }

    /// Neuer Termin; Beginn und Dauer nur aus einer Geste des Nutzers, sonst leer.
    public func newEvent(start: Date?, minutes: Int?) {
        errorMessage = nil
        navigation.present(PlanDisplay.newEventRequest(start: start, minutes: minutes))
    }

    /// Aufgabe: `.task(id)`; Arbeitsblock: `.block(id, activeTask: nil)`; ohne geplante Minuten.
    public func startTimer(_ id: PlanItemID) async {
        errorMessage = nil
        guard let item = PlanDisplay.lookup(id, in: snapshot) else {
            errorMessage = "Der Eintrag wurde nicht gefunden."
            return
        }
        let target: TimerTarget
        if item.entity == .reminder {
            target = .task(id)
        } else if item.isWorkBlock {
            target = .block(id, activeTask: nil)
        } else {
            errorMessage = "Der Timer läuft auf Aufgaben und Arbeitsblöcken."
            return
        }
        do {
            try await environment.timer.start(target, plannedMinutes: nil)
        } catch {
            errorMessage = MaatText.failure("Der Timer konnte nicht gestartet werden.", error)
        }
    }

    public func requestAccess(_ entity: AppleEntity) async {
        errorMessage = nil
        do {
            let state = try await environment.reading.requestAccess(entity)
            access[entity] = state
        } catch {
            errorMessage = MaatText.failure("Der Zugriff konnte nicht angefragt werden.", error)
        }
    }

    // MARK: Für die Ansicht

    /// Lädt beim Blättern den gezeigten Tag, wenn er ausserhalb des geladenen Fensters liegt
    /// (genau ein `setWindow`); sonst rechnet es den letzten Stand für den neuen Tag.
    func ensureWindow() async {
        let interval = navigation.focusDay.interval(in: environment.clock.calendar)
        if let snapshot, PlanDisplay.covers(snapshot.window, interval) {
            apply(snapshot)
            return
        }
        do {
            let loaded = try await environment.reading.setWindow(interval)
            // Ein abgebrochener Aufruf gehört zu einem inzwischen verlassenen Tag.
            guard !Task.isCancelled else {
                return
            }
            apply(loaded)
        } catch {
            errorMessage = MaatText.failure("Der Tag konnte nicht geladen werden.", error)
        }
    }

    /// Rechnet «Jetzt», «Als Nächstes» und «heute» mit der aktuellen Uhrzeit neu.
    func refreshNow() {
        let now = environment.clock.now()
        self.now = now
        let isToday = DayKey(now, calendar: environment.clock.calendar) == day
        showsOverdue = isToday
        current = isToday ? PlanDisplay.current(in: plan.timed, now: now) : nil
        next = isToday ? PlanDisplay.next(in: plan.timed, now: now) : nil
    }

    var calendar: Calendar {
        environment.clock.calendar
    }

    /// Heute nach der Uhr der Umgebung.
    var today: DayKey {
        ShellActions.today(in: environment)
    }

    private func follow(_ stream: AsyncStream<PlanningSnapshot>) async {
        for await snapshot in stream {
            apply(snapshot)
        }
    }
}
