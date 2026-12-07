import Foundation

/// Timer und Zeitbuchung (C8, L14, L16).
///
/// - Der Dienst hält keinen fachlichen Zustand: Sitzungen und Ereignisse liegen im Speicher, der
///   Zustand entsteht jedes Mal über `TimeLedger`. Massgebend ist die jüngste Sitzung ohne `stop`.
/// - Verändernde Aufrufe laufen nacheinander. Jedes Ereignis trägt `at = clock.now()`, eine neue ID
///   und die Geräte-ID des Speichers; alle Datensätze eines Aufrufs gehen in ein `apply`.
///   Abgelehnte Aufrufe schreiben nichts.
/// - Start und Aufgabenwechsel setzen `startedAt` der Aufgabe, falls leer (L14). Nichts wird erledigt.
/// - `updates()` meldet beim Abonnieren den aktuellen Stand und danach jeden Wechsel von Phase,
///   Sitzung, Block, aktiver Aufgabe, Beginn oder geplanter Dauer genau einmal, auch bei Änderungen
///   von Sitzungsdaten im Speicher durch andere Geräte.
public actor TimerService: TimerControlling, TimeReporting {
    private let store: any MaatStore
    private let registry: ItemRegistry
    private let reading: any PlanningReading
    private let rescheduling: any Rescheduling
    private let clock: any MaatClock
    private let ids: any IDGenerating

    private let operationGate = AsyncSerialGate()
    private let publishGate = AsyncSerialGate()
    private var subscribers: [Int: AsyncStream<TimerState>.Continuation] = [:]
    private var subscriberCounter = 0
    private var lastPublished: StateKey?
    private var isListening = false
    private var storeListener: Task<Void, Never>?

    public init(
        store: any MaatStore,
        registry: ItemRegistry,
        reading: any PlanningReading,
        rescheduling: any Rescheduling,
        clock: any MaatClock,
        ids: any IDGenerating
    ) {
        self.store = store
        self.registry = registry
        self.reading = reading
        self.rescheduling = rescheduling
        self.clock = clock
        self.ids = ids
    }

    deinit {
        storeListener?.cancel()
    }

    // MARK: Zustand

    /// Bei einem Lesefehler des Speichers `idle`.
    public func state() async -> TimerState {
        let now = clock.now()
        do {
            let ledger = try await loadLedger()
            return await state(of: ledger, now: now)
        } catch {
            return .idle(asOf: now)
        }
    }

    public func updates() async -> AsyncStream<TimerState> {
        let (stream, continuation) = AsyncStream<TimerState>.makeStream(bufferingPolicy: .unbounded)
        _ = try? await publishGate.run {
            await self.subscribe(continuation)
        }
        await startListeningIfNeeded()
        return stream
    }

    // MARK: Steuerung

    public func start(_ target: TimerTarget, plannedMinutes: Int?) async throws {
        try await operationGate.run {
            try await self.performStart(target, plannedMinutes: plannedMinutes)
            await self.publish()
        }
    }

    public func pause() async throws {
        try await operationGate.run {
            let (ledger, now) = try await self.loadCurrent()
            guard let open = TimeLedger.openSessions(ledger.events, now: now).last else {
                throw MaatError.invalidInput("Kein laufender Timer")
            }
            guard open.isRunning else {
                throw MaatError.invalidInput("Der Timer ist bereits pausiert")
            }
            try await self.write([.upsert(await self.event(.pause, session: open.sessionID, task: open.activeTask, at: now))])
            await self.publish()
        }
    }

    public func resume() async throws {
        try await operationGate.run {
            let (ledger, now) = try await self.loadCurrent()
            guard let open = TimeLedger.openSessions(ledger.events, now: now).last else {
                throw MaatError.invalidInput("Kein pausierter Timer")
            }
            guard !open.isRunning else {
                throw MaatError.invalidInput("Der Timer läuft bereits")
            }
            try await self.write([.upsert(await self.event(.resume, session: open.sessionID, task: open.activeTask, at: now))])
            await self.publish()
        }
    }

    /// Stoppt jede Sitzung ohne `stop`; im Leerlauf ohne Wirkung.
    public func stop() async throws {
        try await operationGate.run {
            let (ledger, now) = try await self.loadCurrent()
            let open = TimeLedger.openSessions(ledger.events, now: now)
            guard !open.isEmpty else { return }
            var changes: [RecordChange] = []
            for session in open {
                changes.append(.upsert(await self.event(.stop, session: session.sessionID, task: session.activeTask, at: now)))
            }
            try await self.write(changes)
            await self.publish()
        }
    }

    /// Nur in einer Blocksitzung, laufend oder pausiert. Wechsel auf die schon aktive Aufgabe ist ohne Wirkung.
    public func switchTask(_ task: PlanItemID?) async throws {
        try await operationGate.run {
            let (ledger, now) = try await self.loadCurrent()
            guard let open = TimeLedger.openSessions(ledger.events, now: now).last else {
                throw MaatError.invalidInput("Kein laufender Timer")
            }
            guard ledger.session(for: open).blockItemID != nil else {
                throw MaatError.invalidInput("Aufgabenwechsel nur in einem Arbeitsblock")
            }
            var taskRecord: ItemRecord?
            if let task {
                taskRecord = try await self.registry.ensureRecord(for: task)
            }
            let taskID = taskRecord?.id
            guard taskID != open.activeTask else { return }

            var changes: [RecordChange] = [
                .upsert(await self.event(.switchTask, session: open.sessionID, task: taskID, at: now)),
            ]
            if let taskID, let marked = try await self.markedStarted(taskID, at: now) {
                changes.append(.upsert(marked))
            }
            try await self.write(changes)
            await self.publish()
        }
    }

    /// Verlängert den Termin des Blocks der aktuellen Sitzung nur, wenn die Umplanung genau diese
    /// eine Änderung ohne Konflikt ergibt; sonst ändert sich nichts.
    public func extendBlock(until end: Date) async throws -> ExtensionOutcome {
        try await operationGate.run {
            try await self.performExtend(until: end)
        }
    }

    // MARK: Auswertung

    public func report(_ query: TimeQuery) async throws -> TimeReport {
        let now = clock.now()
        let ledger = try await loadLedger()
        let snapshot = await reading.snapshot()
        let segments = TimeLedger.segments(ledger.events, now: now)
        let blockBySession = ledger.sessions.compactMapValues(\.blockItemID)

        var areas = TimeReportBuilder.areaMembership(snapshot)
        let missing = TimeReportBuilder.identities(of: segments, blockBySession: blockBySession)
            .filter { areas[$0] == nil }
        if !missing.isEmpty {
            for (id, areaIDs) in try await storedAreas(for: missing) {
                areas[id] = areaIDs
            }
        }
        return TimeReportBuilder.build(
            segments: segments,
            blockBySession: blockBySession,
            areasByItem: areas,
            query: query
        )
    }

    // MARK: Abläufe

    private func performStart(_ target: TimerTarget, plannedMinutes: Int?) async throws {
        if let plannedMinutes, plannedMinutes <= 0 {
            throw MaatError.invalidInput("Die geplante Dauer muss positiv sein")
        }
        let blockRecord: ItemRecord?
        var taskRecord: ItemRecord?
        switch target {
        case .task(let task):
            blockRecord = nil
            taskRecord = try await registry.ensureRecord(for: task)
        case .block(let block, let activeTask):
            blockRecord = try await registry.ensureRecord(for: block)
            if let activeTask {
                taskRecord = try await registry.ensureRecord(for: activeTask)
            }
        }

        let (ledger, now) = try await loadCurrent()
        var changes: [RecordChange] = []
        for open in TimeLedger.openSessions(ledger.events, now: now) {
            changes.append(.upsert(await event(.stop, session: open.sessionID, task: open.activeTask, at: now)))
        }
        let session = WorkSession(
            id: ids.next(),
            blockItemID: blockRecord?.id,
            plannedMinutes: plannedMinutes,
            createdAt: now
        )
        changes.append(.upsert(session))
        changes.append(.upsert(await event(.start, session: session.id, task: taskRecord?.id, at: now)))
        if let taskID = taskRecord?.id, let marked = try await markedStarted(taskID, at: now) {
            changes.append(.upsert(marked))
        }
        try await write(changes)
    }

    private func performExtend(until end: Date) async throws -> ExtensionOutcome {
        let (ledger, now) = try await loadCurrent()
        guard let open = TimeLedger.openSessions(ledger.events, now: now).last,
              let blockID = ledger.session(for: open).blockItemID else {
            throw MaatError.invalidInput("Kein laufender Arbeitsblock")
        }
        let snapshot = await reading.snapshot()
        guard let blockItem = Self.blockItem(blockID, in: snapshot), let event = blockItem.event else {
            throw MaatError.notFound("Termin des Arbeitsblocks")
        }
        guard end > event.end else {
            throw MaatError.invalidInput("Das neue Ende muss nach dem bisherigen liegen")
        }

        let request = MoveRequest(moves: [BlockMove(item: .record(blockID), newStart: event.start, newEnd: end)])
        let plan = try await rescheduling.plan(request)
        guard plan.conflicts.isEmpty,
              plan.changes.count == 1,
              let change = plan.changes.first,
              change.item == .record(blockID) || change.item == blockItem.id,
              Self.sameTime(change.new.start, event.start),
              Self.sameTime(change.new.end, end) else {
            return .needsReschedule(plan)
        }
        let result = try await rescheduling.apply(plan, selected: [change.id])
        guard result.applied.contains(change.id) else {
            throw result.failed[change.id] ?? MaatError.saveFailed("Der Arbeitsblock konnte nicht verlängert werden")
        }
        return .extended(until: end)
    }

    // MARK: Speicher

    private struct Ledger: Sendable {
        var sessions: [MaatID: WorkSession]
        var events: [SessionEvent]

        /// Sitzungsdatensatz; fehlt er (noch), eine Sitzung ohne Block ab ihrem Start.
        func session(for fold: TimeLedger.SessionFold) -> WorkSession {
            sessions[fold.sessionID] ?? WorkSession(id: fold.sessionID, createdAt: fold.startedAt)
        }
    }

    private func loadLedger() async throws -> Ledger {
        do {
            let sessions = try await store.all(WorkSession.self)
            let events = try await store.all(SessionEvent.self)
            var byID: [MaatID: WorkSession] = [:]
            for session in sessions where byID[session.id] == nil {
                byID[session.id] = session
            }
            return Ledger(sessions: byID, events: events)
        } catch {
            throw Self.storeError(error)
        }
    }

    private func loadCurrent() async throws -> (Ledger, Date) {
        let ledger = try await loadLedger()
        return (ledger, clock.now())
    }

    private func write(_ changes: [RecordChange]) async throws {
        do {
            try await store.apply(changes)
        } catch {
            throw Self.storeError(error)
        }
    }

    private func event(_ kind: SessionEventKind, session: MaatID, task: MaatID?, at now: Date) async -> SessionEvent {
        SessionEvent(
            id: ids.next(),
            sessionID: session,
            kind: kind,
            taskItemID: task,
            at: now,
            deviceID: await store.deviceID()
        )
    }

    /// Der Datensatz mit gesetztem `startedAt`, falls es noch leer ist; sonst `nil`.
    private func markedStarted(_ id: MaatID, at now: Date) async throws -> ItemRecord? {
        let record: ItemRecord?
        do {
            record = try await store.get(ItemRecord.self, id: id)
        } catch {
            throw Self.storeError(error)
        }
        guard var record, record.startedAt == nil else { return nil }
        record.startedAt = now
        return record
    }

    /// Bereiche von Datensätzen ausserhalb des Planungsstands: Quelle (zuletzt bekannter Kalender)
    /// vereinigt mit Einzelzuordnungen.
    private func storedAreas(for ids: Set<MaatID>) async throws -> [MaatID: Set<MaatID>] {
        do {
            let sources = try await store.all(AreaSource.self)
            let assignments = try await store.all(AreaAssignment.self)
            var result: [MaatID: Set<MaatID>] = [:]
            for id in ids {
                var areas = Set<MaatID>()
                if let record = try await store.get(ItemRecord.self, id: id) {
                    for source in sources
                    where source.entity == record.ref.entity && source.calendarID == record.lastKnown.calendarID {
                        areas.insert(source.areaID)
                    }
                }
                for assignment in assignments where assignment.itemID == id {
                    areas.insert(assignment.areaID)
                }
                result[id] = areas
            }
            return result
        } catch {
            throw Self.storeError(error)
        }
    }

    private func state(of ledger: Ledger, now: Date) async -> TimerState {
        guard let open = TimeLedger.openSessions(ledger.events, now: now).last else {
            return .idle(asOf: now)
        }
        let session = ledger.session(for: open)
        var blockEnd: Date?
        if let blockID = session.blockItemID {
            blockEnd = Self.blockItem(blockID, in: await reading.snapshot())?.event?.end
        }
        return TimeLedger.state(session: session, events: ledger.events, blockEnd: blockEnd, now: now)
    }

    // MARK: Meldungen

    /// Was einen gemeldeten Zustandswechsel ausmacht; gearbeitete Zeit und `asOf` laufen lokal weiter.
    private struct StateKey: Equatable {
        var phase: TimerState.Phase
        var sessionID: MaatID?
        var block: PlanItemID?
        var activeTask: PlanItemID?
        var startedAt: Date?
        var plannedMinutes: Int?

        init(_ state: TimerState) {
            phase = state.phase
            sessionID = state.sessionID
            block = state.block
            activeTask = state.activeTask
            startedAt = state.startedAt
            plannedMinutes = state.plannedMinutes
        }
    }

    private func subscribe(_ continuation: AsyncStream<TimerState>.Continuation) async {
        let current = await state()
        subscriberCounter += 1
        let id = subscriberCounter
        subscribers[id] = continuation
        continuation.onTermination = { [weak self] _ in
            Task { await self?.removeSubscriber(id) }
        }
        if lastPublished == nil {
            lastPublished = StateKey(current)
        }
        continuation.yield(current)
    }

    private func removeSubscriber(_ id: Int) {
        subscribers[id] = nil
    }

    /// Meldet den aktuellen Stand, wenn er sich seit der letzten Meldung geändert hat. Läuft nacheinander,
    /// damit keine ältere Meldung eine neuere überholt.
    private func publish() async {
        _ = try? await publishGate.run {
            await self.publishNow()
        }
    }

    private func publishNow() async {
        guard !subscribers.isEmpty else {
            lastPublished = nil
            return
        }
        let current = await state()
        let key = StateKey(current)
        guard key != lastPublished else { return }
        lastPublished = key
        for continuation in subscribers.values {
            continuation.yield(current)
        }
    }

    /// Änderungen an Sitzungsdaten durch andere Geräte oder Abgleich melden.
    private func startListeningIfNeeded() async {
        guard !isListening else { return }
        isListening = true
        let changes = await store.changes()
        storeListener = Task { [weak self] in
            for await kinds in changes {
                guard kinds.contains(.sessionEvent) || kinds.contains(.workSession) else { continue }
                guard let self else { return }
                await self.publish()
            }
        }
    }

    // MARK: Hilfen

    private static func blockItem(_ blockID: MaatID, in snapshot: PlanningSnapshot) -> PlanItem? {
        snapshot.items.first { $0.id == .record(blockID) }
            ?? snapshot.items.first { $0.record?.id == blockID }
    }

    private static func sameTime(_ lhs: Date, _ rhs: Date) -> Bool {
        abs(lhs.timeIntervalSince(rhs)) < 0.001
    }

    private static func storeError(_ error: any Error) -> MaatError {
        (error as? MaatError) ?? .persistence("Der Speicher ist nicht verfügbar")
    }
}
