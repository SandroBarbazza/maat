import Foundation
import MaatCore
import Synchronization

/// Double für `TimerControlling` (C8).
///
/// - `state()` liefert `stateValue` (Vorgabe: `.idle` zum 1970-01-01).
/// - `updates()` liefert je Aufruf einen eigenen Strom aus `states`.
/// - Steuermethoden zeichnen auf und werfen auf Wunsch; sie ändern `stateValue` nicht
///   (dafür `onCall` verwenden).
/// - `extendBlock(until:)` liefert `extendAnswer`, sonst `.extended(until:)` mit dem übergebenen Ende.
final class TimerControllingDouble: TimerControlling, RecordingDouble {
    enum Call: DoubleCall, Equatable {
        case state
        case updates
        case start(TimerTarget, plannedMinutes: Int?)
        case pause
        case resume
        case stop
        case switchTask(PlanItemID?)
        case extendBlock(until: Date)

        enum Method: Hashable, Sendable, CaseIterable {
            case state, updates, start, pause, resume, stop, switchTask, extendBlock
        }

        var method: Method {
            switch self {
            case .state: .state
            case .updates: .updates
            case .start: .start
            case .pause: .pause
            case .resume: .resume
            case .stop: .stop
            case .switchTask: .switchTask
            case .extendBlock: .extendBlock
            }
        }
    }

    private struct Answers {
        var state: TimerState
        var extend: ExtensionOutcome?
    }

    let core = DoubleCore<Call>()
    /// Quelle der Ströme aus `updates()`.
    let states = ControllableStream<TimerState>()
    private let answers: Mutex<Answers>

    init(state: TimerState = .idle(asOf: Date(timeIntervalSince1970: 0))) {
        answers = Mutex(Answers(state: state))
    }

    var stateValue: TimerState {
        get { answers.withLock { $0.state } }
        set { answers.withLock { $0.state = newValue } }
    }

    /// `nil`: `extendBlock(until:)` liefert `.extended(until:)` mit dem übergebenen Ende.
    var extendAnswer: ExtensionOutcome? {
        get { answers.withLock { $0.extend } }
        set { answers.withLock { $0.extend = newValue } }
    }

    func state() async -> TimerState {
        await core.pass(.state)
        return stateValue
    }

    func updates() async -> AsyncStream<TimerState> {
        let stream = states.makeStream()
        await core.pass(.updates)
        return stream
    }

    func start(_ target: TimerTarget, plannedMinutes: Int?) async throws {
        try await core.enter(.start(target, plannedMinutes: plannedMinutes))
    }

    func pause() async throws {
        try await core.enter(.pause)
    }

    func resume() async throws {
        try await core.enter(.resume)
    }

    func stop() async throws {
        try await core.enter(.stop)
    }

    func switchTask(_ task: PlanItemID?) async throws {
        try await core.enter(.switchTask(task))
    }

    func extendBlock(until end: Date) async throws -> ExtensionOutcome {
        try await core.enter(.extendBlock(until: end))
        return extendAnswer ?? .extended(until: end)
    }
}

/// Double für `TimeReporting` (C8): `report(_:)` liefert `reportValue` (Vorgabe: leerer Bericht).
final class TimeReportingDouble: TimeReporting, RecordingDouble {
    enum Call: DoubleCall, Equatable {
        case report(TimeQuery)

        enum Method: Hashable, Sendable, CaseIterable {
            case report
        }

        var method: Method { .report }
    }

    let core = DoubleCore<Call>()
    private let answer: Mutex<TimeReport>

    init(report: TimeReport = TimeReport(perTask: [:], perBlock: [:], perArea: [:], combinedSeconds: 0)) {
        answer = Mutex(report)
    }

    var reportValue: TimeReport {
        get { answer.withLock { $0 } }
        set { answer.withLock { $0 = newValue } }
    }

    /// Alle Anfragen in Reihenfolge.
    var queries: [TimeQuery] {
        calls.map { call in
            switch call {
            case .report(let query): query
            }
        }
    }

    func report(_ query: TimeQuery) async throws -> TimeReport {
        try await core.enter(.report(query))
        return reportValue
    }
}

/// Double für `Rescheduling` (C9).
///
/// - `plan(_:)` liefert `planAnswer`, sonst einen Plan ohne Änderungen und Konflikte zur Anfrage.
/// - `apply(_:selected:)` liefert `applyAnswer`, sonst alle ausgewählten Änderungen des Plans
///   (in Planreihenfolge) als angewendet.
final class ReschedulingDouble: Rescheduling, RecordingDouble {
    enum Call: DoubleCall, Equatable {
        case plan(MoveRequest)
        case apply(ReschedulePlan, selected: Set<MaatID>)

        enum Method: Hashable, Sendable, CaseIterable {
            case plan, apply
        }

        var method: Method {
            switch self {
            case .plan: .plan
            case .apply: .apply
            }
        }
    }

    private struct Answers {
        var plan: ReschedulePlan?
        var apply: ApplyResult?
    }

    let core = DoubleCore<Call>()
    private let answers = Mutex(Answers())

    init() {}

    var planAnswer: ReschedulePlan? {
        get { answers.withLock { $0.plan } }
        set { answers.withLock { $0.plan = newValue } }
    }

    var applyAnswer: ApplyResult? {
        get { answers.withLock { $0.apply } }
        set { answers.withLock { $0.apply = newValue } }
    }

    func plan(_ request: MoveRequest) async throws -> ReschedulePlan {
        try await core.enter(.plan(request))
        return planAnswer ?? ReschedulePlan(request: request, changes: [], conflicts: [])
    }

    func apply(_ plan: ReschedulePlan, selected: Set<MaatID>) async throws -> ApplyResult {
        try await core.enter(.apply(plan, selected: selected))
        if let answer = applyAnswer {
            return answer
        }
        let applied = plan.changes.map(\.id).filter { selected.contains($0) }
        return ApplyResult(applied: applied, failed: [:])
    }
}
