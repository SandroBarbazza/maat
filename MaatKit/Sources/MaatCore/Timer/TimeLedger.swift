import Foundation

/// Faltet Sitzungsereignisse zu Segmenten und Zeiten (L16). Rein: kein Port, keine Uhr.
///
/// - Ordnung: nach Zeitpunkt; bei Gleichstand `start`, `resume`, `switchTask`, `pause`, `stop`, dann
///   aufsteigende ID. Von Ereignissen mit gleicher ID zählt das erste dieser Ordnung.
/// - Ereignisse nach `now` und Ereignisse einer Sitzung vor ihrem ersten `start` zählen nicht.
/// - Ein Segment beginnt bei `start`, `resume` oder `switchTask` und endet beim nächsten `pause`,
///   `switchTask` oder `stop`; ein offenes Segment endet bei `now`. Segmente ohne Dauer entfallen.
/// - Das erste `stop` beendet die Sitzung endgültig. `pause` ohne laufendes Segment und `resume` ohne
///   Pause sind ohne Wirkung. `switchTask` in der Pause wechselt nur die aktive Aufgabe.
/// - Die aktive Aufgabe kommt nur aus `start` und `switchTask`.
/// - Summen werden je Summe einmal auf ganze Sekunden abgerundet.
public enum TimeLedger {
    public static func segments(_ events: [SessionEvent], now: Date) -> [WorkSegment] {
        folds(events, now: now)
            .flatMap(\.segments)
            .sorted(by: segmentPrecedes)
    }

    public static func bookedSeconds(byTask events: [SessionEvent], now: Date) -> [MaatID: Int] {
        var totals: [MaatID: TimeInterval] = [:]
        for segment in segments(events, now: now) {
            guard let task = segment.taskItemID else { continue }
            totals[task, default: 0] += segment.end.timeIntervalSince(segment.start)
        }
        return wholeSecondsByKey(totals)
    }

    public static func state(session: WorkSession?, events: [SessionEvent], blockEnd: Date?, now: Date) -> TimerState {
        guard let session else { return .idle(asOf: now) }
        let own = events.filter { $0.sessionID == session.id }
        guard let fold = folds(own, now: now).first, !fold.isStopped else {
            return .idle(asOf: now)
        }
        let worked = wholeSeconds(fold.segments.reduce(0) { $0 + $1.end.timeIntervalSince($1.start) })
        var isOverrun = false
        if let blockEnd, now >= blockEnd {
            isOverrun = true
        }
        if let planned = session.plannedMinutes, Double(worked) >= Double(planned) * 60 {
            isOverrun = true
        }
        return TimerState(
            phase: fold.isRunning ? .running : .paused,
            sessionID: session.id,
            block: session.blockItemID.map(PlanItemID.record),
            activeTask: fold.activeTask.map(PlanItemID.record),
            startedAt: fold.startedAt,
            workedSeconds: worked,
            asOf: now,
            plannedMinutes: session.plannedMinutes,
            blockEnd: blockEnd,
            isOverrun: isOverrun
        )
    }

    // MARK: Intern (auch für TimerService)

    /// Gefalteter Stand einer Sitzung mit `start`.
    struct SessionFold: Sendable, Equatable {
        var sessionID: MaatID
        var startedAt: Date
        var segments: [WorkSegment]
        var isRunning: Bool
        var isStopped: Bool
        var activeTask: MaatID?
    }

    /// Je Sitzung mit gültigem `start` ein Stand, geordnet nach Sitzungs-ID.
    static func folds(_ events: [SessionEvent], now: Date) -> [SessionFold] {
        var order: [MaatID] = []
        var bySession: [MaatID: [SessionEvent]] = [:]
        for event in canonical(events, now: now) {
            if bySession[event.sessionID] == nil {
                order.append(event.sessionID)
            }
            bySession[event.sessionID, default: []].append(event)
        }
        return order
            .compactMap { sessionID in bySession[sessionID].flatMap { fold(sessionID, $0, now: now) } }
            .sorted { $0.sessionID.description < $1.sessionID.description }
    }

    /// Sitzungen ohne `stop`, aufsteigend nach Startzeitpunkt, dann Sitzungs-ID; die letzte ist die jüngste.
    static func openSessions(_ events: [SessionEvent], now: Date) -> [SessionFold] {
        folds(events, now: now)
            .filter { !$0.isStopped }
            .sorted { lhs, rhs in
                if lhs.startedAt != rhs.startedAt { return lhs.startedAt < rhs.startedAt }
                return lhs.sessionID.description < rhs.sessionID.description
            }
    }

    /// Auf ganze Sekunden abgerundet; Rundungsfehler der Gleitkommarechnung unter einer Mikrosekunde zählen nicht.
    static func wholeSeconds(_ interval: TimeInterval) -> Int {
        guard interval.isFinite, interval > 0 else { return 0 }
        let capped = min(interval + 1e-6, 1e15)
        return Int(capped.rounded(.down))
    }

    /// Abgerundete Summen ohne Nulleinträge.
    static func wholeSecondsByKey(_ totals: [MaatID: TimeInterval]) -> [MaatID: Int] {
        var result: [MaatID: Int] = [:]
        for (key, value) in totals {
            let seconds = wholeSeconds(value)
            if seconds > 0 {
                result[key] = seconds
            }
        }
        return result
    }

    // MARK: Privat

    /// Bis `now`, geordnet, jede ID einmal.
    private static func canonical(_ events: [SessionEvent], now: Date) -> [SessionEvent] {
        var seen = Set<MaatID>()
        var result: [SessionEvent] = []
        for event in events.sorted(by: eventPrecedes) where seen.insert(event.id).inserted {
            if event.at <= now {
                result.append(event)
            }
        }
        return result
    }

    private static func fold(_ sessionID: MaatID, _ events: [SessionEvent], now: Date) -> SessionFold? {
        guard let startIndex = events.firstIndex(where: { $0.kind == .start }) else { return nil }
        let start = events[startIndex]
        var result = SessionFold(
            sessionID: sessionID,
            startedAt: start.at,
            segments: [],
            isRunning: true,
            isStopped: false,
            activeTask: start.taskItemID
        )
        var segmentStart = start.at

        func close(at end: Date) {
            if end > segmentStart {
                result.segments.append(WorkSegment(
                    sessionID: sessionID,
                    taskItemID: result.activeTask,
                    start: segmentStart,
                    end: end
                ))
            }
        }

        loop: for event in events[(startIndex + 1)...] {
            switch event.kind {
            case .start:
                continue
            case .pause:
                if result.isRunning {
                    close(at: event.at)
                    result.isRunning = false
                }
            case .resume:
                if !result.isRunning {
                    result.isRunning = true
                    segmentStart = event.at
                }
            case .switchTask:
                if result.isRunning {
                    close(at: event.at)
                    segmentStart = event.at
                }
                result.activeTask = event.taskItemID
            case .stop:
                if result.isRunning {
                    close(at: event.at)
                }
                result.isRunning = false
                result.isStopped = true
                break loop
            }
        }
        if result.isRunning {
            close(at: now)
        }
        return result
    }

    private static func rank(_ kind: SessionEventKind) -> Int {
        switch kind {
        case .start: 0
        case .resume: 1
        case .switchTask: 2
        case .pause: 3
        case .stop: 4
        }
    }

    private static func eventPrecedes(_ lhs: SessionEvent, _ rhs: SessionEvent) -> Bool {
        if lhs.at != rhs.at { return lhs.at < rhs.at }
        if lhs.kind != rhs.kind { return rank(lhs.kind) < rank(rhs.kind) }
        let lhsID = lhs.id.description
        let rhsID = rhs.id.description
        if lhsID != rhsID { return lhsID < rhsID }
        // Gleiche ID mit abweichendem Inhalt: feste Ordnung, damit stets dasselbe Ereignis zählt.
        let lhsSession = lhs.sessionID.description
        let rhsSession = rhs.sessionID.description
        if lhsSession != rhsSession { return lhsSession < rhsSession }
        let lhsTask = lhs.taskItemID?.description ?? ""
        let rhsTask = rhs.taskItemID?.description ?? ""
        if lhsTask != rhsTask { return lhsTask < rhsTask }
        return lhs.deviceID < rhs.deviceID
    }

    private static func segmentPrecedes(_ lhs: WorkSegment, _ rhs: WorkSegment) -> Bool {
        if lhs.start != rhs.start { return lhs.start < rhs.start }
        return lhs.sessionID.description < rhs.sessionID.description
    }
}
