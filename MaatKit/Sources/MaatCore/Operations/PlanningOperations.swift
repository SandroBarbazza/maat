import Foundation

/// Fachoperationen der Planung: die eine Schreibschicht für Oberfläche, Chat und MCP (C6).
///
/// Jede Operation läuft in derselben Reihenfolge:
/// 1. Eingabe prüfen (`invalidInput`), ohne etwas zu lesen oder zu schreiben.
/// 2. Einträge auflösen, ohne zu speichern: zuerst der Zugriff der Art (`accessDenied`), dann die
///    Referenz über `ItemRegistry.key(for:)` und ein vorhandener Datensatz über `record(for:)`.
/// 3. Höchstens ein Apple-Schreiben, nur mit den Feldern, die `.set` tragen. Scheitert es, ist im
///    Speicher nichts geschehen.
/// 4. Alle maat-Änderungen (neue Datensätze, nachgeführte Referenz, Beziehungen) in genau einem
///    `apply`. Scheitert das nach einem erfolgreichen Apple-Schreiben, meldet die Operation
///    `persistence`; Apple wird weder erneut beschrieben noch zurückgesetzt.
///
/// Operationen derselben Instanz laufen nacheinander. Die Schicht kennt keine Herkunft und keine
/// Bestätigung.
public actor PlanningOperations: PlanningWriting {
    private let apple: any AppleDataPort
    private let store: any MaatStore
    private let registry: ItemRegistry
    private let reading: any PlanningReading
    private let clock: any MaatClock
    private let ids: any IDGenerating
    private let gate = AsyncSerialGate()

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

    // MARK: PlanningWriting

    public func createTask(_ draft: TaskDraft) async throws -> PlanItemID {
        try await gate.run { try await self.performCreateTask(draft) }
    }

    public func updateTask(_ id: PlanItemID, _ patch: TaskPatch) async throws {
        try await gate.run { try await self.performUpdateTask(id, patch) }
    }

    public func setCompleted(_ id: PlanItemID, _ completed: Bool) async throws {
        try await gate.run { try await self.performSetCompleted(id, completed) }
    }

    public func createEvent(_ draft: EventPlanDraft) async throws -> PlanItemID {
        try await gate.run { try await self.performCreateEvent(draft) }
    }

    public func updateEvent(_ id: PlanItemID, _ patch: EventPatch, span: SeriesSpan) async throws {
        try await gate.run { try await self.performUpdateEvent(id, patch, span: span) }
    }

    public func delete(_ id: PlanItemID, span: SeriesSpan) async throws {
        try await gate.run { try await self.performDelete(id, span: span) }
    }

    public func saveArea(_ area: Area) async throws {
        try await gate.run { try await self.performSaveArea(area) }
    }

    public func removeArea(_ id: MaatID) async throws {
        try await gate.run { try await self.performRemoveArea(id) }
    }

    public func setSource(calendarID: String, entity: AppleEntity, areaID: MaatID, linked: Bool) async throws {
        try await gate.run {
            try await self.performSetSource(calendarID: calendarID, entity: entity, areaID: areaID, linked: linked)
        }
    }

    public func setAssignment(_ id: PlanItemID, areaID: MaatID, assigned: Bool) async throws {
        try await gate.run { try await self.performSetAssignment(id, areaID: areaID, assigned: assigned) }
    }

    public func setParent(_ child: PlanItemID, parent: PlanItemID?) async throws {
        try await gate.run { try await self.performSetParent(child, parent: parent) }
    }

    public func setBlockTask(block: PlanItemID, task: PlanItemID, linked: Bool) async throws {
        try await gate.run { try await self.performSetBlockTask(block: block, task: task, linked: linked) }
    }

    public func setWorkBlock(_ id: PlanItemID, _ isWorkBlock: Bool) async throws {
        try await gate.run { try await self.performSetWorkBlock(id, isWorkBlock) }
    }

    public func setDeadline(task: PlanItemID, deadline: PlanItemID?) async throws {
        try await gate.run { try await self.performSetDeadline(task: task, deadline: deadline) }
    }

    public func markDeadline(_ id: PlanItemID, _ isDeadline: Bool) async throws {
        try await gate.run { try await self.performMarkDeadline(id, isDeadline) }
    }

    public func setDependency(blocked: PlanItemID, prerequisite: PlanItemID, present: Bool) async throws {
        try await gate.run {
            try await self.performSetDependency(blocked: blocked, prerequisite: prerequisite, present: present)
        }
    }

    public func setEarmark(_ id: PlanItemID, day: DayKey, present: Bool) async throws {
        try await gate.run { try await self.performSetEarmark(id, day: day, present: present) }
    }

    public func setEstimate(_ id: PlanItemID, totalMinutes: Int?) async throws {
        try await gate.run { try await self.performSetEstimate(id, totalMinutes: totalMinutes) }
    }

    public func setRemaining(_ id: PlanItemID, minutes: Int) async throws {
        try await gate.run { try await self.performSetRemaining(id, minutes: minutes) }
    }

    public func startManually(_ id: PlanItemID) async throws {
        try await gate.run { try await self.performStartManually(id) }
    }

    public func setCalendarFixed(calendarID: String, _ fixed: Bool) async throws {
        try await gate.run { try await self.performSetCalendarFixed(calendarID: calendarID, fixed) }
    }

    // MARK: Aufgaben

    private func performCreateTask(_ draft: TaskDraft) async throws -> PlanItemID {
        try OperationValidation.requireText(draft.title, "Der Titel")
        if let minutes = draft.estimateMinutes {
            try OperationValidation.requireNonNegative(minutes, "Die Schätzung")
        }
        if let recurrence = draft.recurrence {
            try OperationValidation.validate(recurrence)
        }

        try await requireAccess(.reminder)
        let area = try await requiredArea(draft.areaID)
        var parent: OperationTarget?
        if let parentID = draft.parent {
            parent = try await resolve(parentID, expecting: .reminder)
        }
        var deadline: OperationTarget?
        if let deadlineID = draft.deadline {
            deadline = try await resolve(deadlineID)
        }

        let reminder = try await apple.createReminder(ReminderDraft(
            calendarID: draft.listID ?? area?.targetListID,
            title: draft.title,
            due: draft.due,
            priority: draft.priority,
            notes: draft.notes,
            recurrence: OperationValidation.nativeRule(draft.recurrence)
        ))

        let recordID = ids.next()
        try await afterAppleWrite {
            let now = self.clock.now()
            let entry = AppleEntry.reminder(reminder)
            var changes = OperationChangeSet()
            changes.track(new: ItemRecord(
                id: recordID,
                ref: reminder.key,
                state: .linked,
                lastKnown: entry.fingerprint,
                isWorkBlock: false,
                isDeadline: draft.isDeadline,
                createdAt: now
            ), identity: entry.identity)
            if let parent {
                let parentID = try await self.prepareRecord(parent, in: &changes)
                changes.modify(recordID) { $0.parentID = parentID }
            }
            if let deadline {
                let deadlineID = try await self.prepareRecord(deadline, in: &changes)
                try await self.link(task: recordID, toDeadline: deadlineID, in: &changes)
            }
            if let area {
                changes.upsert(AreaAssignment(id: self.ids.next(), areaID: area.id, itemID: recordID))
            }
            if let earmark = draft.earmark {
                changes.upsert(Earmark(id: self.ids.next(), itemID: recordID, day: earmark))
            }
            if let minutes = draft.estimateMinutes {
                changes.upsert(Estimate(id: self.ids.next(), itemID: recordID, totalMinutes: minutes))
            }
            if let recurrence = draft.recurrence {
                try await self.setSeries(recurrence, item: recordID, due: reminder.due, in: &changes)
            }
            try await self.commit(changes)
        }
        return .record(recordID)
    }

    private func performUpdateTask(_ id: PlanItemID, _ patch: TaskPatch) async throws {
        if case .set(let title) = patch.title {
            try OperationValidation.requireText(title, "Der Titel")
        }
        if case .set(let recurrence?) = patch.recurrence {
            try OperationValidation.validate(recurrence)
        }

        let target = try await resolve(id, expecting: .reminder)

        var applePatch = ReminderPatch()
        applePatch.title = patch.title
        applePatch.due = patch.due
        applePatch.priority = patch.priority
        applePatch.notes = patch.notes
        applePatch.calendarID = patch.listID
        if case .set(let recurrence) = patch.recurrence {
            applePatch.recurrence = .set(OperationValidation.nativeRule(recurrence))
        }
        guard applePatch != ReminderPatch() else { return }

        let reminder = try await apple.updateReminder(target.key, patch: applePatch)
        let written = target.written(.reminder(reminder))

        try await afterAppleWrite {
            // Ohne maat-Feld entsteht für einen gewöhnlichen Apple-Eintrag kein Datensatz (L11).
            var needsRecord = target.record != nil
            if case .set(.some) = patch.recurrence { needsRecord = true }
            guard needsRecord else { return }

            var changes = OperationChangeSet()
            let recordID = try await self.prepareRecord(written, in: &changes)
            Self.relink(recordID, to: written, in: &changes)
            if case .set(let recurrence) = patch.recurrence {
                try await self.setSeries(recurrence, item: recordID, due: reminder.due, in: &changes)
            } else if case .set = patch.due {
                try await self.followDue(item: recordID, due: reminder.due, in: &changes)
            }
            try await self.commit(changes)
        }
    }

    private func performSetCompleted(_ id: PlanItemID, _ completed: Bool) async throws {
        let target = try await resolve(id, expecting: .reminder)

        var applePatch = ReminderPatch()
        applePatch.isCompleted = .set(completed)
        let reminder = try await apple.updateReminder(target.key, patch: applePatch)
        let written = target.written(.reminder(reminder))

        try await afterAppleWrite {
            guard target.record != nil else { return }
            let now = self.clock.now()
            var changes = OperationChangeSet()
            let recordID = try await self.prepareRecord(written, in: &changes)
            Self.relink(recordID, to: written, in: &changes)

            // Erste erledigte Unteraufgabe: die Elternaufgabe gilt als begonnen (L14). Sie selbst
            // wird nie mit erledigt.
            if completed,
               let parentID = changes.item(recordID)?.parentID, parentID != recordID,
               let parent = try await self.store.get(ItemRecord.self, id: parentID),
               !Self.isDeleted(parent), parent.startedAt == nil {
                changes.track(existing: parent, identity: nil)
                changes.modify(parentID) { $0.startedAt = now }
            }
            try await self.commit(changes)
        }
    }

    // MARK: Termine

    private func performCreateEvent(_ draft: EventPlanDraft) async throws -> PlanItemID {
        try OperationValidation.requireText(draft.title, "Der Titel")
        try OperationValidation.requireInterval(start: draft.start, end: draft.end)
        if let rule = draft.recurrence {
            try OperationValidation.validate(rule)
        }

        try await requireAccess(.event)
        let area = try await requiredArea(draft.areaID)
        var tasks: [OperationTarget] = []
        for taskID in draft.tasks {
            let task = try await resolve(taskID, expecting: .reminder)
            if !tasks.contains(where: { $0.isSameEntry(as: task) }) {
                tasks.append(task)
            }
        }

        let event = try await apple.createEvent(EventDraft(
            calendarID: draft.calendarID ?? area?.targetCalendarID,
            title: draft.title,
            start: draft.start,
            end: draft.end,
            isAllDay: draft.isAllDay,
            location: draft.location,
            notes: draft.notes,
            recurrence: draft.recurrence
        ))

        // Ein Datensatz nur, wenn maat-Daten anfallen; sonst bleibt es ein gewöhnlicher Eintrag.
        guard area != nil || draft.isWorkBlock || !tasks.isEmpty else {
            return .apple(event.key)
        }

        let recordID = ids.next()
        try await afterAppleWrite {
            let entry = AppleEntry.event(event)
            var changes = OperationChangeSet()
            changes.track(new: ItemRecord(
                id: recordID,
                ref: event.key,
                state: .linked,
                lastKnown: entry.fingerprint,
                isWorkBlock: draft.isWorkBlock || !tasks.isEmpty,
                isDeadline: false,
                createdAt: self.clock.now()
            ), identity: entry.identity)
            if let area {
                changes.upsert(AreaAssignment(id: self.ids.next(), areaID: area.id, itemID: recordID))
            }
            for (index, task) in tasks.enumerated() {
                let taskID = try await self.prepareRecord(task, in: &changes)
                changes.upsert(BlockTask(id: self.ids.next(), blockItemID: recordID, taskItemID: taskID, sortIndex: index))
            }
            try await self.commit(changes)
        }
        return .record(recordID)
    }

    private func performUpdateEvent(_ id: PlanItemID, _ patch: EventPatch, span: SeriesSpan) async throws {
        if case .set(let title) = patch.title {
            try OperationValidation.requireText(title, "Der Titel")
        }
        if case .set(let rule?) = patch.recurrence {
            try OperationValidation.validate(rule)
        }

        let target = try await resolve(id, expecting: .event)
        guard patch != EventPatch() else { return }
        if case .event(let current) = target.entry {
            var start = current.start
            var end = current.end
            var timesChange = false
            if case .set(let value) = patch.start {
                start = value
                timesChange = true
            }
            if case .set(let value) = patch.end {
                end = value
                timesChange = true
            }
            if timesChange {
                try OperationValidation.requireInterval(start: start, end: end)
            }
        }

        let event = try await apple.updateEvent(target.key, patch: patch, span: span)
        let written = target.written(.event(event))

        try await afterAppleWrite {
            // Nur der Datensatz des bearbeiteten Vorkommens folgt der neuen Referenz (L19).
            guard target.record != nil else { return }
            var changes = OperationChangeSet()
            let recordID = try await self.prepareRecord(written, in: &changes)
            Self.relink(recordID, to: written, in: &changes)
            try await self.commit(changes)
        }
    }

    private func performDelete(_ id: PlanItemID, span: SeriesSpan) async throws {
        let target = try await resolve(id)
        switch target.entity {
        case .event:
            try await apple.deleteEvent(target.key, span: span)
        case .reminder:
            try await apple.deleteReminder(target.key)
        }

        try await afterAppleWrite {
            // Zuordnungen, Beziehungen und Zeitbuchungen bleiben für den Verlauf (L21).
            guard target.record != nil else { return }
            let now = self.clock.now()
            var changes = OperationChangeSet()
            let recordID = try await self.prepareRecord(target, in: &changes)
            changes.modify(recordID) { record in
                record.ref = target.key
                record.lastKnown = target.entry.fingerprint
                record.state = .deleted(at: now)
            }
            try await self.commit(changes)
        }
    }

    // MARK: Bereiche

    private func performSaveArea(_ area: Area) async throws {
        try OperationValidation.requireText(area.name, "Der Name")
        var changes = OperationChangeSet()
        changes.upsert(area)
        try await commit(changes)
    }

    private func performRemoveArea(_ id: MaatID) async throws {
        guard try await store.get(Area.self, id: id) != nil else {
            throw MaatError.notFound("Bereich \(id)")
        }
        var changes = OperationChangeSet()
        changes.delete(.area, id)
        for source in try await store.all(AreaSource.self) where source.areaID == id {
            changes.delete(.areaSource, source.id)
        }
        for assignment in try await store.all(AreaAssignment.self) where assignment.areaID == id {
            changes.delete(.areaAssignment, assignment.id)
        }
        try await commit(changes)
    }

    private func performSetSource(calendarID: String, entity: AppleEntity, areaID: MaatID, linked: Bool) async throws {
        try OperationValidation.requireText(calendarID, "Der Kalender")
        let matching = try await store.all(AreaSource.self).filter {
            $0.areaID == areaID && $0.calendarID == calendarID && $0.entity == entity
        }
        var changes = OperationChangeSet()
        if linked {
            _ = try await requiredArea(areaID)
            guard matching.isEmpty else { return }
            changes.upsert(AreaSource(id: ids.next(), areaID: areaID, calendarID: calendarID, entity: entity))
        } else {
            for source in matching {
                changes.delete(.areaSource, source.id)
            }
        }
        try await commit(changes)
    }

    private func performSetAssignment(_ id: PlanItemID, areaID: MaatID, assigned: Bool) async throws {
        if assigned {
            _ = try await requiredArea(areaID)
        }
        let target = try await resolve(id)
        var changes = OperationChangeSet()
        if assigned {
            let recordID = try await prepareRecord(target, in: &changes)
            let exists = try await store.all(AreaAssignment.self).contains {
                $0.itemID == recordID && $0.areaID == areaID
            }
            if !exists {
                changes.upsert(AreaAssignment(id: ids.next(), areaID: areaID, itemID: recordID))
            }
        } else {
            guard let recordID = target.record?.id else { return }
            for assignment in try await store.all(AreaAssignment.self)
            where assignment.itemID == recordID && assignment.areaID == areaID {
                changes.delete(.areaAssignment, assignment.id)
            }
        }
        try await commit(changes)
    }

    // MARK: Beziehungen

    private func performSetParent(_ child: PlanItemID, parent: PlanItemID?) async throws {
        let childTarget = try await resolve(child, expecting: .reminder)
        var changes = OperationChangeSet()

        guard let parent else {
            guard childTarget.record?.parentID != nil else { return }
            let childID = try await prepareRecord(childTarget, in: &changes)
            changes.modify(childID) { $0.parentID = nil }
            try await commit(changes)
            return
        }

        let parentTarget = try await resolve(parent, expecting: .reminder)
        guard !childTarget.isSameEntry(as: parentTarget) else {
            throw MaatError.invalidInput("Eine Aufgabe kann nicht ihre eigene Elternaufgabe sein.")
        }
        let childID = try await prepareRecord(childTarget, in: &changes)
        let parentID = try await prepareRecord(parentTarget, in: &changes)
        var parents: [MaatID: MaatID] = [:]
        for record in try await store.all(ItemRecord.self) {
            parents[record.id] = record.parentID
        }
        guard !RelationGraph.parentCycle(child: childID, parent: parentID, parents: parents) else {
            throw MaatError.invalidInput("Die Hierarchie darf keinen Kreis bilden.")
        }
        changes.modify(childID) { $0.parentID = parentID }
        try await commit(changes)
    }

    private func performSetBlockTask(block: PlanItemID, task: PlanItemID, linked: Bool) async throws {
        let blockTarget = try await resolve(block, expecting: .event)
        let taskTarget = try await resolve(task, expecting: .reminder)
        var changes = OperationChangeSet()

        if linked {
            let blockID = try await prepareRecord(blockTarget, in: &changes)
            let taskID = try await prepareRecord(taskTarget, in: &changes)
            let links = try await store.all(BlockTask.self).filter { $0.blockItemID == blockID }
            guard !links.contains(where: { $0.taskItemID == taskID }) else { return }
            let sortIndex = (links.map(\.sortIndex).max() ?? -1) + 1
            changes.upsert(BlockTask(id: ids.next(), blockItemID: blockID, taskItemID: taskID, sortIndex: sortIndex))
            changes.modify(blockID) { $0.isWorkBlock = true }
        } else {
            // `isWorkBlock` bleibt; nur `setWorkBlock(false)` hebt es auf.
            guard let blockID = blockTarget.record?.id, let taskID = taskTarget.record?.id else { return }
            for link in try await store.all(BlockTask.self)
            where link.blockItemID == blockID && link.taskItemID == taskID {
                changes.delete(.blockTask, link.id)
            }
        }
        try await commit(changes)
    }

    private func performSetWorkBlock(_ id: PlanItemID, _ isWorkBlock: Bool) async throws {
        let target = try await resolve(id, expecting: .event)
        guard isWorkBlock || target.record?.isWorkBlock == true else { return }
        var changes = OperationChangeSet()
        let recordID = try await prepareRecord(target, in: &changes)
        changes.modify(recordID) { $0.isWorkBlock = isWorkBlock }
        try await commit(changes)
    }

    private func performSetDeadline(task: PlanItemID, deadline: PlanItemID?) async throws {
        let taskTarget = try await resolve(task, expecting: .reminder)
        var changes = OperationChangeSet()

        guard let deadline else {
            guard let taskID = taskTarget.record?.id else { return }
            for link in try await store.all(DeadlineLink.self) where link.taskItemID == taskID {
                changes.delete(.deadlineLink, link.id)
            }
            try await commit(changes)
            return
        }

        // Frist ist ein bestehender Eintrag (Erinnerung oder Termin); es entsteht kein neuer (L13).
        let deadlineTarget = try await resolve(deadline)
        guard !taskTarget.isSameEntry(as: deadlineTarget) else {
            throw MaatError.invalidInput("Eine Aufgabe kann nicht ihre eigene Frist sein.")
        }
        let taskID = try await prepareRecord(taskTarget, in: &changes)
        let deadlineID = try await prepareRecord(deadlineTarget, in: &changes)
        guard taskID != deadlineID else {
            throw MaatError.invalidInput("Eine Aufgabe kann nicht ihre eigene Frist sein.")
        }
        try await link(task: taskID, toDeadline: deadlineID, in: &changes)
        try await commit(changes)
    }

    private func performMarkDeadline(_ id: PlanItemID, _ isDeadline: Bool) async throws {
        let target = try await resolve(id)
        guard isDeadline || target.record?.isDeadline == true else { return }
        var changes = OperationChangeSet()
        let recordID = try await prepareRecord(target, in: &changes)
        changes.modify(recordID) { $0.isDeadline = isDeadline }
        try await commit(changes)
    }

    private func performSetDependency(blocked: PlanItemID, prerequisite: PlanItemID, present: Bool) async throws {
        let blockedTarget = try await resolve(blocked, expecting: .reminder)
        let prerequisiteTarget = try await resolve(prerequisite, expecting: .reminder)
        guard !blockedTarget.isSameEntry(as: prerequisiteTarget) else {
            throw MaatError.invalidInput("Eine Aufgabe kann nicht von sich selbst abhängen.")
        }
        var changes = OperationChangeSet()

        guard present else {
            guard let blockedID = blockedTarget.record?.id, let prerequisiteID = prerequisiteTarget.record?.id else { return }
            for dependency in try await store.all(Dependency.self)
            where dependency.blockedItemID == blockedID && dependency.prerequisiteItemID == prerequisiteID {
                changes.delete(.dependency, dependency.id)
            }
            try await commit(changes)
            return
        }

        let blockedID = try await prepareRecord(blockedTarget, in: &changes)
        let prerequisiteID = try await prepareRecord(prerequisiteTarget, in: &changes)
        let dependencies = try await store.all(Dependency.self)
        guard !dependencies.contains(where: {
            $0.blockedItemID == blockedID && $0.prerequisiteItemID == prerequisiteID
        }) else { return }
        guard !RelationGraph.dependencyCycle(blocked: blockedID, prerequisite: prerequisiteID, dependencies: dependencies) else {
            throw MaatError.invalidInput("Abhängigkeiten dürfen keinen Kreis bilden.")
        }
        changes.upsert(Dependency(id: ids.next(), blockedItemID: blockedID, prerequisiteItemID: prerequisiteID))
        try await commit(changes)
    }

    private func performSetEarmark(_ id: PlanItemID, day: DayKey, present: Bool) async throws {
        let target = try await resolve(id)
        var changes = OperationChangeSet()
        if present {
            let recordID = try await prepareRecord(target, in: &changes)
            let exists = try await store.all(Earmark.self).contains { $0.itemID == recordID && $0.day == day }
            if !exists {
                changes.upsert(Earmark(id: ids.next(), itemID: recordID, day: day))
            }
        } else {
            guard let recordID = target.record?.id else { return }
            for earmark in try await store.all(Earmark.self) where earmark.itemID == recordID && earmark.day == day {
                changes.delete(.earmark, earmark.id)
            }
        }
        try await commit(changes)
    }

    // MARK: Aufwand und Status

    private func performSetEstimate(_ id: PlanItemID, totalMinutes: Int?) async throws {
        if let totalMinutes {
            try OperationValidation.requireNonNegative(totalMinutes, "Die Schätzung")
        }
        let target = try await resolve(id)
        var changes = OperationChangeSet()
        if let totalMinutes {
            let recordID = try await prepareRecord(target, in: &changes)
            try await setEstimate(totalMinutes, item: recordID, in: &changes)
        } else {
            guard let recordID = target.record?.id else { return }
            for estimate in try await store.all(Estimate.self) where estimate.itemID == recordID {
                changes.delete(.estimate, estimate.id)
            }
        }
        try await commit(changes)
    }

    private func performSetRemaining(_ id: PlanItemID, minutes: Int) async throws {
        try OperationValidation.requireNonNegative(minutes, "Der Rest")
        let target = try await resolve(id)
        var changes = OperationChangeSet()
        let recordID = try await prepareRecord(target, in: &changes)
        let events = try await store.all(SessionEvent.self).sorted { lhs, rhs in
            if lhs.at != rhs.at { return lhs.at < rhs.at }
            return lhs.id.description < rhs.id.description
        }
        let booked = TimeLedger.bookedSeconds(byTask: events, now: clock.now())[recordID] ?? 0
        let total = EstimateMath.total(bookedSeconds: booked, remainingMinutes: minutes)
        try await setEstimate(total, item: recordID, in: &changes)
        try await commit(changes)
    }

    private func performStartManually(_ id: PlanItemID) async throws {
        let target = try await resolve(id, expecting: .reminder)
        guard target.record?.startedAt == nil else { return }
        let now = clock.now()
        var changes = OperationChangeSet()
        let recordID = try await prepareRecord(target, in: &changes)
        changes.modify(recordID) { record in
            if record.startedAt == nil {
                record.startedAt = now
            }
        }
        try await commit(changes)
    }

    private func performSetCalendarFixed(calendarID: String, _ fixed: Bool) async throws {
        try OperationValidation.requireText(calendarID, "Der Kalender")
        let settings = try await store.all(CalendarSetting.self).filter { $0.calendarID == calendarID }
        var changes = OperationChangeSet()
        if settings.isEmpty {
            changes.upsert(CalendarSetting(id: ids.next(), calendarID: calendarID, isFixed: fixed))
        } else {
            for var setting in settings where setting.isFixed != fixed {
                setting.isFixed = fixed
                changes.upsert(setting)
            }
        }
        try await commit(changes)
    }

    // MARK: Gemeinsame Schritte

    /// Ohne Vollzugriff auf die Art: `accessDenied` (nie das `unavailable` der Registry).
    private func requireAccess(_ entity: AppleEntity) async throws {
        guard await apple.accessState(for: entity) == .fullAccess else {
            throw MaatError.accessDenied(entity)
        }
    }

    /// Löst einen Eintrag auf, ohne etwas zu speichern. Gelöschte oder unbekannte Datensätze:
    /// `notFound`; sonst die Fehler der Registry (`ambiguous`, `unavailable`, `notFound`).
    private func resolve(_ id: PlanItemID, expecting expected: AppleEntity? = nil) async throws -> OperationTarget {
        let target: OperationTarget
        switch id {
        case .record(let recordID):
            guard let record = try await store.get(ItemRecord.self, id: recordID) else {
                throw MaatError.notFound("Datensatz \(recordID)")
            }
            guard !Self.isDeleted(record) else {
                throw MaatError.notFound("Datensatz \(recordID) ist gelöscht")
            }
            try await requireAccess(record.ref.entity)
            let key = try await registry.key(for: id)
            target = OperationTarget(key: key, entry: try await entry(at: key), record: record)
        case .apple(let key):
            try await requireAccess(key.entity)
            let resolved = try await registry.key(for: id)
            let entry = try await entry(at: resolved)
            target = OperationTarget(key: resolved, entry: entry, record: try await registry.record(for: resolved))
        }
        if let expected, target.entity != expected {
            let what = expected == .event ? "ein Termin" : "eine Erinnerung"
            throw MaatError.invalidInput("Der Eintrag muss \(what) sein.")
        }
        return target
    }

    private func entry(at key: AppleItemKey) async throws -> AppleEntry {
        guard let entry = try await lookupEntry(key, apple: apple), entry.entity == key.entity else {
            throw MaatError.notFound("Apple-Eintrag \(key.localID)")
        }
        return entry
    }

    private func requiredArea(_ id: MaatID?) async throws -> Area? {
        guard let id else { return nil }
        guard let area = try await store.get(Area.self, id: id) else {
            throw MaatError.notFound("Bereich \(id)")
        }
        return area
    }

    /// Nimmt den Datensatz eines Eintrags in die Änderungen auf und liefert seine ID: vorhandene
    /// Datensätze frisch gelesen, sonst ein neuer, der erst mit dem `apply` der Operation entsteht
    /// (statt `ensureRecord`, das selbst schreiben würde).
    private func prepareRecord(_ target: OperationTarget, in changes: inout OperationChangeSet) async throws -> MaatID {
        if let known = target.record {
            if changes.item(known.id) == nil {
                let fresh = try await store.get(ItemRecord.self, id: known.id) ?? known
                changes.track(existing: fresh, identity: target.identity)
            }
            return known.id
        }
        if let id = changes.itemID(for: target.identity) {
            return id
        }
        if let existing = try await registry.record(for: target.key) {
            changes.track(existing: existing, identity: target.identity)
            return existing.id
        }
        let record = ItemRecord(
            id: ids.next(),
            ref: target.key,
            state: .linked,
            lastKnown: target.entry.fingerprint,
            isWorkBlock: false,
            isDeadline: false,
            createdAt: clock.now()
        )
        changes.track(new: record, identity: target.identity)
        return record.id
    }

    /// Referenz und letzter Stand aus der Antwort des Ports.
    private static func relink(_ id: MaatID, to target: OperationTarget, in changes: inout OperationChangeSet) {
        changes.modify(id) { record in
            record.ref = target.key
            record.lastKnown = target.entry.fingerprint
            record.state = .linked
        }
    }

    /// Genau ein `DeadlineLink` je Aufgabe; der Fristeintrag trägt das Kennzeichen.
    private func link(task taskID: MaatID, toDeadline deadlineID: MaatID, in changes: inout OperationChangeSet) async throws {
        let links = try await store.all(DeadlineLink.self).filter { $0.taskItemID == taskID }
        for link in links where link.deadlineItemID != deadlineID {
            changes.delete(.deadlineLink, link.id)
        }
        if !links.contains(where: { $0.deadlineItemID == deadlineID }) {
            changes.upsert(DeadlineLink(id: ids.next(), deadlineItemID: deadlineID, taskItemID: taskID))
        }
        changes.modify(deadlineID) { $0.isDeadline = true }
    }

    /// Setzt oder entfernt die `RecurringSeries` eines Datensatzes (Pflege in WP_0011).
    private func setSeries(
        _ recurrence: TaskRecurrence?,
        item id: MaatID,
        due: DueDate?,
        in changes: inout OperationChangeSet
    ) async throws {
        let existing: RecurringSeries?
        if let seriesID = changes.item(id)?.seriesID {
            existing = try await store.get(RecurringSeries.self, id: seriesID)
        } else {
            existing = nil
        }
        guard let recurrence else {
            if let existing {
                changes.delete(.series, existing.id)
            }
            changes.modify(id) { $0.seriesID = nil }
            return
        }
        var series = existing ?? RecurringSeries(id: ids.next(), recurrence: recurrence)
        if case .calendar = recurrence {
            // Eine native Serie hat keine ausstehende Folgeerinnerung aus maat.
            series.pendingFollowUp = nil
        }
        series.recurrence = recurrence
        series.currentItemID = id
        series.currentDue = due
        changes.upsert(series)
        let seriesID = series.id
        changes.modify(id) { $0.seriesID = seriesID }
    }

    /// Neue Fälligkeit des aktuellen Vorkommens auch in der Serie.
    private func followDue(item id: MaatID, due: DueDate?, in changes: inout OperationChangeSet) async throws {
        guard let seriesID = changes.item(id)?.seriesID,
              var series = try await store.get(RecurringSeries.self, id: seriesID),
              series.currentItemID == id, series.currentDue != due
        else { return }
        series.currentDue = due
        changes.upsert(series)
    }

    private func setEstimate(_ minutes: Int, item id: MaatID, in changes: inout OperationChangeSet) async throws {
        let estimates = try await store.all(Estimate.self).filter { $0.itemID == id }
        guard var first = estimates.first else {
            changes.upsert(Estimate(id: ids.next(), itemID: id, totalMinutes: minutes))
            return
        }
        if first.totalMinutes != minutes {
            first.totalMinutes = minutes
            changes.upsert(first)
        }
        for extra in estimates.dropFirst() {
            changes.delete(.estimate, extra.id)
        }
    }

    /// Schreibt alle Änderungen in genau einem `apply`; ohne Änderung kein Aufruf.
    private func commit(_ changes: OperationChangeSet) async throws {
        let list = changes.changes
        guard !list.isEmpty else { return }
        do {
            try await store.apply(list)
        } catch let error as MaatError {
            throw error
        } catch {
            throw MaatError.persistence("Die maat-Daten konnten nicht gespeichert werden.")
        }
    }

    /// Nach erfolgreichem Apple-Schreiben: jeder Fehler wird `persistence`; kein zweites
    /// Apple-Schreiben, kein Rückbau. Der Eintrag bleibt ein gewöhnlicher Apple-Eintrag.
    private func afterAppleWrite(_ body: () async throws -> Void) async throws {
        do {
            try await body()
        } catch MaatError.persistence(let message) {
            throw MaatError.persistence(message)
        } catch {
            throw MaatError.persistence("Apple-Eintrag gespeichert, die maat-Daten dazu nicht.")
        }
    }

    private static func isDeleted(_ record: ItemRecord) -> Bool {
        if case .deleted = record.state { return true }
        return false
    }
}
