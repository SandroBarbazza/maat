@_spi(UserInterface) import MaatCore
import Foundation
import Testing
import MaatFakes

/// Punkt 13 «Kein Abbruch» für die Stub-Dienste in MaatCore.
/// Jeder öffentliche Aufruf muss zurückkehren: mit einem Wert oder einem Fehler vom Typ
/// `MaatError` bzw. `ModelProviderError`. Platzhalterwerte werden bewusst nicht geprüft.
@Suite("WP_0001 Kein Abbruch: Stub-Dienste in MaatCore", .timeLimit(.minutes(1)))
struct WP0001CoreStubsNoTrapTests {
    private static let base = WP0001Fixture.base

    private static func sampleSnapshot() -> PlanningSnapshot {
        let eventKey = WP0001Fixture.eventKey()
        let reminderKey = WP0001Fixture.reminderKey()
        let event = AppleEvent(
            key: eventKey, title: "WP0001 Block", start: base, end: base.addingTimeInterval(3_600), isAllDay: false,
            location: nil, notes: nil, recurrence: nil, isDetached: false, hasAlarms: false, lastModified: nil
        )
        let reminder = AppleReminder(
            key: reminderKey, title: "WP0001 Aufgabe", due: DueDate(date: base.addingTimeInterval(7_200), hasTime: true),
            priority: 0, isCompleted: false, completionDate: nil, notes: nil, recurrence: nil, hasAlarms: false,
            creationDate: base, lastModified: nil
        )
        let eventItem = PlanItem(
            id: .apple(eventKey), entity: .event, title: event.title, event: event, reminder: nil, record: nil,
            linkState: .linked, calendarID: eventKey.calendarID, isReadOnly: false, areaIDs: [], isWorkBlock: true,
            isDeadline: false, parent: nil, children: [], checklist: [.apple(reminderKey)], blocks: [], deadline: nil,
            deadlineMembers: [], blockers: [], kanban: nil, earmarks: [], progress: nil, estimateMinutes: nil,
            bookedSeconds: 0, series: nil
        )
        let reminderItem = PlanItem(
            id: .apple(reminderKey), entity: .reminder, title: reminder.title, event: nil, reminder: reminder,
            record: nil, linkState: .linked, calendarID: reminderKey.calendarID, isReadOnly: false, areaIDs: [],
            isWorkBlock: false, isDeadline: false, parent: nil, children: [], checklist: [], blocks: [.apple(eventKey)],
            deadline: nil, deadlineMembers: [], blockers: [], kanban: .open,
            earmarks: [DayKey(year: 2026, month: 12, day: 7)], progress: ItemProgress(done: 0, total: 0),
            estimateMinutes: 30, bookedSeconds: 0, series: nil
        )
        var snapshot = PlanningSnapshot.empty
        snapshot.generatedAt = base
        snapshot.window = DateInterval(start: base.addingTimeInterval(-14 * 86_400), end: base.addingTimeInterval(42 * 86_400))
        snapshot.access = [.event: .fullAccess, .reminder: .fullAccess]
        snapshot.calendars = [
            AppleCalendar(id: "wp0001-calendar", sourceID: "wp0001-source", sourceTitle: "WP0001 Quelle", entity: .event,
                          title: "WP0001 Kalender", colorHex: nil, allowsModifications: true),
            AppleCalendar(id: "wp0001-list", sourceID: "wp0001-source", sourceTitle: "WP0001 Quelle", entity: .reminder,
                          title: "WP0001 Liste", colorHex: "#336699", allowsModifications: true),
        ]
        snapshot.items = [eventItem, reminderItem]
        return snapshot
    }

    private static func sampleRequest() -> MoveRequest {
        MoveRequest(moves: [
            BlockMove(item: .apple(WP0001Fixture.eventKey()), newStart: base.addingTimeInterval(7_200), newEnd: nil),
            BlockMove(item: .record(MaatID()), newStart: base.addingTimeInterval(10_800),
                      newEnd: base.addingTimeInterval(14_400)),
        ])
    }

    private static func sampleTaskDraft() -> TaskDraft {
        TaskDraft(title: "WP0001 Aufgabe", listID: nil, due: DueDate(date: base, hasTime: false), priority: 0,
                  notes: nil, recurrence: nil, areaID: nil, parent: nil, deadline: nil, earmark: nil,
                  estimateMinutes: nil, isDeadline: false)
    }

    private static func sampleEventDraft() -> EventPlanDraft {
        EventPlanDraft(title: "WP0001 Termin", calendarID: nil, start: base, end: base.addingTimeInterval(1_800),
                       isAllDay: false, location: nil, notes: nil, recurrence: nil, areaID: nil, isWorkBlock: true,
                       tasks: [])
    }

    // MARK: C5

    @Test("PlanningEngine: alle öffentlichen Aufrufe kehren zurück")
    func planningEngine() async throws {
        let world = try WP0001World()
        let withoutSeries = PlanningEngine(apple: world.apple, store: world.store, clock: world.clock,
                                           ids: world.ids, series: nil)
        let window = DateInterval(start: Self.base, duration: 7 * 86_400)
        for engine in [world.engine, withoutSeries] {
            await engine.start()
            _ = await engine.snapshot()
            await WP0001Probe.returns("PlanningEngine.refresh") { try await engine.refresh() }
            await WP0001Probe.returns("PlanningEngine.setWindow") { try await engine.setWindow(window) }
            _ = await engine.updates()
            for entity in AppleEntity.allCases {
                await WP0001Probe.returns("PlanningEngine.requestAccess") { try await engine.requestAccess(entity) }
            }
        }
    }

    @Test("Projections, KanbanRules und EstimateMath kehren zurück")
    func pureFunctions() throws {
        let calendar = try WP0001Fixture.zurichCalendar()
        let day = DayKey(year: 2026, month: 12, day: 7)
        for snapshot in [PlanningSnapshot.empty, Self.sampleSnapshot()] {
            _ = Projections.day(day, in: snapshot, calendar: calendar)
            _ = Projections.week(containing: day, in: snapshot, calendar: calendar)
            _ = Projections.kanban(areaIDs: nil, in: snapshot)
            _ = Projections.kanban(areaIDs: [MaatID()], in: snapshot)
            _ = Projections.overview(areaIDs: [], in: snapshot)
            _ = Projections.overview(areaIDs: [MaatID(), MaatID()], in: snapshot)
        }
        for isCompleted in [false, true] {
            for hasOpenPrerequisite in [false, true] {
                for startedAt in [nil, Self.base] as [Date?] {
                    _ = KanbanRules.column(isCompleted: isCompleted, hasOpenPrerequisite: hasOpenPrerequisite,
                                           startedAt: startedAt)
                }
            }
        }
        _ = EstimateMath.total(bookedSeconds: 0, remainingMinutes: 0)
        _ = EstimateMath.total(bookedSeconds: 5_430, remainingMinutes: 30)
        _ = EstimateMath.remaining(totalMinutes: 60, bookedSeconds: 7_200)
        _ = EstimateMath.remaining(totalMinutes: 0, bookedSeconds: 0)
    }

    @Test("ItemRegistry: alle öffentlichen Aufrufe kehren zurück")
    func itemRegistry() async throws {
        let world = try WP0001World()
        let registry = world.registry
        let ids: [PlanItemID] = [.record(MaatID()), .apple(WP0001Fixture.eventKey()), .apple(WP0001Fixture.reminderKey())]
        for id in ids {
            await WP0001Probe.returns("ItemRegistry.ensureRecord") { try await registry.ensureRecord(for: id) }
            await WP0001Probe.returns("ItemRegistry.key") { try await registry.key(for: id) }
        }
        await WP0001Probe.returns("ItemRegistry.record") { try await registry.record(for: WP0001Fixture.eventKey()) }
        await WP0001Probe.returns("ItemRegistry.record") { try await registry.record(for: WP0001Fixture.reminderKey()) }
    }

    // MARK: C6

    @Test("PlanningOperations: jede Methode von PlanningWriting kehrt zurück")
    func planningOperations() async throws {
        let world = try WP0001World()
        let ops = world.operations
        let task = PlanItemID.apple(WP0001Fixture.reminderKey())
        let other = PlanItemID.record(MaatID())
        let block = PlanItemID.apple(WP0001Fixture.eventKey())
        let areaID = MaatID()
        let area = Area(id: areaID, name: "WP0001 Bereich", colorName: nil, targetListID: nil, targetCalendarID: nil,
                        sortIndex: 0, archivedAt: nil)
        var taskPatch = TaskPatch()
        taskPatch.title = .set("WP0001 neu")
        var eventPatch = EventPatch()
        eventPatch.start = .set(Self.base.addingTimeInterval(600))

        await WP0001Probe.returns("createTask") { try await ops.createTask(Self.sampleTaskDraft()) }
        await WP0001Probe.returns("updateTask") { try await ops.updateTask(task, taskPatch) }
        await WP0001Probe.returns("setCompleted") { try await ops.setCompleted(task, true) }
        await WP0001Probe.returns("createEvent") { try await ops.createEvent(Self.sampleEventDraft()) }
        await WP0001Probe.returns("updateEvent") { try await ops.updateEvent(block, eventPatch, span: .thisOccurrence) }
        await WP0001Probe.returns("saveArea") { try await ops.saveArea(area) }
        await WP0001Probe.returns("setSource") {
            try await ops.setSource(calendarID: "wp0001-list", entity: .reminder, areaID: areaID, linked: true)
        }
        await WP0001Probe.returns("setAssignment") { try await ops.setAssignment(task, areaID: areaID, assigned: true) }
        await WP0001Probe.returns("setParent") { try await ops.setParent(task, parent: other) }
        await WP0001Probe.returns("setParent nil") { try await ops.setParent(task, parent: nil) }
        await WP0001Probe.returns("setBlockTask") { try await ops.setBlockTask(block: block, task: task, linked: true) }
        await WP0001Probe.returns("setWorkBlock") { try await ops.setWorkBlock(block, true) }
        await WP0001Probe.returns("setDeadline") { try await ops.setDeadline(task: task, deadline: block) }
        await WP0001Probe.returns("setDeadline nil") { try await ops.setDeadline(task: task, deadline: nil) }
        await WP0001Probe.returns("markDeadline") { try await ops.markDeadline(block, true) }
        await WP0001Probe.returns("setDependency") {
            try await ops.setDependency(blocked: task, prerequisite: other, present: true)
        }
        await WP0001Probe.returns("setEarmark") {
            try await ops.setEarmark(task, day: DayKey(year: 2026, month: 12, day: 8), present: true)
        }
        await WP0001Probe.returns("setEstimate") { try await ops.setEstimate(task, totalMinutes: 45) }
        await WP0001Probe.returns("setEstimate nil") { try await ops.setEstimate(task, totalMinutes: nil) }
        await WP0001Probe.returns("setRemaining") { try await ops.setRemaining(task, minutes: 20) }
        await WP0001Probe.returns("startManually") { try await ops.startManually(task) }
        await WP0001Probe.returns("setCalendarFixed") { try await ops.setCalendarFixed(calendarID: "wp0001-calendar", true) }
        await WP0001Probe.returns("removeArea") { try await ops.removeArea(areaID) }
        await WP0001Probe.returns("delete") { try await ops.delete(other, span: .thisAndFuture) }
    }

    // MARK: C7

    @Test("SeriesService und RecurrenceMath kehren zurück")
    func recurrence() async throws {
        let world = try WP0001World()
        let series = world.series
        await WP0001Probe.returns("SeriesService.maintain") { try await series.maintain() }
        let calendar = try WP0001Fixture.zurichCalendar()
        for unit in RecurrenceRule.Frequency.allCases {
            for hasTime in [false, true] {
                _ = RecurrenceMath.nextDue(
                    afterCompletion: Self.base,
                    previous: DueDate(date: Self.base.addingTimeInterval(-86_400), hasTime: hasTime),
                    interval: RecurrenceInterval(value: 2, unit: unit),
                    calendar: calendar
                )
            }
        }
    }

    // MARK: C8

    @Test("TimeLedger kehrt zurück")
    func timeLedger() {
        let session = WorkSession(id: MaatID(), blockItemID: MaatID(), plannedMinutes: 50, createdAt: Self.base)
        let task = MaatID()
        let kinds: [SessionEventKind] = [.start, .pause, .resume, .switchTask, .stop]
        let events = kinds.enumerated().map { index, kind in
            SessionEvent(id: MaatID(), sessionID: session.id, kind: kind, taskItemID: task,
                         at: Self.base.addingTimeInterval(Double(index) * 600), deviceID: "wp0001-device")
        }
        let now = Self.base.addingTimeInterval(4_000)
        for list in [[], events, Array(events.prefix(2))] {
            _ = TimeLedger.segments(list, now: now)
            _ = TimeLedger.bookedSeconds(byTask: list, now: now)
            _ = TimeLedger.state(session: session, events: list, blockEnd: now.addingTimeInterval(600), now: now)
            _ = TimeLedger.state(session: nil, events: list, blockEnd: nil, now: now)
        }
    }

    @Test("TimerService: alle öffentlichen Aufrufe kehren zurück")
    func timerService() async throws {
        let world = try WP0001World()
        let timer = world.timer
        let task = PlanItemID.apple(WP0001Fixture.reminderKey())
        let block = PlanItemID.apple(WP0001Fixture.eventKey())
        _ = await timer.state()
        _ = await timer.updates()
        await WP0001Probe.returns("start task") { try await timer.start(.task(task), plannedMinutes: 25) }
        await WP0001Probe.returns("pause") { try await timer.pause() }
        await WP0001Probe.returns("resume") { try await timer.resume() }
        await WP0001Probe.returns("switchTask") { try await timer.switchTask(.record(MaatID())) }
        await WP0001Probe.returns("switchTask nil") { try await timer.switchTask(nil) }
        await WP0001Probe.returns("stop") { try await timer.stop() }
        await WP0001Probe.returns("start block") {
            try await timer.start(.block(block, activeTask: task), plannedMinutes: nil)
        }
        await WP0001Probe.returns("extendBlock") { try await timer.extendBlock(until: Self.base.addingTimeInterval(7_200)) }
        await WP0001Probe.returns("stop") { try await timer.stop() }
        await WP0001Probe.returns("report leer") { try await timer.report(TimeQuery(interval: nil, areaIDs: nil)) }
        await WP0001Probe.returns("report") {
            try await timer.report(TimeQuery(interval: DateInterval(start: Self.base, duration: 86_400), areaIDs: [MaatID()]))
        }
        _ = await timer.state()
    }

    // MARK: C9

    @Test("SlotFinder und RescheduleEngine kehren zurück")
    func reschedulePure() throws {
        let calendar = try WP0001Fixture.zurichCalendar()
        let busy = [
            BusyInterval(interval: DateInterval(start: Self.base, duration: 3_600), title: "WP0001 fest", isFixed: true),
            BusyInterval(interval: DateInterval(start: Self.base.addingTimeInterval(5_400), duration: 1_800),
                         title: "WP0001 beweglich", isFixed: false),
        ]
        _ = SlotFinder.slots(duration: 1_800, near: Self.base, earliest: Self.base, busy: [], settings: .standard,
                             calendar: calendar, limit: 3)
        _ = SlotFinder.slots(duration: 3_600, near: Self.base.addingTimeInterval(1_800), earliest: Self.base, busy: busy,
                             settings: .standard, calendar: calendar, limit: 5)
        for snapshot in [PlanningSnapshot.empty, Self.sampleSnapshot()] {
            _ = RescheduleEngine.plan(Self.sampleRequest(), in: snapshot, settings: .standard, calendar: calendar,
                                      ids: SequentialIDGenerator())
            _ = RescheduleEngine.plan(MoveRequest(moves: []), in: snapshot, settings: .standard, calendar: calendar,
                                      ids: SequentialIDGenerator())
        }
    }

    @Test("RescheduleService: plan und apply kehren zurück")
    func rescheduleService() async throws {
        let world = try WP0001World()
        let service = world.reschedule
        await WP0001Probe.returns("plan") { try await service.plan(Self.sampleRequest()) }
        await WP0001Probe.returns("plan leer") { try await service.plan(MoveRequest(moves: [])) }
        let move = ProposedMove(
            id: MaatID(), item: .apple(WP0001Fixture.eventKey()), title: "WP0001 Block",
            old: DateInterval(start: Self.base, duration: 3_600),
            new: DateInterval(start: Self.base.addingTimeInterval(7_200), duration: 3_600),
            cause: .requested, warnings: []
        )
        let plan = ReschedulePlan(request: Self.sampleRequest(), changes: [move], conflicts: [.noSlot(title: "WP0001")])
        await WP0001Probe.returns("apply leer") { try await service.apply(plan, selected: []) }
        await WP0001Probe.returns("apply") { try await service.apply(plan, selected: [move.id]) }
    }

    // MARK: C10

    @Test("ReadScope.answer kehrt für jeden Zweck zurück")
    func readScope() async throws {
        let calendar = try WP0001Fixture.zurichCalendar()
        let interval = DateInterval(start: Self.base, duration: 86_400)
        let day = DayKey(year: 2026, month: 12, day: 7)
        let purposes: [ReadPurpose] = [
            .deadlines(day: day),
            .freeSlots(interval: interval, minMinutes: 30),
            .agenda(from: day, to: DayKey(year: 2026, month: 12, day: 9)),
            .tasks(areaID: nil, column: nil, dueBefore: nil),
            .tasks(areaID: MaatID(), column: .open, dueBefore: day),
            .areas,
            .timeReport(interval: interval, areaID: nil),
        ]
        let policies = [
            ModelAccessPolicy(id: ModelAccessPolicy.singletonID, allowedCalendarIDs: [], allowedActions: [],
                              updatedAt: Self.base),
            ModelAccessPolicy(id: ModelAccessPolicy.singletonID, allowedCalendarIDs: ["wp0001-calendar", "wp0001-list"],
                              allowedActions: Set(ModelAction.allCases), updatedAt: Self.base),
        ]
        let report = TimeReport(perTask: [:], perBlock: [:], perArea: [:], combinedSeconds: 0)
        for snapshot in [PlanningSnapshot.empty, Self.sampleSnapshot()] {
            for policy in policies {
                for purpose in purposes {
                    for time in [nil, report] as [TimeReport?] {
                        await WP0001Probe.returns("ReadScope.answer") {
                            try ReadScope.answer(purpose, snapshot: snapshot, policy: policy, time: time,
                                                 handle: { _ in "h-wp0001" }, calendar: calendar)
                        }
                    }
                }
            }
        }
    }

    @Test("ModelGateway: tools und call kehren zurück")
    func modelGateway() async throws {
        let world = try WP0001World()
        let gateway = world.gateway
        _ = await gateway.tools()
        let calls = [
            ToolCall(id: "c1", name: "maat_get_context", arguments: .object([:])),
            ToolCall(id: "c2", name: "maat_list_agenda", arguments: .object(["from": .string("2026-12-07"),
                                                                             "to": .string("2026-12-08")])),
            ToolCall(id: "c3", name: "maat_propose_create_task", arguments: .object(["title": .string("WP0001")])),
            ToolCall(id: "c4", name: "wp0001_unbekannt", arguments: .null),
        ]
        let origins: [ToolOrigin] = [
            .chat(ModelSelection(providerID: MaatID(), modelID: "wp0001-model")),
            .mcp(clientName: "WP0001 Client"),
        ]
        for call in calls {
            for origin in origins {
                _ = await gateway.call(call, origin: origin)
            }
        }
    }

    @Test("ProposalService: alle öffentlichen Aufrufe kehren zurück")
    func proposalService() async throws {
        let world = try WP0001World()
        let service = world.proposals
        let unknown = MaatID()
        await WP0001Probe.returns("policy") { try await service.policy() }
        await WP0001Probe.returns("setPolicy") {
            try await service.setPolicy(ModelAccessPolicy(id: ModelAccessPolicy.singletonID,
                                                          allowedCalendarIDs: ["wp0001-list"],
                                                          allowedActions: [.proposeCreate],
                                                          updatedAt: Self.base))
        }
        let action = ProposedAction(id: MaatID(), target: nil, original: nil, payload: .createTask(Self.sampleTaskDraft()),
                                    span: nil, outcome: nil, executedAt: nil)
        await WP0001Probe.returns("create") {
            try await service.create([action], origin: .mcp(clientName: "WP0001 Client"), conversationID: nil)
        }
        await WP0001Probe.returns("pending") { try await service.pending() }
        _ = await service.updates()
        await WP0001Probe.returns("review") { try await service.review(unknown) }
        await WP0001Probe.returns("confirm") {
            try await service.confirm(unknown, selected: [action.id], replacing: [:], reviewToken: "wp0001-token",
                                      by: UserConfirmation())
        }
        await WP0001Probe.returns("cancel") { try await service.cancel(unknown, by: UserConfirmation()) }
    }

    // MARK: C11

    @Test("ChatService: alle öffentlichen Aufrufe kehren zurück")
    func chatService() async throws {
        let world = try WP0001World()
        let chat = world.chat
        let unknown = MaatID()
        _ = await chat.availability()
        await WP0001Probe.returns("conversations") { try await chat.conversations() }
        await WP0001Probe.returns("messages") { try await chat.messages(in: unknown) }
        // send ist nonisolated und synchron (C11); der Aufruf steht deshalb ausserhalb von await.
        let withoutConversation = chat.send("WP0001 Hallo", in: nil)
        await WP0001Probe.drain("send ohne Gespräch", withoutConversation)
        let withConversation = chat.send("WP0001 Hallo", in: unknown)
        await WP0001Probe.drain("send mit Gespräch", withConversation)
        for carry in [true, false] {
            await WP0001Probe.returns("switchModel") {
                try await chat.switchModel(in: unknown, to: ModelSelection(providerID: MaatID(), modelID: "wp0001-model"),
                                           carryContext: carry)
            }
        }
    }

    @Test("ProviderSettingsService: alle öffentlichen Aufrufe kehren zurück")
    func providerSettingsService() async throws {
        let world = try WP0001World()
        let service = world.providerSettings
        let config = ProviderConfig(id: MaatID(), kind: .anthropic, name: "WP0001 Anbieter",
                                    baseURL: try #require(URL(string: "https://example.invalid")),
                                    credentialAccount: "wp0001.account", defaultModelID: "wp0001-model")
        await WP0001Probe.returns("configs") { try await service.configs() }
        await WP0001Probe.returns("save mit Geheimnis") { try await service.save(config, secret: "wp0001-dummy-secret") }
        await WP0001Probe.returns("save ohne Geheimnis") { try await service.save(config, secret: nil) }
        await WP0001Probe.returns("models") { try await service.models(for: config.id) }
        await WP0001Probe.returns("models unbekannt") { try await service.models(for: MaatID()) }
        await WP0001Probe.returns("selection") { try await service.selection() }
        await WP0001Probe.returns("select") {
            try await service.select(ModelSelection(providerID: config.id, modelID: "wp0001-model"))
        }
        await WP0001Probe.returns("select nil") { try await service.select(nil) }
        await WP0001Probe.returns("remove") { try await service.remove(config.id) }
        await WP0001Probe.returns("remove unbekannt") { try await service.remove(MaatID()) }
    }
}
