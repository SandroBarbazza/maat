import Foundation

/// Werkzeugzugang für Chat und MCP, begrenzt durch die Freigabe (C10, C12, L22–L24).
///
/// Einziger Zugang eines Modells oder MCP-Clients zu maat:
/// - Die Freigabe wird bei jedem Aufruf über `proposals.policy()` gelesen; sie ist die Obergrenze,
///   unabhängig von Herkunft, Anbieter oder Gerät.
/// - Reihenfolge der Prüfung: Werkzeugname und Freigabe (`not_allowed`), Schema (`invalid_input`),
///   Handles (`unknown_id`). `call` wirft nie; Fehlertexte nennen keine Inhalte.
/// - Lesende Antworten entstehen nur über `ReadScope` aus freigegebenen Quellen; Einträge erscheinen
///   nur unter Handles, Quellen unter eigenen Handles.
/// - Schreibende Werkzeuge erzeugen nur Vorschläge über `ProposalService.create`. Das Gateway kennt
///   keine Schreibschicht; ausgeführt wird allein bei der Bestätigung durch den Nutzer.
public actor ModelGateway: ModelToolHandling {
    let reading: any PlanningReading
    let time: any TimeReporting
    /// Teil des Vertrags (C10). Die Werkzeuge planen Verschiebungen rein mit `RescheduleEngine` auf
    /// der freigegebenen Sicht und rufen den Dienst nicht auf.
    let rescheduling: any Rescheduling
    let proposals: ProposalService
    let clock: any MaatClock
    let ids: any IDGenerating
    let handles = HandleTable()

    public init(
        reading: any PlanningReading,
        time: any TimeReporting,
        rescheduling: any Rescheduling,
        proposals: ProposalService,
        clock: any MaatClock,
        ids: any IDGenerating
    ) {
        self.reading = reading
        self.time = time
        self.rescheduling = rescheduling
        self.proposals = proposals
        self.clock = clock
        self.ids = ids
    }

    /// Nur Werkzeuge, für die mindestens eine benötigte Freigabe gesetzt ist; `maat_get_context`
    /// immer. Ist die Freigabe nicht lesbar, gilt sie als leer.
    public func tools() async -> [ToolSpec] {
        let policy = try? await proposals.policy()
        return ToolCatalog.definitions
            .filter { definition in
                guard let policy else { return definition.requires.isEmpty }
                return definition.isAvailable(under: policy)
            }
            .map(\.spec)
    }

    public func call(_ call: ToolCall, origin: ToolOrigin) async -> ToolOutcome {
        do {
            return try await perform(call, origin: origin)
        } catch let failure as ToolFailure {
            return failure.outcome
        } catch {
            return ToolFailure.unavailable.outcome
        }
    }

    // MARK: Ablauf

    private func perform(_ call: ToolCall, origin: ToolOrigin) async throws -> ToolOutcome {
        guard let definition = ToolCatalog.definition(named: call.name) else {
            throw ToolFailure.notAllowed
        }
        let policy: ModelAccessPolicy
        do {
            policy = try await proposals.policy()
        } catch {
            throw ToolFailure.unavailable
        }
        guard definition.isAvailable(under: policy) else {
            throw ToolFailure.notAllowed
        }
        guard case .object(let raw) = call.arguments else {
            throw ToolFailure.invalidInput
        }
        try Self.checkFieldApprovals(definition.name, raw, policy)
        guard let values = ToolCatalog.validate(raw, against: definition.fields) else {
            throw ToolFailure.invalidInput
        }
        let input = ToolInput(values: values)

        switch definition.name {
        case .getContext:
            return context()
        case .listSources:
            return await listSources(policy)
        case .listDeadlines:
            return try await listDeadlines(input, policy)
        case .findFreeSlots:
            return try await findFreeSlots(input, policy)
        case .listAgenda:
            return try await listAgenda(input, policy)
        case .listTasks:
            return try await listTasks(input, policy)
        case .listAreas:
            let snapshot = await reading.snapshot()
            return try scoped(.areas, snapshot: snapshot, policy: policy, entities: [])
        case .getTimeReport:
            return try await timeReport(input, policy)
        case .proposeCreateTask:
            return try await proposeCreateTask(input, policy, origin)
        case .proposeCreateEvent:
            return try await proposeCreateEvent(input, policy, origin)
        case .proposeUpdateTask:
            return try await proposeUpdateTask(input, policy, origin)
        case .proposeUpdateEvent:
            return try await proposeUpdateEvent(input, policy, origin)
        case .proposeMoveBlocks:
            return try await proposeMoveBlocks(input, policy, origin)
        case .getProposalStatus:
            return try await proposalStatus(input, policy, origin)
        }
    }

    /// Freigaben, die von den angegebenen Feldern abhängen; vor jeder weiteren Prüfung.
    private static func checkFieldApprovals(_ name: ToolName, _ raw: [String: JSONValue], _ policy: ModelAccessPolicy) throws {
        guard name == .proposeUpdateTask else { return }
        let allowed = policy.allowedActions
        if raw["completed"] != nil, !allowed.contains(.proposeComplete) {
            throw ToolFailure.notAllowed
        }
        let updateFields = ["title", "due", "notes", "priority"]
        if updateFields.contains(where: { raw[$0] != nil }), !allowed.contains(.proposeUpdate) {
            throw ToolFailure.notAllowed
        }
    }

    // MARK: Lesen

    private func context() -> ToolOutcome {
        let now = clock.now()
        let calendar = clock.calendar
        return ToolOutcome(
            content: .object([
                "now": .string(ToolFormat.time(now, calendar: calendar)),
                "today": .string(DayKey(now, calendar: calendar).iso),
                "time_zone": .string(calendar.timeZone.identifier),
                "week_start": .string("monday"),
            ]),
            isError: false,
            sourceTags: []
        )
    }

    private func listSources(_ policy: ModelAccessPolicy) async -> ToolOutcome {
        let snapshot = await reading.snapshot()
        var seen = Set<String>()
        let sources = snapshot.calendars
            .filter { seen.insert($0.id).inserted }
            .filter { source in
                guard policy.allowedCalendarIDs.contains(source.id) else { return false }
                switch source.entity {
                case .event: return policy.allowedActions.contains(.readEvents)
                case .reminder: return policy.allowedActions.contains(.readReminders)
                }
            }
            .sorted { lhs, rhs in
                if lhs.entity != rhs.entity { return lhs.entity == .event }
                if lhs.title != rhs.title { return lhs.title < rhs.title }
                return lhs.id < rhs.id
            }
        let entries = sources.map { source in
            JSONValue.object([
                "id": .string(handles.sourceHandle(source.id)),
                "title": .string(source.title),
                "type": .string(source.entity == .event ? "calendar" : "list"),
                "writable": .bool(source.allowsModifications),
            ])
        }
        return ToolOutcome(
            content: .object(["sources": .array(entries)]),
            isError: false,
            sourceTags: Set(sources.map(\.id))
        )
    }

    private func listDeadlines(_ input: ToolInput, _ policy: ModelAccessPolicy) async throws -> ToolOutcome {
        guard let day = try input.day("day") else { throw ToolFailure.invalidInput }
        var entities: Set<AppleEntity> = [.reminder]
        if policy.allowedActions.contains(.readEvents) {
            entities.insert(.event)
        }
        let snapshot = await reading.snapshot()
        try requireLoaded(day.interval(in: clock.calendar), in: snapshot)
        return try scoped(.deadlines(day: day), snapshot: snapshot, policy: policy, entities: entities)
    }

    private func findFreeSlots(_ input: ToolInput, _ policy: ModelAccessPolicy) async throws -> ToolOutcome {
        guard let from = try input.time("from"), let to = try input.time("to"), let minMinutes = input.integer("min_minutes") else {
            throw ToolFailure.invalidInput
        }
        guard to > from else {
            throw ToolFailure.invalid("«to» muss nach «from» liegen.")
        }
        guard to.timeIntervalSince(from) <= 31 * 86_400 else {
            throw ToolFailure.invalid("Der Zeitraum darf höchstens 31 Tage umfassen.")
        }
        guard (1...1440).contains(minMinutes) else {
            throw ToolFailure.invalid("«min_minutes» muss zwischen 1 und 1440 liegen.")
        }
        let snapshot = await reading.snapshot()
        try requireLoaded(DateInterval(start: from, end: to), in: snapshot)
        return try scoped(
            .freeSlots(interval: DateInterval(start: from, end: to), minMinutes: minMinutes),
            snapshot: snapshot,
            policy: policy,
            entities: [.event]
        )
    }

    private func listAgenda(_ input: ToolInput, _ policy: ModelAccessPolicy) async throws -> ToolOutcome {
        guard let from = try input.day("from"), let to = try input.day("to") else {
            throw ToolFailure.invalidInput
        }
        guard from <= to else {
            throw ToolFailure.invalid("«to» darf nicht vor «from» liegen.")
        }
        guard ToolFormat.dayCount(from: from, to: to, calendar: clock.calendar) <= 31 else {
            throw ToolFailure.invalid("Der Zeitraum darf höchstens 31 Tage umfassen.")
        }
        var entities: Set<AppleEntity> = []
        if policy.allowedActions.contains(.readEvents) { entities.insert(.event) }
        if policy.allowedActions.contains(.readReminders) { entities.insert(.reminder) }
        let snapshot = await reading.snapshot()
        try requireLoaded(
            DateInterval(start: from.start(in: clock.calendar), end: to.interval(in: clock.calendar).end),
            in: snapshot
        )
        return try scoped(.agenda(from: from, to: to), snapshot: snapshot, policy: policy, entities: entities)
    }

    private func listTasks(_ input: ToolInput, _ policy: ModelAccessPolicy) async throws -> ToolOutcome {
        let snapshot = await reading.snapshot()
        var areaID: MaatID?
        if let text = input.string("area") {
            guard let uuid = UUID(uuidString: text) else { throw ToolFailure.invalid("Ungültige Bereichs-ID.") }
            guard snapshot.areas.contains(where: { $0.id == MaatID(uuid) }) else { throw ToolFailure.unknownID }
            areaID = MaatID(uuid)
        }
        var column: KanbanColumn?
        if let status = input.string("status") {
            guard let parsed = ToolFormat.kanban(named: status) else { throw ToolFailure.invalidInput }
            column = parsed
        }
        let dueBefore = try input.day("due_before")
        var entities: Set<AppleEntity> = [.reminder]
        if policy.allowedActions.contains(.readEvents) {
            entities.insert(.event)
        }
        return try scoped(.tasks(areaID: areaID, column: column, dueBefore: dueBefore), snapshot: snapshot, policy: policy, entities: entities)
    }

    private func timeReport(_ input: ToolInput, _ policy: ModelAccessPolicy) async throws -> ToolOutcome {
        guard let from = try input.time("from"), let to = try input.time("to") else {
            throw ToolFailure.invalidInput
        }
        guard to > from else {
            throw ToolFailure.invalid("«to» muss nach «from» liegen.")
        }
        let snapshot = await reading.snapshot()
        var areaID: MaatID?
        if let text = input.string("area") {
            guard let uuid = UUID(uuidString: text) else { throw ToolFailure.invalid("Ungültige Bereichs-ID.") }
            guard snapshot.areas.contains(where: { $0.id == MaatID(uuid) }) else { throw ToolFailure.unknownID }
            areaID = MaatID(uuid)
        }
        let interval = DateInterval(start: from, end: to)
        let report: TimeReport
        do {
            report = try await time.report(TimeQuery(interval: interval, areaIDs: areaID.map { [$0] }))
        } catch {
            throw ToolFailure.unavailable
        }
        return try scoped(
            .timeReport(interval: interval, areaID: areaID),
            snapshot: snapshot,
            policy: policy,
            time: report,
            entities: Set(AppleEntity.allCases)
        )
    }

    /// Lesende Antworten nur innerhalb des geladenen Planungsfensters; sonst `unavailable` mit dem
    /// geladenen Zeitraum (nur Tage). Das Fenster wird nicht verändert (`setWindow` wirkt app-weit).
    private func requireLoaded(_ interval: DateInterval, in snapshot: PlanningSnapshot) throws {
        let window = snapshot.window
        guard window.duration > 0 else {
            throw ToolFailure(code: .unavailable, message: "Es ist noch kein Planungszeitraum geladen.")
        }
        guard interval.start < window.start || interval.end > window.end else {
            return
        }
        let calendar = clock.calendar
        let first = DayKey(window.start, calendar: calendar).iso
        let last = DayKey(window.end.addingTimeInterval(-1), calendar: calendar).iso
        throw ToolFailure(
            code: .unavailable,
            message: "Geladen ist der Zeitraum vom \(first) bis \(last); bitte nur innerhalb davon anfragen."
        )
    }

    /// Einzige Ausgabe lesender Werkzeuge: `ReadScope` mit den Handles dieses Gateways.
    private func scoped(
        _ purpose: ReadPurpose,
        snapshot: PlanningSnapshot,
        policy: ModelAccessPolicy,
        time report: TimeReport? = nil,
        entities: Set<AppleEntity>
    ) throws -> ToolOutcome {
        var itemsByID: [PlanItemID: PlanItem] = [:]
        for item in snapshot.items + snapshot.history where itemsByID[item.id] == nil {
            itemsByID[item.id] = item
        }
        let table = handles
        let result: ScopedResult
        do {
            result = try ReadScope.answer(
                purpose,
                snapshot: snapshot,
                policy: policy,
                time: report,
                entities: entities,
                handle: { id in
                    table.entryHandle(aliases: itemsByID[id].map(EntryMatch.aliases(of:)) ?? EntryMatch.aliases(of: id))
                },
                sourceHandle: { calendarID in table.sourceHandle(calendarID) },
                calendar: clock.calendar
            )
        } catch MaatError.invalidInput {
            throw ToolFailure.invalidInput
        } catch {
            throw ToolFailure.unavailable
        }
        return ToolOutcome(content: result.content, isError: false, sourceTags: result.sourceTags)
    }

    // MARK: Auflösen

    /// Freigegeben: Quelle des Eintrags (und seines Apple-Schlüssels) in der Freigabe.
    static func isApproved(_ item: PlanItem, _ policy: ModelAccessPolicy) -> Bool {
        guard policy.allowedCalendarIDs.contains(item.calendarID) else { return false }
        if let key = item.event?.key ?? item.reminder?.key, !policy.allowedCalendarIDs.contains(key.calendarID) {
            return false
        }
        return true
    }

    /// Handle → aktueller Eintrag einer freigegebenen Quelle; sonst `unknown_id`.
    func resolveEntry(_ handle: String, snapshot: PlanningSnapshot, policy: ModelAccessPolicy) throws -> PlanItem {
        guard let aliases = handles.aliases(forEntry: handle) else {
            throw ToolFailure.unknownID
        }
        let candidates = PlanOrdering.unique(snapshot.items)
        guard let item = candidates.first(where: { !EntryMatch.aliases(of: $0).isDisjoint(with: aliases) }),
              Self.isApproved(item, policy) else {
            throw ToolFailure.unknownID
        }
        _ = handles.entryHandle(for: item)
        return item
    }

    /// Quellen-Handle → Kalender-ID einer freigegebenen Quelle der Art `entity`.
    func resolveSource(_ handle: String, entity: AppleEntity, snapshot: PlanningSnapshot, policy: ModelAccessPolicy) throws -> String {
        guard let calendarID = handles.calendarID(forSource: handle),
              policy.allowedCalendarIDs.contains(calendarID),
              let source = snapshot.calendars.first(where: { $0.id == calendarID }) else {
            throw ToolFailure.unknownID
        }
        guard source.entity == entity else {
            throw ToolFailure.invalid(entity == .reminder ? "«list_id» muss eine Liste sein." : "«calendar_id» muss ein Kalender sein.")
        }
        return calendarID
    }
}
