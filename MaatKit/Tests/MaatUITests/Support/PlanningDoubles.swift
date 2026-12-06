import Foundation
import MaatCore
import Synchronization

/// Double für `PlanningReading` (C5).
///
/// - `snapshot()` liefert `snapshotValue`; `refresh()` und `setWindow(_:)` ebenfalls, sofern kein
///   eigener Wert (`refreshValue`, `setWindowValue`) gesetzt ist.
/// - `updates()` liefert je Aufruf einen eigenen Strom aus `snapshots`.
/// - `requestAccess(_:)` liefert `accessAnswers[entity]`, sonst `defaultAccessAnswer`.
/// - Fehler je Methode über `fail(_:with:)`; `snapshot()` und `updates()` werfen nicht.
final class PlanningReadingDouble: PlanningReading, RecordingDouble {
    enum Call: DoubleCall, Equatable {
        case snapshot
        case refresh
        case setWindow(DateInterval)
        case updates
        case requestAccess(AppleEntity)

        enum Method: Hashable, Sendable, CaseIterable {
            case snapshot, refresh, setWindow, updates, requestAccess
        }

        var method: Method {
            switch self {
            case .snapshot: .snapshot
            case .refresh: .refresh
            case .setWindow: .setWindow
            case .updates: .updates
            case .requestAccess: .requestAccess
            }
        }
    }

    private struct Answers {
        var snapshot: PlanningSnapshot
        var refresh: PlanningSnapshot?
        var setWindow: PlanningSnapshot?
        var access: [AppleEntity: AccessState] = [:]
        var defaultAccess: AccessState = .fullAccess
    }

    let core = DoubleCore<Call>()
    /// Quelle der Ströme aus `updates()`.
    let snapshots = ControllableStream<PlanningSnapshot>()
    private let answers: Mutex<Answers>

    init(snapshot: PlanningSnapshot = .empty) {
        answers = Mutex(Answers(snapshot: snapshot))
    }

    var snapshotValue: PlanningSnapshot {
        get { answers.withLock { $0.snapshot } }
        set { answers.withLock { $0.snapshot = newValue } }
    }

    /// `nil`: `refresh()` liefert `snapshotValue`.
    var refreshValue: PlanningSnapshot? {
        get { answers.withLock { $0.refresh } }
        set { answers.withLock { $0.refresh = newValue } }
    }

    /// `nil`: `setWindow(_:)` liefert `snapshotValue`.
    var setWindowValue: PlanningSnapshot? {
        get { answers.withLock { $0.setWindow } }
        set { answers.withLock { $0.setWindow = newValue } }
    }

    /// Antwort von `requestAccess` je Art.
    var accessAnswers: [AppleEntity: AccessState] {
        get { answers.withLock { $0.access } }
        set { answers.withLock { $0.access = newValue } }
    }

    /// Antwort von `requestAccess` für Arten ohne Eintrag in `accessAnswers`.
    var defaultAccessAnswer: AccessState {
        get { answers.withLock { $0.defaultAccess } }
        set { answers.withLock { $0.defaultAccess = newValue } }
    }

    /// Arten, für die `requestAccess` gerufen wurde, in Reihenfolge.
    var requestedAccess: [AppleEntity] {
        calls.compactMap { call in
            if case .requestAccess(let entity) = call { return entity }
            return nil
        }
    }

    func snapshot() async -> PlanningSnapshot {
        await core.pass(.snapshot)
        return snapshotValue
    }

    func refresh() async throws -> PlanningSnapshot {
        try await core.enter(.refresh)
        return answers.withLock { $0.refresh ?? $0.snapshot }
    }

    func setWindow(_ interval: DateInterval) async throws -> PlanningSnapshot {
        try await core.enter(.setWindow(interval))
        return answers.withLock { $0.setWindow ?? $0.snapshot }
    }

    func updates() async -> AsyncStream<PlanningSnapshot> {
        let stream = snapshots.makeStream()
        await core.pass(.updates)
        return stream
    }

    func requestAccess(_ entity: AppleEntity) async throws -> AccessState {
        try await core.enter(.requestAccess(entity))
        return answers.withLock { $0.access[entity] ?? $0.defaultAccess }
    }
}

/// Double für `PlanningWriting` (C6). Jede Methode wird als `Call` aufgezeichnet und wirft auf
/// Wunsch (`fail(_:with:)`). Anlegende Methoden liefern `createTaskAnswer` bzw.
/// `createEventAnswer`, sonst eine neue `PlanItemID.record(MaatID())`. Ohne eigenen Rückruf
/// (`onCall`) ändert das Double nichts an anderen Doubles.
final class PlanningWritingDouble: PlanningWriting, RecordingDouble {
    enum Call: DoubleCall, Equatable {
        case createTask(TaskDraft)
        case updateTask(PlanItemID, TaskPatch)
        case setCompleted(PlanItemID, Bool)
        case createEvent(EventPlanDraft)
        case updateEvent(PlanItemID, EventPatch, span: SeriesSpan)
        case delete(PlanItemID, span: SeriesSpan)
        case saveArea(Area)
        case removeArea(MaatID)
        case setSource(calendarID: String, entity: AppleEntity, areaID: MaatID, linked: Bool)
        case setAssignment(PlanItemID, areaID: MaatID, assigned: Bool)
        case setParent(PlanItemID, parent: PlanItemID?)
        case setBlockTask(block: PlanItemID, task: PlanItemID, linked: Bool)
        case setWorkBlock(PlanItemID, Bool)
        case setDeadline(task: PlanItemID, deadline: PlanItemID?)
        case markDeadline(PlanItemID, Bool)
        case setDependency(blocked: PlanItemID, prerequisite: PlanItemID, present: Bool)
        case setEarmark(PlanItemID, day: DayKey, present: Bool)
        case setEstimate(PlanItemID, totalMinutes: Int?)
        case setRemaining(PlanItemID, minutes: Int)
        case startManually(PlanItemID)
        case setCalendarFixed(calendarID: String, fixed: Bool)

        enum Method: Hashable, Sendable, CaseIterable {
            case createTask, updateTask, setCompleted, createEvent, updateEvent, delete, saveArea, removeArea
            case setSource, setAssignment, setParent, setBlockTask, setWorkBlock, setDeadline, markDeadline
            case setDependency, setEarmark, setEstimate, setRemaining, startManually, setCalendarFixed
        }

        var method: Method {
            switch self {
            case .createTask: .createTask
            case .updateTask: .updateTask
            case .setCompleted: .setCompleted
            case .createEvent: .createEvent
            case .updateEvent: .updateEvent
            case .delete: .delete
            case .saveArea: .saveArea
            case .removeArea: .removeArea
            case .setSource: .setSource
            case .setAssignment: .setAssignment
            case .setParent: .setParent
            case .setBlockTask: .setBlockTask
            case .setWorkBlock: .setWorkBlock
            case .setDeadline: .setDeadline
            case .markDeadline: .markDeadline
            case .setDependency: .setDependency
            case .setEarmark: .setEarmark
            case .setEstimate: .setEstimate
            case .setRemaining: .setRemaining
            case .startManually: .startManually
            case .setCalendarFixed: .setCalendarFixed
            }
        }
    }

    private struct Answers {
        var createTask: PlanItemID?
        var createEvent: PlanItemID?
    }

    let core = DoubleCore<Call>()
    private let answers = Mutex(Answers())

    init() {}

    /// `nil`: `createTask` liefert jedes Mal eine neue `.record(MaatID())`.
    var createTaskAnswer: PlanItemID? {
        get { answers.withLock { $0.createTask } }
        set { answers.withLock { $0.createTask = newValue } }
    }

    /// `nil`: `createEvent` liefert jedes Mal eine neue `.record(MaatID())`.
    var createEventAnswer: PlanItemID? {
        get { answers.withLock { $0.createEvent } }
        set { answers.withLock { $0.createEvent = newValue } }
    }

    /// Alle an `saveArea` übergebenen Bereiche, in Reihenfolge.
    var savedAreas: [Area] {
        calls.compactMap { call in
            if case .saveArea(let area) = call { return area }
            return nil
        }
    }

    func createTask(_ draft: TaskDraft) async throws -> PlanItemID {
        try await core.enter(.createTask(draft))
        return createTaskAnswer ?? .record(MaatID())
    }

    func updateTask(_ id: PlanItemID, _ patch: TaskPatch) async throws {
        try await core.enter(.updateTask(id, patch))
    }

    func setCompleted(_ id: PlanItemID, _ completed: Bool) async throws {
        try await core.enter(.setCompleted(id, completed))
    }

    func createEvent(_ draft: EventPlanDraft) async throws -> PlanItemID {
        try await core.enter(.createEvent(draft))
        return createEventAnswer ?? .record(MaatID())
    }

    func updateEvent(_ id: PlanItemID, _ patch: EventPatch, span: SeriesSpan) async throws {
        try await core.enter(.updateEvent(id, patch, span: span))
    }

    func delete(_ id: PlanItemID, span: SeriesSpan) async throws {
        try await core.enter(.delete(id, span: span))
    }

    func saveArea(_ area: Area) async throws {
        try await core.enter(.saveArea(area))
    }

    func removeArea(_ id: MaatID) async throws {
        try await core.enter(.removeArea(id))
    }

    func setSource(calendarID: String, entity: AppleEntity, areaID: MaatID, linked: Bool) async throws {
        try await core.enter(.setSource(calendarID: calendarID, entity: entity, areaID: areaID, linked: linked))
    }

    func setAssignment(_ id: PlanItemID, areaID: MaatID, assigned: Bool) async throws {
        try await core.enter(.setAssignment(id, areaID: areaID, assigned: assigned))
    }

    func setParent(_ child: PlanItemID, parent: PlanItemID?) async throws {
        try await core.enter(.setParent(child, parent: parent))
    }

    func setBlockTask(block: PlanItemID, task: PlanItemID, linked: Bool) async throws {
        try await core.enter(.setBlockTask(block: block, task: task, linked: linked))
    }

    func setWorkBlock(_ id: PlanItemID, _ isWorkBlock: Bool) async throws {
        try await core.enter(.setWorkBlock(id, isWorkBlock))
    }

    func setDeadline(task: PlanItemID, deadline: PlanItemID?) async throws {
        try await core.enter(.setDeadline(task: task, deadline: deadline))
    }

    func markDeadline(_ id: PlanItemID, _ isDeadline: Bool) async throws {
        try await core.enter(.markDeadline(id, isDeadline))
    }

    func setDependency(blocked: PlanItemID, prerequisite: PlanItemID, present: Bool) async throws {
        try await core.enter(.setDependency(blocked: blocked, prerequisite: prerequisite, present: present))
    }

    func setEarmark(_ id: PlanItemID, day: DayKey, present: Bool) async throws {
        try await core.enter(.setEarmark(id, day: day, present: present))
    }

    func setEstimate(_ id: PlanItemID, totalMinutes: Int?) async throws {
        try await core.enter(.setEstimate(id, totalMinutes: totalMinutes))
    }

    func setRemaining(_ id: PlanItemID, minutes: Int) async throws {
        try await core.enter(.setRemaining(id, minutes: minutes))
    }

    func startManually(_ id: PlanItemID) async throws {
        try await core.enter(.startManually(id))
    }

    func setCalendarFixed(calendarID: String, _ fixed: Bool) async throws {
        try await core.enter(.setCalendarFixed(calendarID: calendarID, fixed: fixed))
    }
}
