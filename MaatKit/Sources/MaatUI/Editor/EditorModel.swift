import Foundation
@_spi(UserInterface) import MaatCore
import Observation

/// Editor für Aufgaben und Termine: Anlegen, Bearbeiten und Vorschläge (S3, S6–S9, S13, S19).
///
/// Sicherheitseigenschaften liegen im Modell, nicht in der Ansicht:
/// - Vor `save()` wird nie geschrieben oder bestätigt; `load()` liest nur.
/// - Ein laufendes `save()` sperrt jeden weiteren Schreibaufruf; nach erfolgreichem Anlegen,
///   Bestätigen oder Löschen sendet das Modell nichts mehr.
/// - Beim Bearbeiten trägt der Patch nur Felder, deren Wert vom geladenen Stand abweicht.
/// - Ein Vorschlag wird nur mit dem Prüfzeichen der gezeigten Vorschau und nur für die eine
///   Aktion bestätigt; eine veraltete Vorschau wird nie still bestätigt.
/// - Nach einem gescheiterten Speichern zeigen die Felder den Stand eines frischen Snapshots.
/// - Das Modell erfindet keine Zeiten: Beginn und Ende stammen nur aus dem Ausgangswert, dem
///   Eintrag, dem Vorschlag oder der Eingabe.
@MainActor @Observable public final class EditorModel {
    public private(set) var kind: EditorKind
    public private(set) var mode: EditorMode
    public private(set) var isLoaded: Bool
    public private(set) var isReadOnly: Bool
    /// «Vorschlag aus dem Chat», «via MCP · <Client>».
    public private(set) var originLabel: String?
    /// Bei Änderungsvorschlägen: ursprüngliche Werte.
    public private(set) var original: ItemValues?
    /// Gesetzt, wenn sich der Eintrag seit der Vorschau geändert hat.
    public private(set) var staleNotice: String?

    // Gemeinsame Felder
    public var title: String
    public var notes: String
    /// Liste bzw. Kalender; nil = Vorgabe.
    public var targetID: String?
    /// Beschreibbare Ziele der Art.
    public private(set) var targets: [AppleCalendar]
    public var areaIDs: Set<MaatID>
    public private(set) var areas: [Area]

    // Aufgabe
    public var due: DueDate?
    public var priority: Int
    public var earmark: DayKey?
    public var estimateMinutes: Int?
    public var isDeadline: Bool
    public var recurrence: RecurrenceChoice
    public var parent: PlanItemID?
    public var deadline: PlanItemID?
    public var prerequisites: [PlanItemID]
    public private(set) var subtasks: [PlanItem]

    // Termin
    public var start: Date?
    public var end: Date?
    public var isAllDay: Bool
    public var location: String
    public var isWorkBlock: Bool
    public var checklist: [PlanItemID]
    public private(set) var isSeriesInstance: Bool
    /// Vorgabe `.thisOccurrence` (L19).
    public var span: SeriesSpan

    // Auswahl für Verknüpfungen
    /// Offene Aufgaben.
    public private(set) var taskCandidates: [PlanItem]
    /// Fristeinträge und Kalendertermine.
    public private(set) var deadlineCandidates: [PlanItem]

    // Zustand
    public private(set) var errorMessage: String?

    /// Läuft ein Schreib- oder Bestätigungsaufruf, sperrt das Modell jeden weiteren.
    private(set) var isSaving: Bool
    /// Gesetzt nach erfolgreichem Anlegen, Bestätigen, Verwerfen oder Löschen: danach wird
    /// nichts mehr gesendet.
    private(set) var isFinished: Bool

    /// Geladener Stand (Bearbeiten) bzw. vorgeschlagener Stand (Vorschlag); Vergleichsbasis.
    private var baseline: EditorValues
    private var loadedItem: PlanItem?
    private var loadedRecurrence: TaskRecurrence?
    private var calendars: [AppleCalendar]
    private var allAreas: [Area]
    private var itemTitles: [PlanItemID: String]
    private var proposedPayload: ActionPayload?
    private var reviewToken: String?

    @ObservationIgnored private let request: EditorRequest
    @ObservationIgnored private let environment: AppEnvironment
    @ObservationIgnored private let navigation: NavigationModel
    @ObservationIgnored private var hasStartedLoading: Bool

    public init(request: EditorRequest, environment: AppEnvironment, navigation: NavigationModel) {
        self.request = request
        self.environment = environment
        self.navigation = navigation
        self.hasStartedLoading = false

        switch request {
        case .newTask:
            self.kind = .task
            self.mode = .create
        case .newEvent:
            self.kind = .event
            self.mode = .create
        case .edit:
            self.kind = .task
            self.mode = .edit
        case .proposal:
            self.kind = .task
            self.mode = .proposal(.mcp(clientName: ""))
        }
        self.isLoaded = false
        self.isReadOnly = false
        self.originLabel = nil
        self.original = nil
        self.staleNotice = nil

        let empty = EditorValues.empty
        self.title = empty.title
        self.notes = empty.notes
        self.targetID = empty.targetID
        self.targets = []
        self.areaIDs = empty.areaIDs
        self.areas = []
        self.due = empty.due
        self.priority = empty.priority
        self.earmark = empty.earmark
        self.estimateMinutes = empty.estimateMinutes
        self.isDeadline = empty.isDeadline
        self.recurrence = empty.recurrence
        self.parent = empty.parent
        self.deadline = empty.deadline
        self.prerequisites = empty.prerequisites
        self.subtasks = []
        self.start = empty.start
        self.end = empty.end
        self.isAllDay = empty.isAllDay
        self.location = empty.location
        self.isWorkBlock = empty.isWorkBlock
        self.checklist = empty.checklist
        self.isSeriesInstance = false
        self.span = empty.span
        self.taskCandidates = []
        self.deadlineCandidates = []
        self.errorMessage = nil
        self.isSaving = false
        self.isFinished = false
        self.baseline = empty
        self.loadedItem = nil
        self.loadedRecurrence = nil
        self.calendars = []
        self.allAreas = []
        self.itemTitles = [:]
        self.proposedPayload = nil
        self.reviewToken = nil
    }

    // MARK: Abgeleitete Werte

    /// Ziel des ersten gewählten Bereichs, sonst der Apple-Standard (L34).
    public var defaultTargetTitle: String {
        let fallback = kind == .task ? EditorText.defaultList : EditorText.defaultCalendar
        guard let areaID = primaryArea(of: areaIDs),
              let area = allAreas.first(where: { $0.id == areaID }),
              let target = kind == .task ? area.targetListID : area.targetCalendarID,
              let calendar = calendars.first(where: { $0.id == target }) else {
            return fallback
        }
        return calendar.title
    }

    /// Grund, warum nicht gespeichert werden kann; nil, wenn die Eingabe gültig ist.
    public var validationMessage: String? {
        guard isLoaded else {
            return nil
        }
        let current = currentValues
        if !isReadOnly {
            if Self.trimmed(current.title).isEmpty {
                return EditorText.missingTitle
            }
            if kind == .event {
                guard let start = current.start, let end = current.end else {
                    return EditorText.missingTimes
                }
                if end < start {
                    return EditorText.endBeforeStart
                }
            }
            if kind == .task, current.recurrence.mode != .none, recurrenceNeedsCheck(current) {
                if current.due == nil {
                    return EditorText.recurrenceNeedsDue
                }
                if current.recurrence.interval < 1 {
                    return EditorText.invalidInterval
                }
            }
        }
        if let minutes = current.estimateMinutes, minutes < 0 {
            return EditorText.negativeEstimate
        }
        if case .proposal = request {
            if current.areaIDs.count > 1 {
                return EditorText.proposalSingleArea
            }
            if hasUnsupportedProposalChange(current) {
                return EditorText.proposalUnsupported
            }
        }
        return nil
    }

    public var canSave: Bool {
        guard isLoaded, !isSaving, !isFinished, validationMessage == nil else {
            return false
        }
        switch request {
        case .newTask, .newEvent:
            return true
        case .edit:
            return loadedItem != nil
        case .proposal:
            return proposedPayload != nil && reviewToken != nil
        }
    }

    // MARK: Laden

    /// Liest den Stand einmal je Modell; im Vorschlagsmodus dazu die Vorschau. Schreibt nie.
    public func load() async {
        guard !hasStartedLoading else {
            return
        }
        hasStartedLoading = true
        switch request {
        case .newTask(let seed):
            let snapshot = await environment.reading.snapshot()
            var values = EditorValues.empty
            values.areaIDs = seed.areaID.map { [$0] } ?? []
            values.parent = seed.parent
            values.due = seed.due
            values.earmark = seed.earmark
            apply(values)
            baseline = values
            applyLists(snapshot, excluding: nil)
        case .newEvent(let seed):
            let snapshot = await environment.reading.snapshot()
            var values = EditorValues.empty
            values.start = seed.start
            values.end = seed.end
            values.areaIDs = seed.areaID.map { [$0] } ?? []
            values.isWorkBlock = seed.isWorkBlock
            values.checklist = seed.tasks
            apply(values)
            baseline = values
            applyLists(snapshot, excluding: nil)
        case .edit(let id):
            let snapshot = await environment.reading.snapshot()
            loadItem(id, from: snapshot)
        case .proposal(let proposalID, let actionID):
            await loadProposal(proposalID: proposalID, actionID: actionID)
        }
        isLoaded = true
    }

    private func loadItem(_ id: PlanItemID, from snapshot: PlanningSnapshot) {
        guard let item = snapshot.items.first(where: { $0.id == id }) else {
            loadedItem = nil
            applyLists(snapshot, excluding: id)
            errorMessage = EditorText.notFound
            return
        }
        loadedItem = item
        kind = item.entity == .event ? .event : .task
        isReadOnly = item.isReadOnly
        isSeriesInstance = Self.isSeriesInstance(item)
        let values = itemValues(item)
        loadedRecurrence = Self.taskRecurrence(of: item)
        apply(values)
        baseline = values
        applyLists(snapshot, excluding: item.id)
        subtasks = item.children.compactMap { child in snapshot.items.first { $0.id == child } }
    }

    private func loadProposal(proposalID: MaatID, actionID: MaatID) async {
        let review: ProposalReview
        do {
            review = try await environment.proposals.review(proposalID)
        } catch {
            reviewToken = nil
            errorMessage = MaatText.failure("Der Vorschlag konnte nicht geladen werden.", error)
            return
        }
        mode = .proposal(review.proposal.origin)
        originLabel = ProposalRouting.originLabel(review.proposal.origin)
        guard let action = review.proposal.actions.first(where: { $0.id == actionID }) else {
            reviewToken = nil
            proposedPayload = nil
            errorMessage = EditorText.proposalActionMissing
            return
        }
        let actionReview = review.actions.first { $0.actionID == actionID }
        let snapshot = await environment.reading.snapshot()
        let targetItem = action.target.flatMap { target in snapshot.items.first { $0.id == target } }
        let current = actionReview?.current ?? action.original

        var values: EditorValues
        switch action.payload {
        case .createTask(let draft):
            kind = .task
            values = Self.values(of: draft)
            loadedRecurrence = draft.recurrence
        case .createEvent(let draft):
            kind = .event
            values = Self.values(of: draft)
            loadedRecurrence = nil
        case .updateTask(let patch):
            kind = .task
            values = targetItem.map(itemValues) ?? .empty
            Self.overlay(current, on: &values, kind: .task)
            loadedRecurrence = targetItem.flatMap(Self.taskRecurrence(of:))
            Self.applyPatch(patch, on: &values)
            if case .set(let proposed) = patch.recurrence {
                loadedRecurrence = proposed
            }
        case .updateEvent(let patch):
            kind = .event
            values = targetItem.map(itemValues) ?? .empty
            Self.overlay(current, on: &values, kind: .event)
            loadedRecurrence = nil
            Self.applyPatch(patch, on: &values)
        case .complete, .move:
            reviewToken = nil
            proposedPayload = nil
            errorMessage = EditorText.proposalUnsupportedAction
            return
        }
        values.span = action.span ?? .thisOccurrence

        original = current
        loadedItem = targetItem
        isReadOnly = targetItem?.isReadOnly ?? false
        isSeriesInstance = targetItem.map(Self.isSeriesInstance) ?? Self.isSeriesKey(action.target)
        apply(values)
        baseline = values
        applyLists(snapshot, excluding: action.target)
        subtasks = []
        proposedPayload = action.payload
        reviewToken = review.reviewToken
        if actionReview?.isStale == true {
            staleNotice = EditorText.stale
        }
        if review.proposal.status != .pending || action.outcome != nil || action.executedAt != nil {
            isFinished = true
            errorMessage = EditorText.proposalDone
        }
    }

    // MARK: Speichern

    /// true: gespeichert bzw. bestätigt, das Sheet schliesst. false: nichts gespeichert, das
    /// Sheet bleibt offen.
    public func save() async -> Bool {
        guard isLoaded, !isSaving, !isFinished, validationMessage == nil else {
            return false
        }
        switch request {
        case .newTask:
            return await saveNewTask()
        case .newEvent:
            return await saveNewEvent()
        case .edit:
            return await saveEdit()
        case .proposal(let proposalID, let actionID):
            guard let token = reviewToken, proposedPayload != nil else {
                return false
            }
            var replacing: [MaatID: ActionPayload] = [:]
            if let replacement = proposalReplacement(currentValues) {
                replacing[actionID] = replacement
            }
            isSaving = true
            defer { isSaving = false }
            errorMessage = nil
            let confirmed: Proposal
            do {
                confirmed = try await environment.proposals.confirm(
                    proposalID,
                    selected: [actionID],
                    replacing: replacing,
                    reviewToken: token,
                    by: UserConfirmation()
                )
            } catch {
                if case .stale? = error as? MaatError {
                    staleNotice = EditorText.stale
                    await loadProposal(proposalID: proposalID, actionID: actionID)
                } else {
                    errorMessage = MaatText.failure("Der Vorschlag konnte nicht bestätigt werden.", error)
                }
                return false
            }
            isFinished = true
            if case .failed(let reason)? = confirmed.actions.first(where: { $0.id == actionID })?.outcome {
                errorMessage = "Der Vorschlag wurde bestätigt, die Ausführung ist aber gescheitert: " + reason
                return false
            }
            staleNotice = nil
            navigation.dismissSheet()
            return true
        }
    }

    private func saveNewTask() async -> Bool {
        let values = currentValues
        let primary = primaryArea(of: values.areaIDs)
        let draft = TaskDraft(
            title: Self.trimmed(values.title),
            listID: values.targetID,
            due: values.due,
            priority: values.priority,
            notes: Self.optionalText(values.notes),
            recurrence: values.recurrence.taskRecurrence(preserving: nil),
            areaID: primary,
            parent: values.parent,
            deadline: values.deadline,
            earmark: values.earmark,
            estimateMinutes: values.estimateMinutes,
            isDeadline: values.isDeadline
        )
        isSaving = true
        defer { isSaving = false }
        errorMessage = nil
        let id: PlanItemID
        do {
            id = try await environment.writing.createTask(draft)
        } catch {
            errorMessage = MaatText.failure("Die Aufgabe konnte nicht angelegt werden.", error)
            applyLists(await environment.reading.snapshot(), excluding: nil)
            return false
        }
        // Ab hier existiert die Aufgabe: kein zweites Anlegen, was auch immer folgt.
        isFinished = true
        do {
            for areaID in orderedAreaIDs(values.areaIDs) where areaID != primary {
                try await environment.writing.setAssignment(id, areaID: areaID, assigned: true)
            }
            for prerequisite in values.prerequisites {
                try await environment.writing.setDependency(blocked: id, prerequisite: prerequisite, present: true)
            }
        } catch {
            errorMessage = MaatText.failure(
                "Die Aufgabe wurde angelegt, aber nicht alle Zuordnungen konnten gesichert werden. Bitte im Editor prüfen.",
                error
            )
            return false
        }
        navigation.dismissSheet()
        return true
    }

    private func saveNewEvent() async -> Bool {
        let values = currentValues
        guard let start = values.start, let end = values.end else {
            return false
        }
        let primary = primaryArea(of: values.areaIDs)
        let draft = EventPlanDraft(
            title: Self.trimmed(values.title),
            calendarID: values.targetID,
            start: start,
            end: end,
            isAllDay: values.isAllDay,
            location: Self.optionalText(values.location),
            notes: Self.optionalText(values.notes),
            recurrence: nil,
            areaID: primary,
            isWorkBlock: values.isWorkBlock,
            tasks: values.checklist
        )
        isSaving = true
        defer { isSaving = false }
        errorMessage = nil
        let id: PlanItemID
        do {
            id = try await environment.writing.createEvent(draft)
        } catch {
            errorMessage = MaatText.failure("Der Termin konnte nicht angelegt werden.", error)
            applyLists(await environment.reading.snapshot(), excluding: nil)
            return false
        }
        isFinished = true
        do {
            for areaID in orderedAreaIDs(values.areaIDs) where areaID != primary {
                try await environment.writing.setAssignment(id, areaID: areaID, assigned: true)
            }
            if values.isDeadline {
                try await environment.writing.markDeadline(id, true)
            }
        } catch {
            errorMessage = MaatText.failure(
                "Der Termin wurde angelegt, aber nicht alle Zuordnungen konnten gesichert werden. Bitte im Editor prüfen.",
                error
            )
            return false
        }
        navigation.dismissSheet()
        return true
    }

    private func saveEdit() async -> Bool {
        guard let item = loadedItem else {
            return false
        }
        let current = currentValues
        let base = baseline
        guard current != base else {
            isFinished = true
            navigation.dismissSheet()
            return true
        }
        isSaving = true
        defer { isSaving = false }
        errorMessage = nil
        do {
            if !isReadOnly {
                switch kind {
                case .task:
                    let patch = taskPatch(from: base, to: current)
                    if patch != TaskPatch() {
                        try await environment.writing.updateTask(item.id, patch)
                    }
                case .event:
                    let patch = Self.eventPatch(from: base, to: current)
                    if patch != EventPatch() {
                        try await environment.writing.updateEvent(item.id, patch, span: current.span)
                    }
                }
            }
            try await writeRelations(item.id, from: base, to: current)
        } catch {
            errorMessage = MaatText.failure("Die Änderungen konnten nicht gesichert werden.", error)
                + " " + EditorText.freshState
            await reloadAfterFailure(item.id)
            return false
        }
        isFinished = true
        navigation.dismissSheet()
        return true
    }

    /// Reihenfolge: Bereiche, Vormerkung, Schätzung, Fristkennzeichen, Frist, Elternaufgabe,
    /// Voraussetzungen, Checkliste, Arbeitsblock. Bricht beim ersten Fehler ab.
    private func writeRelations(_ id: PlanItemID, from base: EditorValues, to now: EditorValues) async throws {
        let writing = environment.writing
        for areaID in orderedAreaIDs(now.areaIDs.subtracting(base.areaIDs)) {
            try await writing.setAssignment(id, areaID: areaID, assigned: true)
        }
        for areaID in orderedAreaIDs(base.areaIDs.subtracting(now.areaIDs)) {
            try await writing.setAssignment(id, areaID: areaID, assigned: false)
        }
        if now.earmark != base.earmark {
            if let day = now.earmark {
                try await writing.setEarmark(id, day: day, present: true)
            } else if let old = base.earmark {
                try await writing.setEarmark(id, day: old, present: false)
            }
        }
        if now.estimateMinutes != base.estimateMinutes {
            try await writing.setEstimate(id, totalMinutes: now.estimateMinutes)
        }
        if now.isDeadline != base.isDeadline {
            try await writing.markDeadline(id, now.isDeadline)
        }
        if now.deadline != base.deadline {
            try await writing.setDeadline(task: id, deadline: now.deadline)
        }
        if now.parent != base.parent {
            try await writing.setParent(id, parent: now.parent)
        }
        for prerequisite in Self.removed(base.prerequisites, now.prerequisites) {
            try await writing.setDependency(blocked: id, prerequisite: prerequisite, present: false)
        }
        for prerequisite in Self.removed(now.prerequisites, base.prerequisites) {
            try await writing.setDependency(blocked: id, prerequisite: prerequisite, present: true)
        }
        for task in Self.removed(base.checklist, now.checklist) {
            try await writing.setBlockTask(block: id, task: task, linked: false)
        }
        for task in Self.removed(now.checklist, base.checklist) {
            try await writing.setBlockTask(block: id, task: task, linked: true)
        }
        if now.isWorkBlock != base.isWorkBlock {
            try await writing.setWorkBlock(id, now.isWorkBlock)
        }
    }

    /// Zeigt nach einem Fehler den tatsächlichen Stand; Eingaben des Nutzers werden ersetzt.
    private func reloadAfterFailure(_ id: PlanItemID) async {
        let snapshot = await environment.reading.snapshot()
        let message = errorMessage
        let span = self.span
        loadItem(id, from: snapshot)
        self.span = span
        baseline.span = span
        if loadedItem == nil {
            errorMessage = (message.map { $0 + " " } ?? "") + EditorText.notFound
        } else {
            errorMessage = message
        }
    }

    // MARK: Abbrechen, Löschen, Unteraufgabe

    /// Vorschlag: verwirft ihn über `proposals.cancel`; sonst ohne Wirkung. Schliesst das Sheet.
    public func cancel() async {
        guard !isSaving else {
            return
        }
        if case .proposal(let proposalID, _) = request, !isFinished {
            isSaving = true
            defer { isSaving = false }
            do {
                try await environment.proposals.cancel(proposalID, by: UserConfirmation())
            } catch {
                errorMessage = MaatText.failure("Der Vorschlag konnte nicht verworfen werden.", error)
                return
            }
            isFinished = true
        }
        navigation.dismissSheet()
    }

    /// Nur im Modus `edit`; die Rückfrage stellt die Ansicht (L21).
    public func delete() async -> Bool {
        guard case .edit = request, isLoaded, !isSaving, !isFinished, let item = loadedItem else {
            return false
        }
        guard !isReadOnly else {
            errorMessage = EditorText.readOnlyDelete
            return false
        }
        isSaving = true
        defer { isSaving = false }
        errorMessage = nil
        do {
            try await environment.writing.delete(item.id, span: span)
        } catch {
            errorMessage = MaatText.failure("Der Eintrag konnte nicht gelöscht werden.", error)
                + " " + EditorText.freshState
            await reloadAfterFailure(item.id)
            return false
        }
        isFinished = true
        navigation.dismissSheet()
        return true
    }

    /// Legt eine Unteraufgabe der bearbeiteten Aufgabe an (nur Modus `edit`).
    public func addSubtask(title: String) async {
        guard case .edit = request, isLoaded, kind == .task, !isSaving, !isFinished,
              let item = loadedItem else {
            return
        }
        let text = Self.trimmed(title)
        guard !text.isEmpty else {
            return
        }
        let listID = targets.contains(where: { $0.id == item.calendarID }) ? item.calendarID : nil
        let draft = TaskDraft(
            title: text,
            listID: listID,
            priority: 0,
            areaID: primaryArea(of: item.areaIDs),
            parent: item.id,
            isDeadline: false
        )
        isSaving = true
        defer { isSaving = false }
        errorMessage = nil
        do {
            _ = try await environment.writing.createTask(draft)
        } catch {
            errorMessage = MaatText.failure("Die Unteraufgabe konnte nicht angelegt werden.", error)
            return
        }
        let snapshot = await environment.reading.snapshot()
        applyLists(snapshot, excluding: item.id)
        if let fresh = snapshot.items.first(where: { $0.id == item.id }) {
            loadedItem = fresh
            subtasks = fresh.children.compactMap { child in snapshot.items.first { $0.id == child } }
        }
    }

    // MARK: Hilfen für die Ansicht

    /// Im Vorschlagsmodus ist nur änderbar, was die Aktion tragen kann; Unteraufgaben nur beim
    /// Bearbeiten.
    func isEditable(_ field: EditorField) -> Bool {
        if field == .subtasks {
            return mode == .edit && loadedItem != nil
        }
        guard case .proposal = request else {
            return true
        }
        switch proposedPayload {
        case .createTask?:
            return [.areas, .earmark, .estimate, .deadlineFlag, .deadline, .parent, .recurrence].contains(field)
        case .createEvent?:
            return [.areas, .checklist, .workBlock].contains(field)
        case .updateTask?:
            return field == .recurrence
        default:
            return false
        }
    }

    /// Löschen ist nur beim Bearbeiten eines vorhandenen, beschreibbaren Eintrags möglich (L21).
    var canDelete: Bool {
        mode == .edit && isLoaded && loadedItem != nil && !isReadOnly && !isFinished
    }

    /// Ist die Vorgabe des Ziels («Vorgabe») wählbar? Nur beim Anlegen.
    var offersDefaultTarget: Bool {
        switch proposedPayload {
        case .createTask?, .createEvent?:
            return true
        default:
            return mode == .create
        }
    }

    var calendar: Calendar {
        environment.clock.calendar
    }

    /// Tagesbeginn heute; Ausgangspunkt, wenn der Nutzer ein Datum erst setzt.
    var startOfToday: Date {
        environment.clock.calendar.startOfDay(for: environment.clock.now())
    }

    func calendarTitle(_ id: String?) -> String {
        guard let id else {
            return defaultTargetTitle
        }
        return calendars.first { $0.id == id }?.title ?? id
    }

    func itemTitle(_ id: PlanItemID) -> String {
        itemTitles[id] ?? EditorText.unknownItem
    }

    // MARK: Formularwerte

    private var currentValues: EditorValues {
        EditorValues(
            title: title,
            notes: notes,
            targetID: targetID,
            areaIDs: areaIDs,
            due: due,
            priority: priority,
            earmark: earmark,
            estimateMinutes: estimateMinutes,
            isDeadline: isDeadline,
            recurrence: recurrence,
            parent: parent,
            deadline: deadline,
            prerequisites: prerequisites,
            start: start,
            end: end,
            isAllDay: isAllDay,
            location: location,
            isWorkBlock: isWorkBlock,
            checklist: checklist,
            span: span
        )
    }

    private func apply(_ values: EditorValues) {
        title = values.title
        notes = values.notes
        targetID = values.targetID
        areaIDs = values.areaIDs
        due = values.due
        priority = values.priority
        earmark = values.earmark
        estimateMinutes = values.estimateMinutes
        isDeadline = values.isDeadline
        recurrence = values.recurrence
        parent = values.parent
        deadline = values.deadline
        prerequisites = values.prerequisites
        start = values.start
        end = values.end
        isAllDay = values.isAllDay
        location = values.location
        isWorkBlock = values.isWorkBlock
        checklist = values.checklist
        span = values.span
    }

    private func applyLists(_ snapshot: PlanningSnapshot, excluding selfID: PlanItemID?) {
        calendars = snapshot.calendars
        let entity: AppleEntity = kind == .task ? .reminder : .event
        targets = snapshot.calendars.filter { $0.entity == entity && $0.allowsModifications }
        allAreas = snapshot.areas
        let chosen = areaIDs.union(baseline.areaIDs)
        areas = snapshot.areas
            .filter { $0.archivedAt == nil || chosen.contains($0.id) }
            .sorted { ($0.sortIndex, $0.name) < ($1.sortIndex, $1.name) }
        let others = snapshot.items.filter { $0.id != selfID }
        taskCandidates = others
            .filter { $0.entity == .reminder && $0.reminder?.isCompleted != true }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        deadlineCandidates = others
            .filter { $0.isDeadline || $0.entity == .event }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        var titles: [PlanItemID: String] = [:]
        for item in snapshot.history {
            titles[item.id] = item.title
        }
        for item in snapshot.items {
            titles[item.id] = item.title
            for blocker in item.blockers where titles[blocker.prerequisite] == nil {
                titles[blocker.prerequisite] = blocker.title
            }
        }
        itemTitles = titles
    }

    private func itemValues(_ item: PlanItem) -> EditorValues {
        var values = EditorValues.empty
        values.title = item.reminder?.title ?? item.event?.title ?? item.title
        values.notes = item.reminder?.notes ?? item.event?.notes ?? ""
        values.targetID = item.calendarID
        values.areaIDs = item.areaIDs
        values.isDeadline = item.isDeadline
        if let reminder = item.reminder {
            values.due = reminder.due
            values.priority = reminder.priority
        }
        values.earmark = item.earmarks.min()
        values.estimateMinutes = item.estimateMinutes
        values.recurrence = RecurrenceChoice(Self.taskRecurrence(of: item))
        values.parent = item.parent
        values.deadline = item.deadline
        values.prerequisites = item.blockers.map(\.prerequisite)
        if let event = item.event {
            values.start = event.start
            values.end = event.end
            values.isAllDay = event.isAllDay
            values.location = event.location ?? ""
        }
        values.isWorkBlock = item.isWorkBlock
        values.checklist = item.checklist
        values.span = .thisOccurrence
        return values
    }

    private func taskPatch(from base: EditorValues, to now: EditorValues) -> TaskPatch {
        var patch = TaskPatch()
        if Self.trimmed(now.title) != Self.trimmed(base.title) {
            patch.title = .set(Self.trimmed(now.title))
        }
        if now.targetID != base.targetID, let target = now.targetID {
            patch.listID = .set(target)
        }
        if now.due != base.due {
            patch.due = .set(now.due)
        }
        if now.priority != base.priority {
            patch.priority = .set(now.priority)
        }
        if Self.optionalText(now.notes) != Self.optionalText(base.notes) {
            patch.notes = .set(Self.optionalText(now.notes))
        }
        if now.recurrence.normalized != base.recurrence.normalized {
            patch.recurrence = .set(now.recurrence.taskRecurrence(preserving: loadedRecurrence))
        }
        return patch
    }

    private static func eventPatch(from base: EditorValues, to now: EditorValues) -> EventPatch {
        var patch = EventPatch()
        if trimmed(now.title) != trimmed(base.title) {
            patch.title = .set(trimmed(now.title))
        }
        if now.start != base.start, let start = now.start {
            patch.start = .set(start)
        }
        if now.end != base.end, let end = now.end {
            patch.end = .set(end)
        }
        if now.isAllDay != base.isAllDay {
            patch.isAllDay = .set(now.isAllDay)
        }
        if optionalText(now.location) != optionalText(base.location) {
            patch.location = .set(optionalText(now.location))
        }
        if optionalText(now.notes) != optionalText(base.notes) {
            patch.notes = .set(optionalText(now.notes))
        }
        if now.targetID != base.targetID, let target = now.targetID {
            patch.calendarID = .set(target)
        }
        return patch
    }

    // MARK: Vorschlag

    /// Ersatz der vorgeschlagenen Aktion: der Vorschlag mit genau den Feldern, deren Wert der
    /// Nutzer geändert hat; nil, wenn kein Wert abweicht.
    private func proposalReplacement(_ now: EditorValues) -> ActionPayload? {
        let base = baseline
        guard let payload = proposedPayload, now != base else {
            return nil
        }
        switch payload {
        case .createTask(let proposed):
            var draft = proposed
            if Self.trimmed(now.title) != Self.trimmed(base.title) {
                draft.title = Self.trimmed(now.title)
            }
            if now.targetID != base.targetID {
                draft.listID = now.targetID
            }
            if now.due != base.due {
                draft.due = now.due
            }
            if now.priority != base.priority {
                draft.priority = now.priority
            }
            if Self.optionalText(now.notes) != Self.optionalText(base.notes) {
                draft.notes = Self.optionalText(now.notes)
            }
            if now.recurrence.normalized != base.recurrence.normalized {
                draft.recurrence = now.recurrence.taskRecurrence(preserving: proposed.recurrence)
            }
            if now.areaIDs != base.areaIDs {
                draft.areaID = primaryArea(of: now.areaIDs)
            }
            if now.parent != base.parent {
                draft.parent = now.parent
            }
            if now.deadline != base.deadline {
                draft.deadline = now.deadline
            }
            if now.earmark != base.earmark {
                draft.earmark = now.earmark
            }
            if now.estimateMinutes != base.estimateMinutes {
                draft.estimateMinutes = now.estimateMinutes
            }
            if now.isDeadline != base.isDeadline {
                draft.isDeadline = now.isDeadline
            }
            return draft == proposed ? nil : .createTask(draft)
        case .createEvent(let proposed):
            var draft = proposed
            if Self.trimmed(now.title) != Self.trimmed(base.title) {
                draft.title = Self.trimmed(now.title)
            }
            if now.targetID != base.targetID {
                draft.calendarID = now.targetID
            }
            if now.start != base.start, let start = now.start {
                draft.start = start
            }
            if now.end != base.end, let end = now.end {
                draft.end = end
            }
            if now.isAllDay != base.isAllDay {
                draft.isAllDay = now.isAllDay
            }
            if Self.optionalText(now.location) != Self.optionalText(base.location) {
                draft.location = Self.optionalText(now.location)
            }
            if Self.optionalText(now.notes) != Self.optionalText(base.notes) {
                draft.notes = Self.optionalText(now.notes)
            }
            if now.areaIDs != base.areaIDs {
                draft.areaID = primaryArea(of: now.areaIDs)
            }
            if now.isWorkBlock != base.isWorkBlock {
                draft.isWorkBlock = now.isWorkBlock
            }
            if now.checklist != base.checklist {
                draft.tasks = now.checklist
            }
            return draft == proposed ? nil : .createEvent(draft)
        case .updateTask(let proposed):
            var patch = proposed
            let changes = taskPatch(from: base, to: now)
            if case .set = changes.title { patch.title = changes.title }
            if case .set = changes.listID { patch.listID = changes.listID }
            if case .set = changes.due { patch.due = changes.due }
            if case .set = changes.priority { patch.priority = changes.priority }
            if case .set = changes.notes { patch.notes = changes.notes }
            if case .set = changes.recurrence { patch.recurrence = changes.recurrence }
            return patch == proposed ? nil : .updateTask(patch)
        case .updateEvent(let proposed):
            var patch = proposed
            let changes = Self.eventPatch(from: base, to: now)
            if case .set = changes.title { patch.title = changes.title }
            if case .set = changes.start { patch.start = changes.start }
            if case .set = changes.end { patch.end = changes.end }
            if case .set = changes.isAllDay { patch.isAllDay = changes.isAllDay }
            if case .set = changes.location { patch.location = changes.location }
            if case .set = changes.notes { patch.notes = changes.notes }
            if case .set = changes.calendarID { patch.calendarID = changes.calendarID }
            return patch == proposed ? nil : .updateEvent(patch)
        case .complete, .move:
            return nil
        }
    }

    private func hasUnsupportedProposalChange(_ now: EditorValues) -> Bool {
        let base = baseline
        var changed: [EditorField] = []
        if now.areaIDs != base.areaIDs { changed.append(.areas) }
        if now.earmark != base.earmark { changed.append(.earmark) }
        if now.estimateMinutes != base.estimateMinutes { changed.append(.estimate) }
        if now.isDeadline != base.isDeadline { changed.append(.deadlineFlag) }
        if now.deadline != base.deadline { changed.append(.deadline) }
        if now.parent != base.parent { changed.append(.parent) }
        if now.prerequisites != base.prerequisites { changed.append(.prerequisites) }
        if now.checklist != base.checklist { changed.append(.checklist) }
        if now.isWorkBlock != base.isWorkBlock { changed.append(.workBlock) }
        if now.recurrence.normalized != base.recurrence.normalized { changed.append(.recurrence) }
        if now.span != base.span { changed.append(.span) }
        return changed.contains { !isEditable($0) }
    }

    private static func values(of draft: TaskDraft) -> EditorValues {
        var values = EditorValues.empty
        values.title = draft.title
        values.notes = draft.notes ?? ""
        values.targetID = draft.listID
        values.areaIDs = draft.areaID.map { [$0] } ?? []
        values.due = draft.due
        values.priority = draft.priority
        values.earmark = draft.earmark
        values.estimateMinutes = draft.estimateMinutes
        values.isDeadline = draft.isDeadline
        values.recurrence = RecurrenceChoice(draft.recurrence)
        values.parent = draft.parent
        values.deadline = draft.deadline
        return values
    }

    private static func values(of draft: EventPlanDraft) -> EditorValues {
        var values = EditorValues.empty
        values.title = draft.title
        values.notes = draft.notes ?? ""
        values.targetID = draft.calendarID
        values.areaIDs = draft.areaID.map { [$0] } ?? []
        values.start = draft.start
        values.end = draft.end
        values.isAllDay = draft.isAllDay
        values.location = draft.location ?? ""
        values.isWorkBlock = draft.isWorkBlock
        values.checklist = draft.tasks
        return values
    }

    /// Stand des Ziels aus der Vorschau über den Snapshot legen.
    private static func overlay(_ current: ItemValues?, on values: inout EditorValues, kind: EditorKind) {
        guard let current else {
            return
        }
        values.title = current.title
        if !current.calendarID.isEmpty {
            values.targetID = current.calendarID
        }
        values.notes = current.notes ?? ""
        switch kind {
        case .task:
            values.due = current.due
        case .event:
            if let start = current.start {
                values.start = start
            }
            if let end = current.end {
                values.end = end
            }
        }
    }

    private static func applyPatch(_ patch: TaskPatch, on values: inout EditorValues) {
        if case .set(let title) = patch.title { values.title = title }
        if case .set(let listID) = patch.listID { values.targetID = listID }
        if case .set(let due) = patch.due { values.due = due }
        if case .set(let priority) = patch.priority { values.priority = priority }
        if case .set(let notes) = patch.notes { values.notes = notes ?? "" }
        if case .set(let recurrence) = patch.recurrence { values.recurrence = RecurrenceChoice(recurrence) }
    }

    private static func applyPatch(_ patch: EventPatch, on values: inout EditorValues) {
        if case .set(let title) = patch.title { values.title = title }
        if case .set(let start) = patch.start { values.start = start }
        if case .set(let end) = patch.end { values.end = end }
        if case .set(let isAllDay) = patch.isAllDay { values.isAllDay = isAllDay }
        if case .set(let location) = patch.location { values.location = location ?? "" }
        if case .set(let notes) = patch.notes { values.notes = notes ?? "" }
        if case .set(let calendarID) = patch.calendarID { values.targetID = calendarID }
    }

    // MARK: Kleine Hilfen

    /// Beim Anlegen und im Vorschlag immer; beim Bearbeiten nur, wenn Wiederholung oder
    /// Fälligkeit geändert wurden (ein bestehender Apple-Stand sperrt die Beziehungen nicht).
    private func recurrenceNeedsCheck(_ now: EditorValues) -> Bool {
        guard case .edit = request else {
            return true
        }
        return now.recurrence.normalized != baseline.recurrence.normalized || now.due != baseline.due
    }

    /// Erster gewählter Bereich in der Anzeigereihenfolge der Bereiche.
    private func primaryArea(of ids: Set<MaatID>) -> MaatID? {
        orderedAreaIDs(ids).first
    }

    private func orderedAreaIDs(_ ids: Set<MaatID>) -> [MaatID] {
        let known = areas.map(\.id).filter { ids.contains($0) }
        let rest = ids.subtracting(known).sorted { $0.description < $1.description }
        return known + rest
    }

    private static func taskRecurrence(of item: PlanItem) -> TaskRecurrence? {
        guard item.entity == .reminder else {
            return nil
        }
        if let series = item.series {
            return series.recurrence
        }
        return item.reminder?.recurrence.map { .calendar($0) }
    }

    private static func isSeriesInstance(_ item: PlanItem) -> Bool {
        guard item.entity == .event else {
            return false
        }
        if item.event?.key.occurrenceDate != nil {
            return true
        }
        return isSeriesKey(item.id)
    }

    private static func isSeriesKey(_ id: PlanItemID?) -> Bool {
        if case .apple(let key)? = id, key.entity == .event, key.occurrenceDate != nil {
            return true
        }
        return false
    }

    /// Elemente aus `list`, die in `other` fehlen, in der Reihenfolge von `list`.
    private static func removed(_ list: [PlanItemID], _ other: [PlanItemID]) -> [PlanItemID] {
        let keep = Set(other)
        var seen: Set<PlanItemID> = []
        return list.filter { !keep.contains($0) && seen.insert($0).inserted }
    }

    private static func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Leere Notizen und Orte gehen als nil hinaus.
    private static func optionalText(_ text: String) -> String? {
        trimmed(text).isEmpty ? nil : text
    }
}
