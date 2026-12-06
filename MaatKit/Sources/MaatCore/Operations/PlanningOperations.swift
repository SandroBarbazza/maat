import Foundation

/// Fachoperationen der Planung.
/// Stub (WP_0001): jede Methode wirft `MaatError.notImplemented`; Umsetzung WP_0008.
public actor PlanningOperations: PlanningWriting {
    private let apple: any AppleDataPort
    private let store: any MaatStore
    private let registry: ItemRegistry
    private let reading: any PlanningReading
    private let clock: any MaatClock
    private let ids: any IDGenerating

    public init(
        apple: any AppleDataPort,
        store: any MaatStore,
        registry: ItemRegistry,
        reading: any PlanningReading,
        clock: any MaatClock,
        ids: any IDGenerating
    ) {
        self.apple = apple
        self.store = store
        self.registry = registry
        self.reading = reading
        self.clock = clock
        self.ids = ids
    }

    public func createTask(_ draft: TaskDraft) async throws -> PlanItemID {
        throw MaatError.notImplemented("PlanningOperations.createTask")
    }

    public func updateTask(_ id: PlanItemID, _ patch: TaskPatch) async throws {
        throw MaatError.notImplemented("PlanningOperations.updateTask")
    }

    public func setCompleted(_ id: PlanItemID, _ completed: Bool) async throws {
        throw MaatError.notImplemented("PlanningOperations.setCompleted")
    }

    public func createEvent(_ draft: EventPlanDraft) async throws -> PlanItemID {
        throw MaatError.notImplemented("PlanningOperations.createEvent")
    }

    public func updateEvent(_ id: PlanItemID, _ patch: EventPatch, span: SeriesSpan) async throws {
        throw MaatError.notImplemented("PlanningOperations.updateEvent")
    }

    public func delete(_ id: PlanItemID, span: SeriesSpan) async throws {
        throw MaatError.notImplemented("PlanningOperations.delete")
    }

    public func saveArea(_ area: Area) async throws {
        throw MaatError.notImplemented("PlanningOperations.saveArea")
    }

    public func removeArea(_ id: MaatID) async throws {
        throw MaatError.notImplemented("PlanningOperations.removeArea")
    }

    public func setSource(calendarID: String, entity: AppleEntity, areaID: MaatID, linked: Bool) async throws {
        throw MaatError.notImplemented("PlanningOperations.setSource")
    }

    public func setAssignment(_ id: PlanItemID, areaID: MaatID, assigned: Bool) async throws {
        throw MaatError.notImplemented("PlanningOperations.setAssignment")
    }

    public func setParent(_ child: PlanItemID, parent: PlanItemID?) async throws {
        throw MaatError.notImplemented("PlanningOperations.setParent")
    }

    public func setBlockTask(block: PlanItemID, task: PlanItemID, linked: Bool) async throws {
        throw MaatError.notImplemented("PlanningOperations.setBlockTask")
    }

    public func setWorkBlock(_ id: PlanItemID, _ isWorkBlock: Bool) async throws {
        throw MaatError.notImplemented("PlanningOperations.setWorkBlock")
    }

    public func setDeadline(task: PlanItemID, deadline: PlanItemID?) async throws {
        throw MaatError.notImplemented("PlanningOperations.setDeadline")
    }

    public func markDeadline(_ id: PlanItemID, _ isDeadline: Bool) async throws {
        throw MaatError.notImplemented("PlanningOperations.markDeadline")
    }

    public func setDependency(blocked: PlanItemID, prerequisite: PlanItemID, present: Bool) async throws {
        throw MaatError.notImplemented("PlanningOperations.setDependency")
    }

    public func setEarmark(_ id: PlanItemID, day: DayKey, present: Bool) async throws {
        throw MaatError.notImplemented("PlanningOperations.setEarmark")
    }

    public func setEstimate(_ id: PlanItemID, totalMinutes: Int?) async throws {
        throw MaatError.notImplemented("PlanningOperations.setEstimate")
    }

    public func setRemaining(_ id: PlanItemID, minutes: Int) async throws {
        throw MaatError.notImplemented("PlanningOperations.setRemaining")
    }

    public func startManually(_ id: PlanItemID) async throws {
        throw MaatError.notImplemented("PlanningOperations.startManually")
    }

    public func setCalendarFixed(calendarID: String, _ fixed: Bool) async throws {
        throw MaatError.notImplemented("PlanningOperations.setCalendarFixed")
    }
}
