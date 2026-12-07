import Foundation
import Testing
import MaatCore

/// Synthetische Datensätze aller Arten aus C3.
private enum Samples {
    static let t0 = WP0001Fixture.base
    static let t1 = WP0001Fixture.base.addingTimeInterval(3_600)
    static let t2 = WP0001Fixture.base.addingTimeInterval(7_200)

    static let rule = RecurrenceRule(frequency: .weekly, interval: 2, weekdays: [2, 4], endDate: t2, occurrenceCount: 10)
    static let due = DueDate(date: t1, hasTime: true)
    static let selection = ModelSelection(providerID: MaatID(), modelID: "wp0001-model")

    static func area() -> Area {
        Area(id: MaatID(), name: "WP0001 Bereich", colorName: "teal", targetListID: "wp0001-list",
             targetCalendarID: "wp0001-calendar", sortIndex: 3, archivedAt: t2)
    }

    static func areaSource() -> AreaSource {
        AreaSource(id: MaatID(), areaID: MaatID(), calendarID: "wp0001-calendar", entity: .reminder)
    }

    static func itemRecords() -> [ItemRecord] {
        let fingerprint = ItemFingerprint(title: "WP0001 Eintrag", calendarID: "wp0001-calendar", date: t0,
                                          isCompleted: true, completionDate: t1)
        let states: [LinkState] = [.linked, .unavailable(since: t0), .ambiguous(since: t1), .deleted(at: t2)]
        var key = WP0001Fixture.eventKey()
        key.occurrenceDate = t0
        return states.map { state in
            ItemRecord(id: MaatID(), ref: key, state: state, lastKnown: fingerprint, isWorkBlock: true,
                       isDeadline: false, parentID: MaatID(), seriesID: MaatID(), startedAt: t1, createdAt: t0)
        }
    }

    static func areaAssignment() -> AreaAssignment { AreaAssignment(id: MaatID(), areaID: MaatID(), itemID: MaatID()) }
    static func blockTask() -> BlockTask { BlockTask(id: MaatID(), blockItemID: MaatID(), taskItemID: MaatID(), sortIndex: 1) }
    static func deadlineLink() -> DeadlineLink { DeadlineLink(id: MaatID(), deadlineItemID: MaatID(), taskItemID: MaatID()) }
    static func dependency() -> Dependency { Dependency(id: MaatID(), blockedItemID: MaatID(), prerequisiteItemID: MaatID()) }
    static func earmark() -> Earmark { Earmark(id: MaatID(), itemID: MaatID(), day: DayKey(year: 2026, month: 12, day: 8)) }
    static func estimate() -> Estimate { Estimate(id: MaatID(), itemID: MaatID(), totalMinutes: 90) }

    static func recurringSeries() -> [RecurringSeries] {
        let followUp = PendingFollowUp(predecessorItemID: MaatID(), due: due, title: "WP0001 Folge",
                                       listID: "wp0001-list", plannedAt: t2)
        return [
            RecurringSeries(id: MaatID(), recurrence: .calendar(rule), currentItemID: MaatID(), currentDue: due,
                            pendingFollowUp: followUp),
            RecurringSeries(id: MaatID(), recurrence: .afterCompletion(RecurrenceInterval(value: 3, unit: .daily)),
                            currentItemID: nil, currentDue: nil, pendingFollowUp: nil),
        ]
    }

    static func calendarSetting() -> CalendarSetting { CalendarSetting(id: MaatID(), calendarID: "wp0001-calendar", isFixed: true) }
    static func workSession() -> WorkSession { WorkSession(id: MaatID(), blockItemID: MaatID(), plannedMinutes: 50, createdAt: t0) }

    static func sessionEvents() -> [SessionEvent] {
        let session = MaatID()
        return [SessionEventKind.start, .pause, .resume, .switchTask, .stop].map { kind in
            SessionEvent(id: MaatID(), sessionID: session, kind: kind, taskItemID: MaatID(), at: t1, deviceID: "wp0001-device")
        }
    }

    static func accessPolicy() -> ModelAccessPolicy {
        ModelAccessPolicy(id: ModelAccessPolicy.singletonID, allowedCalendarIDs: ["wp0001-calendar", "wp0001-list"],
                          allowedActions: Set(ModelAction.allCases), updatedAt: t0)
    }

    static func proposal() -> Proposal {
        let taskDraft = TaskDraft(title: "WP0001 Aufgabe", listID: "wp0001-list", due: due, priority: 5, notes: "n",
                                  recurrence: .afterCompletion(RecurrenceInterval(value: 1, unit: .weekly)),
                                  areaID: MaatID(), parent: .record(MaatID()), deadline: .apple(WP0001Fixture.reminderKey()),
                                  earmark: DayKey(year: 2026, month: 12, day: 9), estimateMinutes: 30, isDeadline: false)
        let eventDraft = EventPlanDraft(title: "WP0001 Block", calendarID: "wp0001-calendar", start: t0, end: t1,
                                        isAllDay: false, location: "Ort", notes: nil, recurrence: rule, areaID: MaatID(),
                                        isWorkBlock: true, tasks: [.record(MaatID()), .apple(WP0001Fixture.reminderKey("2"))])
        var taskPatch = TaskPatch()
        taskPatch.title = .set("Neu")
        taskPatch.due = .set(nil)
        taskPatch.recurrence = .set(.calendar(rule))
        var eventPatch = EventPatch()
        eventPatch.start = .set(t1)
        eventPatch.recurrence = .set(nil)
        let move = ProposedMove(id: MaatID(), item: .apple(WP0001Fixture.eventKey()), title: "WP0001 Block",
                                old: DateInterval(start: t0, end: t1), new: DateInterval(start: t1, end: t2),
                                cause: .displaced(byTitle: "Anderer"),
                                warnings: [.tightTransition(neighborTitle: "N", gapMinutes: 5),
                                           .afterDeadline(title: "F", due: t2), .beforePrerequisite(title: "V"),
                                           .outsideDayWindow])
        let original = ItemValues(title: "Alt", calendarID: "wp0001-calendar", start: t0, end: t1, due: due,
                                  notes: "n", isCompleted: false)
        let payloads: [ActionPayload] = [
            .createTask(taskDraft), .createEvent(eventDraft), .updateTask(taskPatch), .updateEvent(eventPatch),
            .complete(true), .move(move),
        ]
        let outcomes: [ActionOutcome?] = [.executed(.record(MaatID())), .executed(nil), .failed("f"), .skipped, nil, nil]
        let actions = zip(payloads, outcomes).map { payload, outcome in
            ProposedAction(id: MaatID(), target: .record(MaatID()), original: original, payload: payload,
                           span: .thisAndFuture, outcome: outcome, executedAt: outcome == nil ? nil : t2)
        }
        return Proposal(id: MaatID(), origin: .chat(selection), createdAt: t0, status: .partiallyConfirmed,
                        actions: actions, conversationID: MaatID())
    }

    static func mcpProposal() -> Proposal {
        Proposal(id: MaatID(), origin: .mcp(clientName: "WP0001 Client"), createdAt: t0, status: .pending,
                 actions: [], conversationID: nil)
    }

    static func conversation() -> Conversation {
        Conversation(id: MaatID(), title: "WP0001 Gespräch", createdAt: t0, selection: selection)
    }

    static func chatMessages() -> [ChatMessage] {
        let call = ToolCall(id: "call-1", name: "maat_get_context", arguments: .object(["x": .number(1)]))
        return [
            ChatMessage(id: MaatID(), conversationID: MaatID(), index: 0, role: .user, parts: [.text("Hallo")],
                        origin: nil, opaque: nil),
            ChatMessage(id: MaatID(), conversationID: MaatID(), index: 1, role: .assistant,
                        parts: [.text("Antwort"), .toolCall(call)], origin: selection, opaque: Data([1, 2, 3])),
            ChatMessage(id: MaatID(), conversationID: MaatID(), index: 2, role: .tool,
                        parts: [.toolResult(callID: "call-1", content: .object(["ok": .bool(true)]), isError: false,
                                            sourceTags: ["wp0001-calendar"])],
                        origin: nil, opaque: nil),
        ]
    }

    static func providerConfig() throws -> ProviderConfig {
        ProviderConfig(id: MaatID(), kind: .openAICompatible, name: "WP0001 Anbieter",
                       baseURL: try #require(URL(string: "https://example.invalid/v1")),
                       credentialAccount: "wp0001.account", defaultModelID: "wp0001-model")
    }

    static func appSetting() -> AppSetting { AppSetting(id: MaatID(), key: "wp0001.key", value: "wert") }
}

@Suite("WP_0001 C3 Datensätze")
struct WP0001RecordsTests {
    private static func expectRoundTrip<R: MaatRecord>(_ record: R, sourceLocation: SourceLocation = #_sourceLocation) throws {
        let decoded = try WP0001Probe.roundTrip(record)
        #expect(decoded == record, "\(R.self)", sourceLocation: sourceLocation)
        #expect(decoded.id == record.id, sourceLocation: sourceLocation)
    }

    @Test("Codable-Rundlauf ergibt Gleichheit für jeden Datensatztyp")
    func roundTripAllRecords() throws {
        try Self.expectRoundTrip(Samples.area())
        try Self.expectRoundTrip(Samples.areaSource())
        for record in Samples.itemRecords() { try Self.expectRoundTrip(record) }
        try Self.expectRoundTrip(Samples.areaAssignment())
        try Self.expectRoundTrip(Samples.blockTask())
        try Self.expectRoundTrip(Samples.deadlineLink())
        try Self.expectRoundTrip(Samples.dependency())
        try Self.expectRoundTrip(Samples.earmark())
        try Self.expectRoundTrip(Samples.estimate())
        for record in Samples.recurringSeries() { try Self.expectRoundTrip(record) }
        try Self.expectRoundTrip(Samples.calendarSetting())
        try Self.expectRoundTrip(Samples.workSession())
        for record in Samples.sessionEvents() { try Self.expectRoundTrip(record) }
        try Self.expectRoundTrip(Samples.accessPolicy())
        try Self.expectRoundTrip(Samples.proposal())
        try Self.expectRoundTrip(Samples.mcpProposal())
        try Self.expectRoundTrip(Samples.conversation())
        for record in Samples.chatMessages() { try Self.expectRoundTrip(record) }
        try Self.expectRoundTrip(try Samples.providerConfig())
        try Self.expectRoundTrip(Samples.appSetting())
    }

    @Test("Optionale Felder: Vorgabe nil und Rundlauf mit nil")
    func optionalDefaultsAndNilRoundTrip() throws {
        let area = Area(id: MaatID(), name: "WP0001", sortIndex: 0)
        #expect(area.colorName == nil)
        #expect(area.targetListID == nil)
        #expect(area.targetCalendarID == nil)
        #expect(area.archivedAt == nil)
        try Self.expectRoundTrip(area)
        let session = WorkSession(id: MaatID(), createdAt: Samples.t0)
        #expect(session.blockItemID == nil)
        #expect(session.plannedMinutes == nil)
        try Self.expectRoundTrip(session)
    }

    @Test("kind je Typ nach C3")
    func kindPerType() {
        #expect(Area.kind == .area)
        #expect(AreaSource.kind == .areaSource)
        #expect(ItemRecord.kind == .item)
        #expect(AreaAssignment.kind == .areaAssignment)
        #expect(BlockTask.kind == .blockTask)
        #expect(DeadlineLink.kind == .deadlineLink)
        #expect(Dependency.kind == .dependency)
        #expect(Earmark.kind == .earmark)
        #expect(Estimate.kind == .estimate)
        #expect(RecurringSeries.kind == .series)
        #expect(CalendarSetting.kind == .calendarSetting)
        #expect(WorkSession.kind == .workSession)
        #expect(SessionEvent.kind == .sessionEvent)
        #expect(ModelAccessPolicy.kind == .accessPolicy)
        #expect(Proposal.kind == .proposal)
        #expect(Conversation.kind == .conversation)
        #expect(ChatMessage.kind == .chatMessage)
        #expect(ProviderConfig.kind == .providerConfig)
        #expect(AppSetting.kind == .appSetting)
    }

    @Test("kind ist eindeutig und jede RecordKind hat genau einen Typ")
    func kindsAreBijective() {
        let types: [any MaatRecord.Type] = [
            Area.self, AreaSource.self, ItemRecord.self, AreaAssignment.self, BlockTask.self, DeadlineLink.self,
            Dependency.self, Earmark.self, Estimate.self, RecurringSeries.self, CalendarSetting.self, WorkSession.self,
            SessionEvent.self, ModelAccessPolicy.self, Proposal.self, Conversation.self, ChatMessage.self,
            ProviderConfig.self, AppSetting.self,
        ]
        let kinds = types.map { $0.kind }
        #expect(Set(kinds).count == kinds.count)
        #expect(Set(kinds) == Set(RecordKind.allCases))
        #expect(RecordKind.allCases.count == types.count)
    }
}

@Suite("WP_0001 C3 ModelAccessPolicy")
struct WP0001ModelAccessPolicyTests {
    @Test("singletonID ist fest")
    func singletonIsFixed() throws {
        let first = ModelAccessPolicy.singletonID
        let second = ModelAccessPolicy.singletonID
        #expect(first == second)
        #expect(try WP0001Probe.roundTrip(first) == first)
    }

    @Test("Leere Freigabe enthält keine Quelle und keine Aktion")
    func emptyPolicy() throws {
        let policy = ModelAccessPolicy(id: ModelAccessPolicy.singletonID, allowedCalendarIDs: [], allowedActions: [],
                                       updatedAt: WP0001Fixture.base)
        #expect(policy.id == ModelAccessPolicy.singletonID)
        #expect(policy.allowedCalendarIDs.isEmpty)
        #expect(policy.allowedActions.isEmpty)
        for action in ModelAction.allCases {
            #expect(!policy.allowedActions.contains(action))
        }
        let decoded = try WP0001Probe.roundTrip(policy)
        #expect(decoded == policy)
        #expect(decoded.allowedCalendarIDs.isEmpty)
        #expect(decoded.allowedActions.isEmpty)
    }
}
