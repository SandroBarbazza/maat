import Foundation

/// Schreibende Werkzeuge und Vorschlagsstatus. Sie prüfen die Eingabe, lösen Handles auf, halten die
/// ursprünglichen Werte fest und legen über `ProposalService.create` einen ausstehenden Vorschlag
/// an. Ausgeführt wird hier nichts; dafür gibt es keinen Weg ohne Bestätigung durch den Nutzer.
extension ModelGateway {
    // MARK: Anlegen

    func proposeCreateTask(_ input: ToolInput, _ policy: ModelAccessPolicy, _ origin: ToolOrigin) async throws -> ToolOutcome {
        let snapshot = await reading.snapshot()
        let calendar = clock.calendar
        guard let title = try input.title("title") else { throw ToolFailure.invalidInput }
        var due: DueDate?
        if let text = input.string("due") {
            guard let parsed = ToolFormat.parseDue(text, calendar: calendar) else {
                throw ToolFailure.invalid("Ungültige Fälligkeit; erwartet YYYY-MM-DD oder ISO 8601 mit Zeitzone.")
            }
            due = parsed
        }
        let priority = try input.priority("priority")
        var estimate: Int?
        if input.has("estimate_minutes") {
            guard let minutes = input.integer("estimate_minutes"), (0...100_000).contains(minutes) else {
                throw ToolFailure.invalid("«estimate_minutes» darf nicht negativ sein.")
            }
            estimate = minutes
        }
        let recurrence = try input.object("recurrence").map(Self.recurrence)
        let area = try input.string("area").map { try Self.area($0, in: snapshot) }
        let listID = try writeTarget(.reminder, explicit: input.string("list_id"), area: area, snapshot: snapshot, policy: policy)

        let draft = TaskDraft(
            title: title,
            listID: listID,
            due: due,
            priority: priority ?? 0,
            notes: input.string("notes"),
            recurrence: recurrence,
            areaID: area?.id,
            estimateMinutes: estimate,
            isDeadline: false
        )
        let action = ProposedAction(id: ids.next(), payload: .createTask(draft))

        var proposed: [String: JSONValue] = ["title": .string(title)]
        if let due { proposed["due"] = .string(ToolFormat.due(due, calendar: calendar)) }
        if let listID { proposed["list"] = sourceValue(listID, snapshot: snapshot) }
        if let area { proposed["area"] = Self.areaValue(area) }
        if let notes = input.string("notes") { proposed["notes"] = .string(notes) }
        if let priority { proposed["priority"] = .number(Double(priority)) }
        if let estimate { proposed["estimate_minutes"] = .number(Double(estimate)) }
        if let value = input.values["recurrence"] { proposed["recurrence"] = value }

        let preview = Self.previewAction(action, kind: "create_task", target: listID.map(handles.sourceHandle), original: nil, proposed: proposed)
        return try await propose([action], previews: [preview], tags: Set([listID].compactMap { $0 }), origin: origin)
    }

    func proposeCreateEvent(_ input: ToolInput, _ policy: ModelAccessPolicy, _ origin: ToolOrigin) async throws -> ToolOutcome {
        let snapshot = await reading.snapshot()
        let calendar = clock.calendar
        guard let title = try input.title("title"), let start = try input.time("start"), let end = try input.time("end") else {
            throw ToolFailure.invalidInput
        }
        guard end > start else {
            throw ToolFailure.invalid("Das Ende muss nach dem Beginn liegen.")
        }
        let area = try input.string("area").map { try Self.area($0, in: snapshot) }
        var tasks: [PlanItem] = []
        var taskHandles: [String] = []
        for value in input.array("task_ids") ?? [] {
            guard case .string(let handle) = value else { throw ToolFailure.invalidInput }
            let task = try resolveEntry(handle, snapshot: snapshot, policy: policy)
            guard task.entity == .reminder, task.reminder != nil else {
                throw ToolFailure.invalid("«task_ids» darf nur Aufgaben enthalten.")
            }
            if !tasks.contains(where: { $0.id == task.id }) {
                tasks.append(task)
                taskHandles.append(handles.entryHandle(for: task))
            }
        }
        let calendarID = try writeTarget(.event, explicit: input.string("calendar_id"), area: area, snapshot: snapshot, policy: policy)
        let workBlock = input.bool("work_block") ?? false

        let draft = EventPlanDraft(
            title: title,
            calendarID: calendarID,
            start: start,
            end: end,
            isAllDay: false,
            location: input.string("location"),
            notes: input.string("notes"),
            areaID: area?.id,
            isWorkBlock: workBlock,
            tasks: tasks.map(\.id)
        )
        let action = ProposedAction(id: ids.next(), payload: .createEvent(draft))

        var proposed: [String: JSONValue] = [
            "title": .string(title),
            "start": .string(ToolFormat.time(start, calendar: calendar)),
            "end": .string(ToolFormat.time(end, calendar: calendar)),
            "work_block": .bool(workBlock),
        ]
        if let calendarID { proposed["calendar"] = sourceValue(calendarID, snapshot: snapshot) }
        if let area { proposed["area"] = Self.areaValue(area) }
        if !taskHandles.isEmpty { proposed["task_ids"] = .array(taskHandles.map(JSONValue.string)) }
        if let notes = input.string("notes") { proposed["notes"] = .string(notes) }
        if let location = input.string("location") { proposed["location"] = .string(location) }

        var tags = Set(tasks.map(\.calendarID))
        if let calendarID { tags.insert(calendarID) }
        let preview = Self.previewAction(action, kind: "create_event", target: calendarID.map(handles.sourceHandle), original: nil, proposed: proposed)
        return try await propose([action], previews: [preview], tags: tags, origin: origin)
    }

    // MARK: Ändern

    func proposeUpdateTask(_ input: ToolInput, _ policy: ModelAccessPolicy, _ origin: ToolOrigin) async throws -> ToolOutcome {
        let snapshot = await reading.snapshot()
        let calendar = clock.calendar
        let item = try resolveEntry(try input.requiredString("id"), snapshot: snapshot, policy: policy)
        guard item.entity == .reminder, let reminder = item.reminder else {
            throw ToolFailure.invalid("«id» muss eine Aufgabe sein.")
        }

        var patch = TaskPatch()
        var original: [String: JSONValue] = [:]
        var proposed: [String: JSONValue] = [:]
        if let title = try input.title("title") {
            patch.title = .set(title)
            original["title"] = .string(reminder.title)
            proposed["title"] = .string(title)
        }
        if input.has("due") {
            var due: DueDate?
            if let text = input.string("due") {
                guard let parsed = ToolFormat.parseDue(text, calendar: calendar) else {
                    throw ToolFailure.invalid("Ungültige Fälligkeit; erwartet YYYY-MM-DD oder ISO 8601 mit Zeitzone.")
                }
                due = parsed
            }
            patch.due = .set(due)
            original["due"] = reminder.due.map { .string(ToolFormat.due($0, calendar: calendar)) } ?? .null
            proposed["due"] = due.map { .string(ToolFormat.due($0, calendar: calendar)) } ?? .null
        }
        if input.has("notes") {
            // Bisherige Notizen werden nicht ausgegeben (Minimierung).
            let notes = input.string("notes")
            patch.notes = .set(notes)
            proposed["notes"] = notes.map(JSONValue.string) ?? .null
        }
        if let priority = try input.priority("priority") {
            patch.priority = .set(priority)
            original["priority"] = .number(Double(reminder.priority))
            proposed["priority"] = .number(Double(priority))
        }
        let completed = input.bool("completed")
        guard patch != TaskPatch() || completed != nil else {
            throw ToolFailure.invalid("Keine Änderung angegeben.")
        }

        let values = ProposalEvaluation.values(of: item)
        let handle = handles.entryHandle(for: item)
        var actions: [ProposedAction] = []
        var previews: [JSONValue] = []
        if patch != TaskPatch() {
            let action = ProposedAction(id: ids.next(), target: item.id, original: values, payload: .updateTask(patch))
            actions.append(action)
            previews.append(Self.previewAction(action, kind: "update_task", target: handle, original: original, proposed: proposed))
        }
        if let completed {
            let action = ProposedAction(id: ids.next(), target: item.id, original: values, payload: .complete(completed))
            actions.append(action)
            previews.append(Self.previewAction(
                action,
                kind: "complete",
                target: handle,
                original: ["completed": .bool(reminder.isCompleted)],
                proposed: ["completed": .bool(completed)]
            ))
        }
        return try await propose(actions, previews: previews, tags: [item.calendarID], origin: origin)
    }

    func proposeUpdateEvent(_ input: ToolInput, _ policy: ModelAccessPolicy, _ origin: ToolOrigin) async throws -> ToolOutcome {
        let snapshot = await reading.snapshot()
        let calendar = clock.calendar
        let item = try resolveEntry(try input.requiredString("id"), snapshot: snapshot, policy: policy)
        guard item.entity == .event, let event = item.event else {
            throw ToolFailure.invalid("«id» muss ein Termin sein.")
        }

        var patch = EventPatch()
        var original: [String: JSONValue] = [:]
        var proposed: [String: JSONValue] = [:]
        if let title = try input.title("title") {
            patch.title = .set(title)
            original["title"] = .string(event.title)
            proposed["title"] = .string(title)
        }
        let start = try input.time("start")
        let end = try input.time("end")
        if let start {
            patch.start = .set(start)
            original["start"] = .string(ToolFormat.time(event.start, calendar: calendar))
            proposed["start"] = .string(ToolFormat.time(start, calendar: calendar))
        }
        if let end {
            patch.end = .set(end)
            original["end"] = .string(ToolFormat.time(event.end, calendar: calendar))
            proposed["end"] = .string(ToolFormat.time(end, calendar: calendar))
        }
        if start != nil || end != nil {
            guard (end ?? event.end) > (start ?? event.start) else {
                throw ToolFailure.invalid("Das Ende muss nach dem Beginn liegen.")
            }
        }
        if input.has("notes") {
            let notes = input.string("notes")
            patch.notes = .set(notes)
            proposed["notes"] = notes.map(JSONValue.string) ?? .null
        }
        if input.has("location") {
            let location = input.string("location")
            patch.location = .set(location)
            proposed["location"] = location.map(JSONValue.string) ?? .null
        }
        var span: SeriesSpan?
        if let text = input.string("span") {
            switch text {
            case "this": span = .thisOccurrence
            case "this_and_future": span = .thisAndFuture
            default: throw ToolFailure.invalidInput
            }
        }
        guard patch != EventPatch() else {
            throw ToolFailure.invalid("Keine Änderung angegeben.")
        }

        let action = ProposedAction(
            id: ids.next(),
            target: item.id,
            original: ProposalEvaluation.values(of: item),
            payload: .updateEvent(patch),
            span: span
        )
        let preview = Self.previewAction(
            action,
            kind: "update_event",
            target: handles.entryHandle(for: item),
            original: original,
            proposed: proposed
        )
        return try await propose([action], previews: [preview], tags: [item.calendarID], origin: origin)
    }

    // MARK: Verschieben

    func proposeMoveBlocks(_ input: ToolInput, _ policy: ModelAccessPolicy, _ origin: ToolOrigin) async throws -> ToolOutcome {
        let snapshot = await reading.snapshot()
        let calendar = clock.calendar
        let entries = input.array("moves") ?? []
        guard !entries.isEmpty, entries.count <= 20 else {
            throw ToolFailure.invalid("«moves» muss 1 bis 20 Einträge enthalten.")
        }
        var moves: [BlockMove] = []
        for entry in entries {
            guard case .object(let object) = entry else { throw ToolFailure.invalidInput }
            let move = ToolInput(values: object)
            let item = try resolveEntry(try move.requiredString("id"), snapshot: snapshot, policy: policy)
            guard item.entity == .event, let event = item.event, !event.isAllDay else {
                throw ToolFailure.invalid("«moves» darf nur zeitgebundene Termine enthalten.")
            }
            guard let start = try move.time("start") else { throw ToolFailure.invalidInput }
            let end = try move.time("end")
            if let end, end <= start {
                throw ToolFailure.invalid("Das Ende muss nach dem Beginn liegen.")
            }
            guard !moves.contains(where: { $0.item == item.id }) else {
                throw ToolFailure.invalid("Jeder Termin darf nur einmal verschoben werden.")
            }
            moves.append(BlockMove(item: item.id, newStart: start, newEnd: end))
        }

        // Der Plan entsteht nur aus freigegebenen Quellen (L24): Einträge ausserhalb der Freigabe
        // belegen nichts, werden nicht verdrängt und verändern die Antwort nicht. Kollisionen mit
        // ihnen zeigt `ProposalService.review` dem Nutzer in der App.
        let request = MoveRequest(moves: moves)
        let view = Self.approvedView(snapshot, policy)
        let approvedPlan = RescheduleEngine.plan(
            request,
            in: view,
            settings: .standard,
            calendar: calendar,
            ids: ids
        )
        guard !approvedPlan.changes.isEmpty else {
            throw ToolFailure.invalid("Für diese Verschiebung gibt es keine ausführbare Änderung.")
        }
        // Der eingesetzte Dienst plant ebenfalls; sein Plan wird nur übernommen, wenn er inhaltlich
        // dem freigegebenen gleicht. Fehler und Abweichungen des Dienstes bleiben folgenlos.
        let servicePlan = try? await rescheduling.plan(request)
        let changes = servicePlan.flatMap { Self.adoptedChanges(approved: approvedPlan, service: $0) }
            ?? approvedPlan.changes

        var actions: [ProposedAction] = []
        var previews: [JSONValue] = []
        var tags = Set<String>()
        for change in changes {
            guard let item = ProposalEvaluation.item(for: change.item, in: view), Self.isApproved(item, policy) else {
                throw ToolFailure.unavailable
            }
            let action = ProposedAction(
                id: ids.next(),
                target: change.item,
                original: ProposalEvaluation.values(of: item),
                payload: .move(change),
                span: .thisOccurrence
            )
            actions.append(action)
            tags.insert(item.calendarID)
            previews.append(Self.previewAction(
                action,
                kind: "move",
                target: handles.entryHandle(for: item),
                original: [
                    "start": .string(ToolFormat.time(change.old.start, calendar: calendar)),
                    "end": .string(ToolFormat.time(change.old.end, calendar: calendar)),
                ],
                proposed: [
                    "start": .string(ToolFormat.time(change.new.start, calendar: calendar)),
                    "end": .string(ToolFormat.time(change.new.end, calendar: calendar)),
                ]
            ))
        }
        return try await propose(actions, previews: previews, tags: tags, origin: origin)
    }

    // MARK: Status

    func proposalStatus(_ input: ToolInput, _ policy: ModelAccessPolicy, _ origin: ToolOrigin) async throws -> ToolOutcome {
        guard let uuid = UUID(uuidString: try input.requiredString("proposal_id")) else {
            throw ToolFailure.unknownID
        }
        let proposal: Proposal?
        do {
            proposal = try await proposals.stored(MaatID(uuid))
        } catch {
            throw ToolFailure.unavailable
        }
        // Nur eigene Vorschläge: gleiche Herkunft wie der Aufruf.
        guard let proposal, proposal.origin == origin else {
            throw ToolFailure.unknownID
        }

        var snapshot = await reading.snapshot()
        let executedIDs = proposal.actions.compactMap { action -> PlanItemID? in
            if case .executed(let id?)? = action.outcome { return id }
            return nil
        }
        if executedIDs.contains(where: { ProposalEvaluation.item(for: $0, in: snapshot) == nil }),
           let fresh = try? await reading.refresh() {
            snapshot = fresh
        }

        var results: [JSONValue] = []
        var tags = Set<String>()
        for action in proposal.actions {
            var entry: [String: JSONValue] = ["action_id": .string(action.id.description)]
            switch action.outcome {
            case .executed(let id)?:
                entry["status"] = .string("executed")
                if let id, let item = ProposalEvaluation.item(for: id, in: snapshot), Self.isApproved(item, policy) {
                    entry["id"] = .string(handles.entryHandle(for: item))
                    tags.insert(item.calendarID)
                }
            case .skipped?:
                entry["status"] = .string("skipped")
            case .failed?:
                entry["status"] = .string("failed")
            case nil:
                guard action.executedAt != nil else { continue }
                entry["status"] = .string("failed")
            }
            results.append(.object(entry))
        }
        let status: String
        switch proposal.status {
        case .pending: status = "confirmation_pending"
        case .confirmed: status = "confirmed"
        case .partiallyConfirmed: status = "partially_confirmed"
        case .cancelled: status = "cancelled"
        }
        return ToolOutcome(
            content: .object(["status": .string(status), "results": .array(results)]),
            isError: false,
            sourceTags: tags
        )
    }

    // MARK: Hilfen

    private func propose(_ actions: [ProposedAction], previews: [JSONValue], tags: Set<String>, origin: ToolOrigin) async throws -> ToolOutcome {
        let proposal: Proposal
        do {
            proposal = try await proposals.create(actions, origin: origin, conversationID: nil)
        } catch {
            throw ToolFailure.unavailable
        }
        return ToolOutcome(
            content: .object([
                "status": .string("confirmation_pending"),
                "proposal_id": .string(proposal.id.description),
                "preview": .object(["actions": .array(previews)]),
            ]),
            isError: false,
            sourceTags: tags,
            proposalID: proposal.id
        )
    }

    /// Ziel beim Anlegen (L34): angegebene Quelle, sonst Ziel des Bereichs, sonst der
    /// Apple-Standard. Jedes Ziel muss freigegeben sein. Ohne `list_id`/`calendar_id` und ohne Ziel
    /// des Bereichs gilt `snapshot.defaultCalendarIDs[entity]` nur, wenn es freigegeben ist, und wird
    /// als ausdrückliches Ziel geschrieben; sonst `not_allowed` (siehe `defaultTarget`).
    private func writeTarget(
        _ entity: AppleEntity,
        explicit: String?,
        area: Area?,
        snapshot: PlanningSnapshot,
        policy: ModelAccessPolicy
    ) throws -> String? {
        if let explicit {
            return try resolveSource(explicit, entity: entity, snapshot: snapshot, policy: policy)
        }
        if let areaTarget = entity == .reminder ? area?.targetListID : area?.targetCalendarID {
            guard policy.allowedCalendarIDs.contains(areaTarget) else {
                throw ToolFailure.denied("Das Ziel ist nicht freigegeben.")
            }
            return areaTarget
        }
        return try defaultTarget(entity, snapshot: snapshot, policy: policy)
    }

    /// Apple-Standardziel (L34, Nutzerentscheid O7): `snapshot.defaultCalendarIDs[entity]`. Ist es
    /// freigegeben, trägt der Vorschlag es als ausdrückliches Ziel; geprüftes und geschriebenes Ziel
    /// sind dieselben, auch wenn Apples Standard vor der Bestätigung wechselt. Unbekannt oder nicht
    /// freigegeben → `not_allowed` ohne Nennung einer Quelle; nichts wird gespeichert.
    private func defaultTarget(_ entity: AppleEntity, snapshot: PlanningSnapshot, policy: ModelAccessPolicy) throws -> String? {
        guard let defaultID = snapshot.defaultCalendarIDs[entity], policy.allowedCalendarIDs.contains(defaultID) else {
            throw ToolFailure.denied("Das Standardziel ist nicht freigegeben; bitte eine Quelle aus maat_list_sources angeben.")
        }
        return defaultID
    }

    /// Wahl zwischen dem Plan auf der freigegebenen Sicht und dem Plan des eingesetzten Dienstes.
    /// L24 (nicht freigegebene Quellen dürfen die Antwort nicht beeinflussen) und der WP-Satz
    /// «`maat_propose_move_blocks` nutzt `rescheduling.plan` und legt je Änderung der Kette eine
    /// Aktion an» gelten zugleich: Gleichen die Änderungen des Dienstes denen des freigegebenen Plans
    /// nach Eintrag, alter und neuer Zeit (Kennungen ausgenommen), sind seine Änderungen die Aktionen;
    /// sonst `nil` und der freigegebene Plan gilt. Konflikte gehen nicht in die Antwort ein und
    /// werden nicht verglichen. Reihenfolge, Titel, Ursache und Hinweise stammen immer aus dem
    /// freigegebenen Plan, vom Dienst nur die Kennung der Änderung; so erreicht nichts, was sich vom
    /// freigegebenen Plan unterscheidet, die Antwort oder den gespeicherten Vorschlag.
    static func adoptedChanges(approved: ReschedulePlan, service: ReschedulePlan) -> [ProposedMove]? {
        struct Key: Hashable {
            let item: PlanItemID
            let oldStart: Date, oldEnd: Date, newStart: Date, newEnd: Date
            init(_ change: ProposedMove) {
                item = change.item
                oldStart = change.old.start
                oldEnd = change.old.end
                newStart = change.new.start
                newEnd = change.new.end
            }
        }
        guard approved.changes.count == service.changes.count else {
            return nil
        }
        var serviceByKey: [Key: [ProposedMove]] = [:]
        for change in service.changes {
            serviceByKey[Key(change), default: []].append(change)
        }
        var adopted: [ProposedMove] = []
        for change in approved.changes {
            let key = Key(change)
            guard var candidates = serviceByKey[key], !candidates.isEmpty else {
                return nil
            }
            var merged = change
            merged.id = candidates.removeFirst().id
            serviceByKey[key] = candidates
            adopted.append(merged)
        }
        return adopted
    }

    /// Sicht auf den Stand mit nur den Einträgen und Kalendern freigegebener Quellen.
    static func approvedView(_ snapshot: PlanningSnapshot, _ policy: ModelAccessPolicy) -> PlanningSnapshot {
        let allowed = policy.allowedCalendarIDs
        var view = snapshot
        view.items = snapshot.items.filter { isApproved($0, policy) }
        view.history = snapshot.history.filter { isApproved($0, policy) }
        view.calendars = snapshot.calendars.filter { allowed.contains($0.id) }
        view.fixedCalendarIDs = snapshot.fixedCalendarIDs.intersection(allowed)
        view.areaSources = snapshot.areaSources.filter { allowed.contains($0.calendarID) }
        view.defaultCalendarIDs = snapshot.defaultCalendarIDs.filter { allowed.contains($0.value) }
        view.issues = []
        return view
    }

    private func sourceValue(_ calendarID: String, snapshot: PlanningSnapshot) -> JSONValue {
        var value: [String: JSONValue] = ["id": .string(handles.sourceHandle(calendarID))]
        if let source = snapshot.calendars.first(where: { $0.id == calendarID }) {
            value["name"] = .string(source.title)
        }
        return .object(value)
    }

    private static func area(_ text: String, in snapshot: PlanningSnapshot) throws -> Area {
        guard let uuid = UUID(uuidString: text),
              let area = snapshot.areas.first(where: { $0.id == MaatID(uuid) && $0.archivedAt == nil }) else {
            throw ToolFailure.invalid("Unbekannter Bereich.")
        }
        return area
    }

    private static func areaValue(_ area: Area) -> JSONValue {
        .object(["id": .string(area.id.description), "name": .string(area.name)])
    }

    private static func recurrence(_ input: ToolInput) throws -> TaskRecurrence {
        guard let mode = input.string("mode"),
              let frequencyName = input.string("frequency"),
              let frequency = RecurrenceRule.Frequency(rawValue: frequencyName),
              let interval = input.integer("interval") else {
            throw ToolFailure.invalidInput
        }
        guard (1...999).contains(interval) else {
            throw ToolFailure.invalid("Das Intervall muss zwischen 1 und 999 liegen.")
        }
        var weekdays: [Int]?
        if let values = input.array("weekdays") {
            let days = values.compactMap { value -> Int? in
                if case .number(let number) = value { return ToolCatalog.integer(number) }
                return nil
            }
            guard !days.isEmpty, days.allSatisfy({ (1...7).contains($0) }) else {
                throw ToolFailure.invalid("Wochentage müssen zwischen 1 und 7 liegen.")
            }
            weekdays = Array(Set(days)).sorted()
        }
        switch mode {
        case "calendar":
            return .calendar(RecurrenceRule(frequency: frequency, interval: interval, weekdays: weekdays))
        case "after_completion":
            guard weekdays == nil else {
                throw ToolFailure.invalid("Wochentage gelten nur für mode calendar.")
            }
            return .afterCompletion(RecurrenceInterval(value: interval, unit: frequency))
        default:
            throw ToolFailure.invalidInput
        }
    }

    private static func previewAction(
        _ action: ProposedAction,
        kind: String,
        target: String?,
        original: [String: JSONValue]?,
        proposed: [String: JSONValue]
    ) -> JSONValue {
        let span: JSONValue
        switch action.span {
        case .thisAndFuture?: span = .string("this_and_future")
        case .thisOccurrence?: span = .string("this")
        case nil:
            if case .updateEvent = action.payload {
                span = .string("this")
            } else {
                span = .null
            }
        }
        return .object([
            "action_id": .string(action.id.description),
            "action": .string(kind),
            "target": target.map(JSONValue.string) ?? .null,
            "original": original.map(JSONValue.object) ?? .null,
            "proposed": .object(proposed),
            "span": span,
        ])
    }
}
