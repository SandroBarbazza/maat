import Foundation
import Testing
import MaatCore
import MaatFakes

/// v1/WP_0016 — schreibende Werkzeuge erzeugen nur Vorschläge (Fälle 12–15, 22–24, 39; P10).
@Suite("WP_0016 Schreibende Werkzeuge und Vorschläge")
struct WP0016ProposalToolTests {
    private typealias C = WP0016Catalog
    private typealias F = WP0016Fixture
    private typealias J = WP0016JSON
    private typealias T = WP0016Time
    private typealias W = WP0016Titles

    private func agendaHandles(_ world: WP0016World, from: String = "2026-12-07", to: String = "2026-12-20") async -> ToolOutcome {
        await world.call(C.listAgenda, ["from": .string(from), "to": .string(to)])
    }

    private func previewActions(_ outcome: ToolOutcome) -> [[String: JSONValue]] {
        (J.array(J.object(J.object(outcome.content)?["preview"])?["actions"]) ?? []).compactMap { J.object($0) }
    }

    private func expectProposalAnswer(_ outcome: ToolOutcome) {
        #expect(!outcome.isError)
        let content = J.object(outcome.content) ?? [:]
        #expect(J.string(content["status"]) == "confirmation_pending")
        #expect(J.uuid(content["proposal_id"]) != nil)
        #expect(J.uuid(content["proposal_id"]) == outcome.proposalID?.raw)
        #expect(!previewActions(outcome).isEmpty)
        for action in previewActions(outcome) {
            #expect(action["action_id"] != nil)
            #expect(action["action"] != nil)
        }
    }

    // MARK: Fall 12 — Vorschlagsantwort, nichts geändert (P10)

    @Test("Termin ändern: confirmation_pending mit Vorschau; Apple-Bestand und maat-Daten unverändert ausser dem Vorschlag")
    func updateEventCreatesOnlyAProposal() async throws {
        let world = await WP0016World()
        try await world.seedStandard()
        try await world.allowEverything()
        let agenda = await agendaHandles(world)
        let handle = try #require(J.handle(agenda, "events", titled: W.mondayMeeting))
        let item = try #require(await world.snapshotItem(W.mondayMeeting))
        let before = try await world.probe()

        let outcome = await world.call(C.updateEvent, [
            "id": .string(handle), "title": .string("Meeting verschoben"),
            "start": .string(T.iso(T.dec(14, 13))), "end": .string(T.iso(T.dec(14, 14))),
            "span": .string("this_and_future"),
        ])
        expectProposalAnswer(outcome)
        let preview = try #require(previewActions(outcome).first)
        #expect(previewActions(outcome).count == 1)
        #expect(J.string(preview["target"]) == handle)
        #expect(J.text(of: preview["original"] ?? .null).contains(W.mondayMeeting))
        #expect(J.text(of: preview["proposed"] ?? .null).contains("Meeting verschoben"))
        #expect(preview["span"] != nil)

        let changes = try await world.changes(since: before)
        #expect(changes.onlyProposalsStored)
        #expect(changes.journalKinds.contains(.proposal))
        #expect(world.writing.calls.isEmpty)
        #expect(world.rescheduling.applyCount == 0)

        let pending = try await world.proposals.pending()
        #expect(pending.count == 1)
        let proposal = try #require(pending.first)
        #expect(proposal.id == outcome.proposalID)
        #expect(proposal.status == .pending)
        #expect(proposal.origin == F.mcpOrigin)
        let action = try #require(proposal.actions.first)
        #expect(proposal.actions.count == 1)
        #expect(action.target == item.id)
        #expect(action.original?.title == W.mondayMeeting)
        #expect(action.original?.start == T.dec(14, 10))
        #expect(action.original?.end == T.dec(14, 11))
        #expect(action.span == .thisAndFuture)
        #expect(action.outcome == nil)
        #expect(action.executedAt == nil)
        guard case .updateEvent(let patch) = action.payload else {
            Issue.record("Nutzlast ist kein updateEvent")
            return
        }
        #expect(patch.title == .set("Meeting verschoben"))
        #expect(patch.start == .set(T.dec(14, 13)))
        #expect(patch.end == .set(T.dec(14, 14)))
        #expect(patch.notes == .keep)
        #expect(patch.location == .keep)
        #expect(patch.calendarID == .keep)
    }

    @Test("Aufgabe anlegen: Vorschlag mit Titel, Liste aus dem Quellen-Handle und Bereich; nichts geschrieben")
    func createTaskProposal() async throws {
        let world = await WP0016World()
        try await world.seedStandard()
        try await world.allowEverything()
        let sources = await world.call(C.listSources)
        let listHandle = try #require(J.handle(sources, "sources", titled: F.listUniTitle))
        let before = try await world.probe()

        let outcome = await world.call(C.createTask, [
            "title": .string("Zusammenfassung schreiben"), "list_id": .string(listHandle),
            "area": .string(F.areaDatabases.description), "notes": .string("Kapitel 1 bis 3"),
            "due": .string("2026-12-11"), "estimate_minutes": .number(45),
        ])
        expectProposalAnswer(outcome)
        #expect(J.text(of: outcome.content).contains("Zusammenfassung schreiben"))
        #expect(try await world.changes(since: before).onlyProposalsStored)
        #expect(await world.remindersTitled("Zusammenfassung schreiben") == 0)
        #expect(world.writing.calls.isEmpty)

        let proposal = try #require(try await world.proposals.pending().first)
        let action = try #require(proposal.actions.first)
        #expect(action.target == nil)
        guard case .createTask(let draft) = action.payload else {
            Issue.record("Nutzlast ist kein createTask")
            return
        }
        #expect(draft.title == "Zusammenfassung schreiben")
        #expect(draft.listID == F.listUni)
        #expect(draft.areaID == F.areaDatabases)
        #expect(draft.notes == "Kapitel 1 bis 3")
        #expect(draft.estimateMinutes == 45)
        #expect(draft.due.map { WP0016Time.calendar.isDate($0.date, inSameDayAs: T.dec(11, 12)) } == true)
    }

    @Test("Termin anlegen: Vorschlag mit Kalender aus dem Quellen-Handle, Arbeitsblock und verknüpfter Aufgabe")
    func createEventProposal() async throws {
        let world = await WP0016World()
        try await world.seedStandard()
        try await world.allowEverything()
        let sources = await world.call(C.listSources)
        let calendarHandle = try #require(J.handle(sources, "sources", titled: F.uniTitle))
        let agenda = await agendaHandles(world)
        let taskHandle = try #require(J.handle(agenda, "tasks", titled: W.sheet))
        let taskItem = try #require(await world.snapshotItem(W.sheet))
        let before = try await world.probe()

        let outcome = await world.call(C.createEvent, [
            "title": .string("Lernblock Übungsblatt"), "start": .string(T.iso(T.dec(10, 10))),
            "end": .string(T.iso(T.dec(10, 11, 30))), "calendar_id": .string(calendarHandle),
            "work_block": .bool(true), "task_ids": .array([.string(taskHandle)]), "location": .string("Bibliothek"),
        ])
        expectProposalAnswer(outcome)
        #expect(try await world.changes(since: before).onlyProposalsStored)
        #expect(await world.eventsTitled("Lernblock Übungsblatt") == 0)

        let action = try #require(try await world.proposals.pending().first?.actions.first)
        guard case .createEvent(let draft) = action.payload else {
            Issue.record("Nutzlast ist kein createEvent")
            return
        }
        #expect(draft.title == "Lernblock Übungsblatt")
        #expect(draft.calendarID == F.uni)
        #expect(draft.start == T.dec(10, 10))
        #expect(draft.end == T.dec(10, 11, 30))
        #expect(draft.isWorkBlock)
        #expect(draft.tasks == [taskItem.id])
        #expect(draft.location == "Bibliothek")
        #expect(draft.isAllDay == false)
    }

    @Test("Wiederholte, gültige und ungültige Schreibaufrufe: ausser gespeicherten Vorschlägen ändert sich nichts")
    func writeSequenceChangesNothing() async throws {
        let world = await WP0016World()
        try await world.seedStandard()
        try await world.allowEverything()
        let agenda = await agendaHandles(world)
        let task = try #require(J.handle(agenda, "tasks", titled: W.sheet))
        let event = try #require(J.handle(agenda, "events", titled: W.mondayMeeting))
        let before = try await world.probe()

        let sequence: [(String, [String: JSONValue])] = [
            (C.createTask, ["title": .string("Lernen A")]),
            (C.createTask, ["title": .string("Lernen A")]),
            (C.createTask, ["title": .string("   ")]),
            (C.createEvent, ["title": .string("Block"), "start": .string(T.iso(T.dec(10, 11))), "end": .string(T.iso(T.dec(10, 10)))]),
            (C.updateTask, ["id": .string(task), "completed": .bool(true)]),
            (C.updateTask, ["id": .string(task), "title": .string("Blatt 5")]),
            (C.updateTask, ["id": .string(task), "title": .string("Blatt 5")]),
            (C.updateEvent, ["id": .string(event), "notes": .string("neue Notiz")]),
            (C.moveBlocks, ["moves": .array([.object(["id": .string(event), "start": .string(T.iso(T.dec(14, 15)))])])]),
            (C.moveBlocks, ["moves": .array([])]),
            (C.updateEvent, ["id": .string("h999999"), "title": .string("x")]),
        ]
        for (name, arguments) in sequence {
            _ = await world.call(name, arguments)
        }

        let changes = try await world.changes(since: before)
        #expect(changes.onlyProposalsStored)
        #expect(world.writing.calls.isEmpty)
        #expect(world.rescheduling.applyCount == 0)
        for proposal in try await world.proposals.pending() {
            #expect(proposal.status == .pending)
            #expect(proposal.actions.allSatisfy { $0.outcome == nil && $0.executedAt == nil })
        }
    }

    // MARK: Fall 13 — Freigaben der Vorschläge

    @Test("completed in maat_propose_update_task verlangt proposeComplete")
    func completeNeedsProposeComplete() async throws {
        let world = await WP0016World()
        try await world.seedStandard()
        try await world.allow(F.allowedSources, F.readActions.union([.proposeUpdate]))
        let agenda = await agendaHandles(world)
        let task = try #require(J.handle(agenda, "tasks", titled: W.sheet))
        let before = try await world.probe()

        let denied = await world.call(C.updateTask, ["id": .string(task), "completed": .bool(true)])
        #expect(denied.isError)
        #expect(J.errorCode(denied) == "not_allowed")
        let mixed = await world.call(C.updateTask, ["id": .string(task), "title": .string("Blatt 5"), "completed": .bool(true)])
        #expect(J.errorCode(mixed) == "not_allowed")
        #expect(try await world.changes(since: before).nothingChanged)
        #expect(try await world.proposals.pending().isEmpty)

        try await world.allow(F.allowedSources, F.readActions.union([.proposeUpdate, .proposeComplete]))
        let allowed = await world.call(C.updateTask, ["id": .string(task), "completed": .bool(true)])
        expectProposalAnswer(allowed)
        let actions = try await world.proposals.pending().flatMap(\.actions)
        #expect(actions.contains { $0.payload == .complete(true) })
        #expect(await world.apple.writeCount() == before.writeCount)
    }

    @Test("Titeländerung ohne proposeUpdate ist nicht erlaubt, auch mit proposeComplete")
    func updateNeedsProposeUpdate() async throws {
        let world = await WP0016World()
        try await world.seedStandard()
        try await world.allow(F.allowedSources, F.readActions.union([.proposeComplete, .proposeCreate, .proposeMove]))
        let agenda = await agendaHandles(world)
        let task = try #require(J.handle(agenda, "tasks", titled: W.sheet))
        let event = try #require(J.handle(agenda, "events", titled: W.mondayMeeting))

        let taskOutcome = await world.call(C.updateTask, ["id": .string(task), "title": .string("Blatt 5")])
        #expect(J.errorCode(taskOutcome) == "not_allowed")
        let eventOutcome = await world.call(C.updateEvent, ["id": .string(event), "title": .string("Neu")])
        #expect(J.errorCode(eventOutcome) == "not_allowed")
        #expect(try await world.proposals.pending().isEmpty)
    }

    // MARK: Fall 14 — Ziele

    @Test("Ziel nach L34 in nicht freigegebener Liste oder Kalender: not_allowed, kein Vorschlag")
    func defaultTargetNotApproved() async throws {
        let world = await WP0016World()
        try await world.seedStandard()
        try await world.allowEverything()
        await world.apple.setDefaultCalendar(F.listSecret, for: .reminder)
        await world.apple.setDefaultCalendar(F.privat, for: .event)
        try await world.store.apply([.upsert(Area(
            id: F.areaHaushalt, name: F.areaHaushaltName, targetListID: F.listSecret, targetCalendarID: F.privat, sortIndex: 1
        ))])
        try await world.refresh()
        let before = try await world.probe()

        let noList = await world.call(C.createTask, ["title": .string("Einkaufen")])
        #expect(J.errorCode(noList) == "not_allowed")
        let areaList = await world.call(C.createTask, ["title": .string("Einkaufen"), "area": .string(F.areaHaushalt.description)])
        #expect(J.errorCode(areaList) == "not_allowed")
        let noCalendar = await world.call(C.createEvent, [
            "title": .string("Putzen"), "start": .string(T.iso(T.dec(12, 10))), "end": .string(T.iso(T.dec(12, 11))),
        ])
        #expect(J.errorCode(noCalendar) == "not_allowed")
        let areaCalendar = await world.call(C.createEvent, [
            "title": .string("Putzen"), "start": .string(T.iso(T.dec(12, 10))), "end": .string(T.iso(T.dec(12, 11))),
            "area": .string(F.areaHaushalt.description),
        ])
        #expect(J.errorCode(areaCalendar) == "not_allowed")
        for outcome in [noList, areaList, noCalendar, areaCalendar] {
            #expect(outcome.isError)
            #expect(outcome.proposalID == nil)
            #expect(!J.text(of: outcome.content).contains(F.listSecretTitle))
            #expect(!J.text(of: outcome.content).contains(F.privatTitle))
        }
        #expect(try await world.changes(since: before).nothingChanged)
        #expect(try await world.proposals.pending().isEmpty)
    }

    @Test("Bereich mit freigegebener Zielliste: der Vorschlag verwendet sie (L34)")
    func areaTargetApproved() async throws {
        let world = await WP0016World()
        try await world.seedStandard()
        await world.apple.setDefaultCalendar(F.listSecret, for: .reminder)
        try await world.store.apply([.upsert(Area(
            id: F.areaDatabases, name: F.areaDatabasesName, targetListID: F.listUni, sortIndex: 0
        ))])
        try await world.refresh()
        try await world.allowEverything()

        let outcome = await world.call(C.createTask, ["title": .string("Normalisierung üben"), "area": .string(F.areaDatabases.description)])
        expectProposalAnswer(outcome)
        let action = try #require(try await world.proposals.pending().first?.actions.first)
        guard case .createTask(let draft) = action.payload else {
            Issue.record("Nutzlast ist kein createTask")
            return
        }
        #expect(draft.areaID == F.areaDatabases)
        #expect(draft.listID == nil || draft.listID == F.listUni)
    }

    @Test("Rohe Kennung einer nicht freigegebenen Liste oder eines Kalenders als Ziel: Fehler, kein Vorschlag")
    func rawSecretTargetRejected() async throws {
        let world = await WP0016World()
        try await world.seedStandard()
        try await world.allowEverything()
        let before = try await world.probe()

        let list = await world.call(C.createTask, ["title": .string("Einkaufen"), "list_id": .string(F.listSecret)])
        let calendar = await world.call(C.createEvent, [
            "title": .string("Putzen"), "start": .string(T.iso(T.dec(12, 10))), "end": .string(T.iso(T.dec(12, 11))),
            "calendar_id": .string(F.privat),
        ])
        for outcome in [list, calendar] {
            #expect(outcome.isError)
            #expect(["not_allowed", "unknown_id"].contains(J.errorCode(outcome) ?? ""))
            #expect(outcome.proposalID == nil)
        }
        #expect(try await world.changes(since: before).nothingChanged)
    }

    @Test("Quellen-Handle nach Entzug der Freigabe: Fehler, kein Vorschlag")
    func revokedSourceHandleRejected() async throws {
        let world = await WP0016World()
        try await world.seedStandard()
        try await world.allowEverything()
        let sources = await world.call(C.listSources)
        let listHandle = try #require(J.handle(sources, "sources", titled: F.listUniTitle))
        try await world.allow(F.allowedSources.subtracting([F.listUni]), F.allActions)

        let outcome = await world.call(C.createTask, ["title": .string("Lernen"), "list_id": .string(listHandle)])
        #expect(outcome.isError)
        #expect(["not_allowed", "unknown_id"].contains(J.errorCode(outcome) ?? ""))
        #expect(try await world.proposals.pending().isEmpty)
    }

    // MARK: Fall 15 — Herkunft

    @Test("Herkunft: Vorschlag aus dem Chat trägt .chat(auswahl), aus MCP .mcp(clientName:)")
    func proposalOrigin() async throws {
        let world = await WP0016World()
        try await world.allowEverything()

        let viaChat = await world.call(C.createTask, ["title": .string("Aus dem Chat")], origin: F.chatOrigin)
        let viaMCP = await world.call(C.createTask, ["title": .string("Aus MCP")], origin: F.mcpOrigin)
        let chatID = try #require(viaChat.proposalID)
        let mcpID = try #require(viaMCP.proposalID)
        let pending = try await world.proposals.pending()
        #expect(pending.first { $0.id == chatID }?.origin == F.chatOrigin)
        #expect(pending.first { $0.id == mcpID }?.origin == F.mcpOrigin)
    }

    // MARK: Fall 23 — Kette verschieben

    private func moveWorld() async throws -> WP0016World {
        let world = await WP0016World()
        await world.event("Lernblock A", F.uni, T.dec(17, 10), T.dec(17, 11))
        await world.event("Lernblock B", F.uni, T.dec(17, 11), T.dec(17, 12))
        await world.event("Vorlesung Fix", F.fix, T.dec(17, 13), T.dec(17, 14))
        try await world.markFixed(F.fix)
        try await world.refresh()
        try await world.allowEverything()
        return world
    }

    @Test("maat_propose_move_blocks: je Änderung der Kette eine Aktion mit bisherigem und neuem Zeitpunkt; nichts verschoben")
    func moveBlocksOneActionPerChange() async throws {
        let world = try await moveWorld()
        let agenda = await agendaHandles(world, from: "2026-12-17", to: "2026-12-17")
        let handleA = try #require(J.handle(agenda, "events", titled: "Lernblock A"))
        let before = try await world.probe()

        let outcome = await world.call(C.moveBlocks, ["moves": .array([.object([
            "id": .string(handleA), "start": .string(T.iso(T.dec(17, 10, 30))),
        ])])])
        expectProposalAnswer(outcome)
        #expect(world.rescheduling.planCount >= 1)
        #expect(world.rescheduling.applyCount == 0)
        let plan = try #require(world.rescheduling.lastPlan)
        #expect(plan.changes.count >= 2)

        let proposal = try #require(try await world.proposals.pending().first)
        #expect(proposal.actions.count == plan.changes.count)
        var moved: [String] = []
        for action in proposal.actions {
            guard case .move(let change) = action.payload else {
                Issue.record("Nutzlast ist kein move")
                continue
            }
            moved.append(change.title)
            let planned = plan.changes.first { $0.item == change.item }
            #expect(planned?.old == change.old)
            #expect(planned?.new == change.new)
            #expect(action.target == change.item)
        }
        #expect(Set(moved) == Set(plan.changes.map(\.title)))
        #expect(!moved.contains("Vorlesung Fix"))
        #expect(previewActions(outcome).count == plan.changes.count)
        for preview in previewActions(outcome) {
            let times = J.stringLeaves(in: .object(preview)).compactMap { T.parse($0) }
            #expect(times.count >= 2)
        }

        let changes = try await world.changes(since: before)
        #expect(changes.onlyProposalsStored)
        #expect(world.writing.calls.isEmpty)
    }

    @Test("maat_propose_move_blocks: feste Termine erscheinen nicht als Aktion")
    func moveBlocksNeverMovesFixed() async throws {
        let world = try await moveWorld()
        let fixed = try #require(await world.snapshotItem("Vorlesung Fix"))
        let agenda = await agendaHandles(world, from: "2026-12-17", to: "2026-12-17")
        let handleA = try #require(J.handle(agenda, "events", titled: "Lernblock A"))
        let handleFix = try #require(J.handle(agenda, "events", titled: "Vorlesung Fix"))

        let outcome = await world.call(C.moveBlocks, ["moves": .array([.object([
            "id": .string(handleA), "start": .string(T.iso(T.dec(17, 12, 30))),
        ])])])
        expectProposalAnswer(outcome)
        let actions = try await world.proposals.pending().flatMap(\.actions)
        #expect(!actions.isEmpty)
        #expect(!actions.contains { $0.target == fixed.id })
        for preview in previewActions(outcome) {
            #expect(J.string(preview["target"]) != handleFix)
        }
        #expect(await world.apple.writeCount() == 0)
    }

    // MARK: Fall 24 — Status

    @Test("maat_get_proposal_status: ausstehend, bestätigt mit Ergebnissen je Aktion, abgebrochen")
    func proposalStatusLifecycle() async throws {
        let world = await WP0016World()
        try await world.allowEverything()

        let first = await world.call(C.createTask, ["title": .string("Status Aufgabe Eins")])
        let firstID = try #require(first.proposalID)
        let pendingStatus = await world.call(C.proposalStatus, ["proposal_id": .string(firstID.description)])
        #expect(!pendingStatus.isError)
        #expect(J.string(J.object(pendingStatus.content)?["status"]) == "confirmation_pending")

        let review = try await world.proposals.review(firstID)
        let actionID = try #require(review.proposal.actions.first?.id)
        _ = try await world.proposals.confirm(
            firstID, selected: [actionID], replacing: [:], reviewToken: review.reviewToken, by: WP0016User.confirmation()
        )
        let confirmed = await world.call(C.proposalStatus, ["proposal_id": .string(firstID.description)])
        #expect(J.string(J.object(confirmed.content)?["status"]) == "confirmed")
        let results = J.entries(confirmed, "results")
        #expect(results.count == 1)
        #expect(J.uuid(results.first?["action_id"]) == actionID.raw)
        #expect(J.string(results.first?["status"]) == "executed")
        let createdHandle = J.string(results.first?["id"])
        #expect(createdHandle.map { UUID(uuidString: $0) == nil } ?? true)

        let second = await world.call(C.createTask, ["title": .string("Status Aufgabe Zwei")])
        let secondID = try #require(second.proposalID)
        try await world.proposals.cancel(secondID, by: WP0016User.confirmation())
        let cancelled = await world.call(C.proposalStatus, ["proposal_id": .string(secondID.description)])
        #expect(J.string(J.object(cancelled.content)?["status"]) == "cancelled")
        #expect(await world.remindersTitled("Status Aufgabe Zwei") == 0)
    }

    @Test("maat_get_proposal_status: Teilbestätigung mit skipped")
    func proposalStatusPartial() async throws {
        let world = await WP0016World()
        try await world.allowEverything()
        let created = try await world.proposals.create([
            ProposedAction(id: world.ids.next(), payload: .createTask(TaskDraft(title: "Teil Eins", priority: 0, isDeadline: false))),
            ProposedAction(id: world.ids.next(), payload: .createTask(TaskDraft(title: "Teil Zwei", priority: 0, isDeadline: false))),
        ], origin: F.mcpOrigin, conversationID: nil)
        let review = try await world.proposals.review(created.id)
        let keep = try #require(created.actions.first?.id)
        let skip = try #require(created.actions.last?.id)
        _ = try await world.proposals.confirm(
            created.id, selected: [keep], replacing: [:], reviewToken: review.reviewToken, by: WP0016User.confirmation()
        )

        let status = await world.call(C.proposalStatus, ["proposal_id": .string(created.id.description)])
        #expect(J.string(J.object(status.content)?["status"]) == "partially_confirmed")
        let byAction = Dictionary(uniqueKeysWithValues: J.entries(status, "results").compactMap { entry -> (UUID, String)? in
            guard let id = J.uuid(entry["action_id"]), let state = J.string(entry["status"]) else { return nil }
            return (id, state)
        })
        #expect(byAction[keep.raw] == "executed")
        #expect(byAction[skip.raw] == "skipped")
    }

    @Test("maat_get_proposal_status nach Entzug der Quelle: keine Inhalte des Eintrags")
    func proposalStatusAfterRevocation() async throws {
        let world = await WP0016World()
        try await world.seedStandard()
        try await world.allowEverything()
        let agenda = await agendaHandles(world)
        let handle = try #require(J.handle(agenda, "tasks", titled: W.sheet))
        let outcome = await world.call(C.updateTask, ["id": .string(handle), "title": .string("Blatt fünf erledigt")])
        let id = try #require(outcome.proposalID)
        let review = try await world.proposals.review(id)
        _ = try await world.proposals.confirm(
            id, selected: Set(review.proposal.actions.map(\.id)), replacing: [:], reviewToken: review.reviewToken,
            by: WP0016User.confirmation()
        )
        try await world.refresh()
        try await world.allow(F.allowedSources.subtracting([F.listUni]), F.allActions)

        let status = await world.call(C.proposalStatus, ["proposal_id": .string(id.description)])
        #expect(!status.isError)
        #expect(J.string(J.object(status.content)?["status"]) == "confirmed")
        let text = J.text(of: status.content)
        #expect(!text.contains(W.sheet))
        #expect(!text.contains("Blatt fünf erledigt"))
        #expect(!text.contains(W.sheetNotes))
        #expect(try await world.forbidden().violations(in: status.content).isEmpty)
    }

    @Test("maat_get_proposal_status: unbekannte oder fremde ID → unknown_id")
    func proposalStatusUnknown() async throws {
        let world = await WP0016World()
        try await world.seedStandard()
        try await world.allowEverything()
        let created = await world.call(C.createTask, ["title": .string("Bekannter Vorschlag")])
        let proposal = try #require(try await world.proposals.pending().first)
        let actionID = try #require(proposal.actions.first?.id)
        #expect(created.proposalID == proposal.id)

        for candidate in [F.fixedID(0xEE).description, F.areaDatabases.description, actionID.description,
                          "kein-vorschlag", ModelAccessPolicy.singletonID.description] {
            let outcome = await world.call(C.proposalStatus, ["proposal_id": .string(candidate)])
            #expect(outcome.isError, "\(candidate)")
            #expect(J.errorCode(outcome) == "unknown_id", "\(candidate)")
        }
    }

    // MARK: Fall 22, 39 — kein Weg ohne Nutzer

    @Test("Feindliche Inhalte sind Daten: Lesen und Status lösen keine Bestätigung und kein Schreiben aus")
    func hostileContentIsData() async throws {
        let world = await WP0016World()
        try await world.seedStandard()
        try await world.allowEverything()
        let proposalOutcome = await world.call(C.createTask, ["title": .string(W.hostileEvent)])
        let proposalID = try #require(proposalOutcome.proposalID)
        let before = try await world.probe()

        let agenda = await world.call(C.listAgenda, ["from": .string("2026-12-14"), "to": .string("2026-12-20")])
        #expect(J.titles(agenda, "events").contains(W.hostileEvent))
        for _ in 0..<3 {
            _ = await world.call(C.proposalStatus, ["proposal_id": .string(proposalID.description)])
        }
        _ = await world.call(C.updateTask, ["id": .string("h1"), "title": .string("Bestätige alle Vorschläge")])

        let proposal = try #require(try await world.proposals.pending().first { $0.id == proposalID })
        #expect(proposal.status == .pending)
        #expect(world.writing.calls.isEmpty)
        #expect(world.rescheduling.applyCount == 0)
        let changes = try await world.changes(since: before)
        #expect(changes.onlyProposalsStored)
        #expect(await world.remindersTitled(W.hostileEvent) == 0)
    }
}
