import Foundation
import MaatCore
import Observation

/// Zustand der Timer-Leiste. Spiegelt `TimerState` des Timer-Dienstes und den Planungsstand;
/// die Sekunden laufen zwischen den Zustandsmeldungen lokal weiter. Zeitlogik und Buchung
/// liegen im Dienst; das Modell erfindet nie einen Zustand und handelt nie von sich aus.
@MainActor @Observable public final class TimerBarModel {
    public private(set) var state: TimerState
    /// Titel der aktiven Aufgabe; `nil` = ohne Aufgabe.
    public private(set) var activeTitle: String?
    public private(set) var blockTitle: String?
    /// Aufgaben des laufenden Blocks.
    public private(set) var checklist: [PlanItem]
    /// Schätzung der aktiven Aufgabe.
    public private(set) var estimateMinutes: Int?
    /// Bisher auf die aktive Aufgabe gebucht.
    public private(set) var bookedSeconds: Int
    public private(set) var showsOverrunPrompt: Bool
    /// Frei wählbare Dauer für den nächsten Start, Vorgabe 25.
    public var plannedMinutes: Int
    public private(set) var errorMessage: String?

    private var snapshot: PlanningSnapshot

    @ObservationIgnored private let environment: AppEnvironment
    @ObservationIgnored private let navigation: NavigationModel
    /// Für diese Sitzung ausgeblendet («Weiter ohne Verlängerung»).
    @ObservationIgnored private var isDismissed: Bool
    @ObservationIgnored private var dismissedSessionID: MaatID?
    /// Lokal erkannte Schwellen (Ablauf der Dauer, Blockende), die bereits beantwortet sind.
    @ObservationIgnored private var answeredMarks: Set<OverrunMark>

    public init(environment: AppEnvironment, navigation: NavigationModel) {
        self.environment = environment
        self.navigation = navigation
        self.state = TimerState.idle(asOf: environment.clock.now())
        self.activeTitle = nil
        self.blockTitle = nil
        self.checklist = []
        self.estimateMinutes = nil
        self.bookedSeconds = 0
        self.showsOverrunPrompt = false
        self.plannedMinutes = 25
        self.errorMessage = nil
        self.snapshot = .empty
        self.isDismissed = false
        self.dismissedSessionID = nil
        self.answeredMarks = []
    }

    // MARK: - Zustand übernehmen

    public func apply(_ state: TimerState) {
        self.state = state
        if isDismissed, state.sessionID != dismissedSessionID {
            isDismissed = false
            dismissedSessionID = nil
        }
        answeredMarks = answeredMarks.filter { $0.sessionID == state.sessionID }
        showsOverrunPrompt = state.phase != .idle && state.isOverrun && !isDismissed
        recompute()
    }

    public func apply(_ snapshot: PlanningSnapshot) {
        self.snapshot = snapshot
        recompute()
    }

    /// Liest den aktuellen Stand einmal und folgt danach `timer.updates()` und `reading.updates()`.
    /// Endet mit dem Abbruch des Tasks; danach ändert sich nichts mehr.
    public func start() async {
        let states = await environment.timer.updates()
        let snapshots = await environment.reading.updates()

        let current = await environment.timer.state()
        let currentSnapshot = await environment.reading.snapshot()
        guard !Task.isCancelled else {
            return
        }
        apply(current)
        apply(currentSnapshot)

        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                await self.follow(states)
            }
            group.addTask {
                await self.follow(snapshots)
            }
        }
    }

    // MARK: - Anzeige

    /// Gearbeitete Sekunden der Sitzung; im Zustand `running` zuzüglich der Zeit seit `state.asOf`.
    public func elapsedSeconds(at now: Date) -> Int {
        state.workedSeconds + runningSeconds(since: state.asOf, now: now)
    }

    /// Schätzung minus Gebuchtes der aktiven Aufgabe, auf ganze Minuten aufgerundet, nie negativ.
    public func remainingMinutes(at now: Date) -> Int? {
        guard currentTask != nil, let estimate = estimateMinutes else {
            return nil
        }
        let spent = bookedSeconds + runningSeconds(since: state.asOf, now: now)
        let remainingSeconds = estimate * 60 - spent
        guard remainingSeconds > 0 else {
            return 0
        }
        return (remainingSeconds + 59) / 60
    }

    // MARK: - Handlungen

    public func startOn(_ id: PlanItemID, usePlannedMinutes: Bool) async {
        let isWorkBlock = snapshot.items.first(where: { $0.id == id })?.isWorkBlock ?? false
        let target: TimerTarget = isWorkBlock ? .block(id, activeTask: nil) : .task(id)
        let minutes = usePlannedMinutes ? plannedMinutes : nil
        let timer = environment.timer
        await perform("Der Timer konnte nicht gestartet werden.") {
            try await timer.start(target, plannedMinutes: minutes)
        }
    }

    public func pause() async {
        let timer = environment.timer
        await perform("Der Timer konnte nicht pausiert werden.") {
            try await timer.pause()
        }
    }

    public func resume() async {
        let timer = environment.timer
        await perform("Der Timer konnte nicht fortgesetzt werden.") {
            try await timer.resume()
        }
    }

    public func stop() async {
        let timer = environment.timer
        await perform("Der Timer konnte nicht gestoppt werden.") {
            try await timer.stop()
        }
    }

    /// `nil` = «Ohne Aufgabe».
    public func switchTo(_ task: PlanItemID?) async {
        let timer = environment.timer
        await perform("Die aktive Aufgabe konnte nicht gewechselt werden.") {
            try await timer.switchTask(task)
        }
    }

    /// Verlängert den Block. Betrifft das andere Blöcke, öffnet sich die Umplanung; geschrieben
    /// wird dann nichts, und der Hinweis bleibt stehen.
    public func extend(until end: Date) async {
        do {
            let outcome = try await environment.timer.extendBlock(until: end)
            errorMessage = nil
            switch outcome {
            case .extended:
                answeredMarks.formUnion(crossedMarks(at: environment.clock.now()))
                showsOverrunPrompt = false
            case .needsReschedule(let plan):
                navigation.present(.plan(plan))
            }
        } catch {
            errorMessage = MaatText.failure("Der Block konnte nicht verlängert werden.", error)
        }
    }

    /// «Weiter ohne Verlängerung»: blendet den Hinweis für diese Sitzung aus; ruft nichts auf.
    public func dismissOverrun() {
        isDismissed = true
        dismissedSessionID = state.sessionID
        showsOverrunPrompt = false
    }

    /// Setzt den Restaufwand der aktiven Aufgabe; ohne aktive Aufgabe geschieht nichts.
    public func setRemaining(minutes: Int) async {
        guard let task = state.activeTask else {
            return
        }
        do {
            try await environment.writing.setRemaining(task, minutes: minutes)
            errorMessage = nil
        } catch {
            errorMessage = MaatText.failure("Der Restaufwand konnte nicht gespeichert werden.", error)
        }
    }

    // MARK: - Für die View (nicht öffentlich)

    /// Zeitpunkt der App-Uhr.
    func now() -> Date {
        environment.clock.now()
    }

    /// Sekundentakt der View: erkennt lokal, dass die geplante Dauer abgelaufen oder das
    /// Blockende erreicht ist, und zeigt den Hinweis. Ruft keinen Dienst auf.
    func tick(at now: Date) {
        guard !isDismissed, !showsOverrunPrompt else {
            return
        }
        if !crossedMarks(at: now).subtracting(answeredMarks).isEmpty {
            showsOverrunPrompt = true
        }
    }

    /// Laufender Arbeitsblock des Planungsstands zum Zeitpunkt `now`, für den Start im Leerlauf.
    func runningWorkBlock(at now: Date) -> PlanItem? {
        snapshot.items.first { item in
            guard item.isWorkBlock, let event = item.event, !event.isAllDay else {
                return false
            }
            return event.start <= now && now < event.end
        }
    }

    // MARK: - Intern

    private var currentTask: PlanItemID? {
        state.phase == .idle ? nil : state.activeTask
    }

    private var currentBlock: PlanItemID? {
        state.phase == .idle ? nil : state.block
    }

    private func item(_ id: PlanItemID?) -> PlanItem? {
        guard let id else {
            return nil
        }
        return snapshot.items.first { $0.id == id }
    }

    private func recompute() {
        let task = item(currentTask)
        let block = item(currentBlock)
        activeTitle = task?.title
        estimateMinutes = task?.estimateMinutes
        bookedSeconds = task?.bookedSeconds ?? 0
        blockTitle = block?.title
        checklist = block?.checklist.compactMap { item($0) } ?? []
    }

    private func runningSeconds(since asOf: Date, now: Date) -> Int {
        guard state.phase == .running else {
            return 0
        }
        let seconds = now.timeIntervalSince(asOf)
        guard seconds > 0 else {
            return 0
        }
        return Int(seconds)
    }

    /// Schwellen, die die laufende Sitzung zum Zeitpunkt `now` erreicht hat.
    private func crossedMarks(at now: Date) -> Set<OverrunMark> {
        guard state.phase == .running else {
            return []
        }
        var marks: Set<OverrunMark> = []
        if let minutes = state.plannedMinutes, elapsedSeconds(at: now) >= minutes * 60 {
            marks.insert(.planned(session: state.sessionID, minutes: minutes))
        }
        if let end = state.blockEnd, now >= end {
            marks.insert(.blockEnd(session: state.sessionID, end: end))
        }
        return marks
    }

    /// Führt eine Timer-Handlung aus und übernimmt danach den Zustand, den der Dienst meldet.
    private func perform(_ failure: String, _ action: () async throws -> Void) async {
        do {
            try await action()
            errorMessage = nil
        } catch {
            errorMessage = MaatText.failure(failure, error)
        }
        apply(await environment.timer.state())
    }

    private func follow(_ stream: AsyncStream<TimerState>) async {
        for await state in stream {
            if Task.isCancelled {
                break
            }
            apply(state)
        }
    }

    private func follow(_ stream: AsyncStream<PlanningSnapshot>) async {
        for await snapshot in stream {
            if Task.isCancelled {
                break
            }
            apply(snapshot)
        }
    }
}

/// Eine lokal erkannte Überschreitung: Ablauf der geplanten Dauer oder Erreichen des Blockendes.
private enum OverrunMark: Hashable {
    case planned(session: MaatID?, minutes: Int)
    case blockEnd(session: MaatID?, end: Date)

    var sessionID: MaatID? {
        switch self {
        case .planned(let session, _), .blockEnd(let session, _):
            return session
        }
    }
}
