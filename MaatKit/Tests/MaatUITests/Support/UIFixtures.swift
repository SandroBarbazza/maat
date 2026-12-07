import Foundation
import MaatCore
import MaatFakes

/// Bausteine für synthetische Testdaten der UI-Tests: Planungsstand, Einträge, Bereiche,
/// Kalender und Vorschläge. Alle Parameter ausser dem Wesentlichen haben Vorgaben.
/// Nur erfundene, generische Inhalte.
enum UIFixtures {
    /// Montag, 7. Dezember 2026, 08:00 in Europe/Zurich (07:00 UTC).
    static let referenceDate = Date(timeIntervalSince1970: 1_796_626_800)

    /// Kalender der Testuhr: gregorianisch, Europe/Zurich, Wochenbeginn Montag, de_CH.
    static var zurichCalendar: Calendar { TestClock.zurich }

    /// Lokaler Zeitpunkt im Kalender `calendar`; ungültige Angaben ergeben `referenceDate`.
    static func date(
        _ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0,
        calendar: Calendar = TestClock.zurich
    ) -> Date {
        let components = DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)
        return calendar.date(from: components) ?? referenceDate
    }

    // MARK: Planungsstand

    static func snapshot(
        generatedAt: Date = referenceDate,
        window: DateInterval? = nil,
        access: [AppleEntity: AccessState] = [.event: .fullAccess, .reminder: .fullAccess],
        calendars: [AppleCalendar] = [],
        fixedCalendarIDs: Set<String> = [],
        areas: [Area] = [],
        areaSources: [AreaSource] = [],
        items: [PlanItem] = [],
        history: [PlanItem] = [],
        issues: [PlanningIssue] = []
    ) -> PlanningSnapshot {
        PlanningSnapshot(
            generatedAt: generatedAt,
            window: window ?? DateInterval(start: generatedAt.addingTimeInterval(-14 * 86_400), duration: 56 * 86_400),
            access: access,
            calendars: calendars,
            fixedCalendarIDs: fixedCalendarIDs,
            areas: areas,
            areaSources: areaSources,
            items: items,
            history: history,
            issues: issues
        )
    }

    static func area(
        _ name: String,
        sortIndex: Int,
        id: MaatID = MaatID(),
        archivedAt: Date? = nil,
        colorName: String? = nil
    ) -> Area {
        Area(id: id, name: name, colorName: colorName, sortIndex: sortIndex, archivedAt: archivedAt)
    }

    static func calendar(
        _ id: String,
        title: String? = nil,
        entity: AppleEntity = .event,
        allowsModifications: Bool = true,
        sourceID: String = "quelle-lokal",
        sourceTitle: String = "Lokal"
    ) -> AppleCalendar {
        AppleCalendar(
            id: id,
            sourceID: sourceID,
            sourceTitle: sourceTitle,
            entity: entity,
            title: title ?? id,
            allowsModifications: allowsModifications
        )
    }

    static func appleKey(_ entity: AppleEntity, localID: String = UUID().uuidString, calendarID: String) -> AppleItemKey {
        AppleItemKey(entity: entity, localID: localID, calendarID: calendarID, sourceID: "quelle-lokal")
    }

    // MARK: Einträge

    /// Allgemeiner `PlanItem` ohne Apple-Wert; alle Beziehungen leer.
    static func planItem(
        _ title: String,
        id: PlanItemID? = nil,
        entity: AppleEntity = .reminder,
        calendarID: String = "liste-1",
        isReadOnly: Bool = false,
        areaIDs: Set<MaatID> = [],
        isWorkBlock: Bool = false,
        isDeadline: Bool = false,
        kanban: KanbanColumn? = nil,
        earmarks: [DayKey] = [],
        estimateMinutes: Int? = nil,
        bookedSeconds: Int = 0
    ) -> PlanItem {
        PlanItem(
            id: id ?? .apple(appleKey(entity, calendarID: calendarID)),
            entity: entity,
            title: title,
            linkState: .linked,
            calendarID: calendarID,
            isReadOnly: isReadOnly,
            areaIDs: areaIDs,
            isWorkBlock: isWorkBlock,
            isDeadline: isDeadline,
            children: [],
            checklist: [],
            blocks: [],
            deadlineMembers: [],
            blockers: [],
            kanban: kanban,
            earmarks: earmarks,
            estimateMinutes: estimateMinutes,
            bookedSeconds: bookedSeconds
        )
    }

    /// Aufgabe (Erinnerung) mit Apple-Wert; ID ist der Apple-Schlüssel.
    static func taskItem(
        _ title: String,
        listID: String = "liste-1",
        due: DueDate? = nil,
        isCompleted: Bool = false,
        areaIDs: Set<MaatID> = [],
        kanban: KanbanColumn = .open,
        isDeadline: Bool = false
    ) -> PlanItem {
        let key = appleKey(.reminder, calendarID: listID)
        var item = planItem(
            title, id: .apple(key), entity: .reminder, calendarID: listID, areaIDs: areaIDs,
            isDeadline: isDeadline, kanban: isCompleted ? .done : kanban
        )
        item.reminder = AppleReminder(
            key: key, title: title, due: due, priority: 0, isCompleted: isCompleted,
            completionDate: isCompleted ? referenceDate : nil, hasAlarms: false
        )
        return item
    }

    /// Termin mit Apple-Wert; ID ist der Apple-Schlüssel.
    static func eventItem(
        _ title: String,
        start: Date,
        end: Date,
        calendarID: String = "kalender-1",
        isAllDay: Bool = false,
        isReadOnly: Bool = false,
        areaIDs: Set<MaatID> = [],
        isWorkBlock: Bool = false
    ) -> PlanItem {
        let key = appleKey(.event, calendarID: calendarID)
        var item = planItem(
            title, id: .apple(key), entity: .event, calendarID: calendarID, isReadOnly: isReadOnly,
            areaIDs: areaIDs, isWorkBlock: isWorkBlock
        )
        item.event = MaatCore.AppleEvent(
            key: key, title: title, start: start, end: end, isAllDay: isAllDay, isDetached: false, hasAlarms: false
        )
        return item
    }

    // MARK: Vorschläge

    static func mcpOrigin(_ clientName: String = "Testclient") -> ToolOrigin {
        .mcp(clientName: clientName)
    }

    static func chatOrigin(modelID: String = "testmodell-1", providerID: MaatID = MaatID()) -> ToolOrigin {
        .chat(ModelSelection(providerID: providerID, modelID: modelID))
    }

    static func proposal(
        id: MaatID = MaatID(),
        origin: ToolOrigin = mcpOrigin(),
        actions: [ProposedAction],
        status: ProposalStatus = .pending,
        createdAt: Date = referenceDate,
        conversationID: MaatID? = nil
    ) -> Proposal {
        Proposal(id: id, origin: origin, createdAt: createdAt, status: status, actions: actions, conversationID: conversationID)
    }

    static func action(_ payload: ActionPayload, id: MaatID = MaatID(), target: PlanItemID? = nil) -> ProposedAction {
        ProposedAction(id: id, target: target, payload: payload)
    }

    static func createTaskPayload(_ title: String = "Übung 3") -> ActionPayload {
        .createTask(TaskDraft(title: title, priority: 0, isDeadline: false))
    }

    static func createEventPayload(_ title: String = "Lerngruppe") -> ActionPayload {
        let start = date(2026, 12, 8, 14)
        return .createEvent(EventPlanDraft(title: title, start: start, end: start.addingTimeInterval(3_600), isAllDay: false, isWorkBlock: false, tasks: []))
    }

    static func updateTaskPayload(_ title: String = "Übung 3 überarbeiten") -> ActionPayload {
        var patch = TaskPatch()
        patch.title = .set(title)
        return .updateTask(patch)
    }

    static func updateEventPayload(_ title: String = "Lerngruppe verschoben") -> ActionPayload {
        var patch = EventPatch()
        patch.title = .set(title)
        return .updateEvent(patch)
    }

    static func completePayload(_ completed: Bool = true) -> ActionPayload {
        .complete(completed)
    }

    static func movePayload(_ title: String = "Lernblock") -> ActionPayload {
        let start = date(2026, 12, 8, 9)
        let old = DateInterval(start: start, duration: 3_600)
        let new = DateInterval(start: start.addingTimeInterval(7_200), duration: 3_600)
        return .move(ProposedMove(
            id: MaatID(), item: .record(MaatID()), title: title, old: old, new: new, cause: .requested, warnings: []
        ))
    }
}
