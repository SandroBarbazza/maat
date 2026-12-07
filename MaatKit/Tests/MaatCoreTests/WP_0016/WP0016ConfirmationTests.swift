import Foundation
import Testing
@_spi(UserInterface) import MaatCore
import MaatFakes

/// v1/WP_0016 — Prüfen, Bestätigen und Abbrechen von Vorschlägen (Fälle 16–21, 25, 26; L25, L37; P10).
@Suite("WP_0016 Bestätigung durch den Nutzer")
struct WP0016ConfirmationTests {
    private typealias C = WP0016Catalog
    private typealias F = WP0016Fixture
    private typealias J = WP0016JSON
    private typealias T = WP0016Time
    private typealias W = WP0016Titles

    private func task(_ world: WP0016World, _ title: String, list: String? = nil) -> ProposedAction {
        ProposedAction(id: world.ids.next(), payload: .createTask(TaskDraft(title: title, listID: list, priority: 0, isDeadline: false)))
    }

    private func isStale(_ result: Result<Proposal, any Error>) -> Bool {
        if case .failure(let error) = result, let maat = error as? MaatError, case .stale = maat { return true }
        return false
    }

    private func isInvalidInput(_ result: Result<Proposal, any Error>) -> Bool {
        if case .failure(let error) = result, let maat = error as? MaatError, case .invalidInput = maat { return true }
        return false
    }

    private func isFailed(_ outcome: ActionOutcome?) -> Bool {
        if case .failed = outcome { return true }
        return false
    }

    private func isExecuted(_ outcome: ActionOutcome?) -> Bool {
        if case .executed = outcome { return true }
        return false
    }

    private func confirmAll(_ world: WP0016World, _ id: MaatID, service: ProposalService? = nil) async throws -> Result<Proposal, any Error> {
        let service = service ?? world.proposals
        let review = try await service.review(id)
        return await WP0016User.confirm(service, id, selected: Set(review.proposal.actions.map(\.id)), token: review.reviewToken)
    }

    // MARK: create

    @Test("create speichert den Vorschlag als ausstehend und ändert sonst nichts")
    func createStoresPendingOnly() async throws {
        let world = await WP0016World()
        let before = try await world.probe()
        let created = try await world.proposals.create([task(world, "Nur gespeichert")], origin: F.mcpOrigin, conversationID: nil)

        #expect(created.status == .pending)
        #expect(created.origin == F.mcpOrigin)
        #expect(created.createdAt == world.clock.now())
        #expect(try await world.store.get(Proposal.self, id: created.id) == created)
        #expect(try await world.proposals.pending() == [created])
        let changes = try await world.changes(since: before)
        #expect(changes.onlyProposalsStored)
        #expect(changes.journalKinds == [.proposal])
        #expect(world.writing.calls.isEmpty)
    }

    // MARK: Fall 16 — Auswahl

    @Test("confirm führt genau die ausgewählten Aktionen aus; nicht ausgewählte sind skipped; partiallyConfirmed")
    func confirmSelection() async throws {
        let world = await WP0016World()
        let created = try await world.proposals.create(
            [task(world, "Auswahl Eins"), task(world, "Auswahl Zwei")], origin: F.mcpOrigin, conversationID: nil
        )
        let first = try #require(created.actions.first)
        let second = try #require(created.actions.last)
        let review = try await world.proposals.review(created.id)
        #expect(review.actions.count == 2)
        #expect(review.actions.allSatisfy { $0.isExecutable && !$0.isStale })

        let result = await WP0016User.confirm(world.proposals, created.id, selected: [first.id], token: review.reviewToken)
        let confirmed = try result.get()
        #expect(confirmed.status == .partiallyConfirmed)
        let firstAfter = confirmed.actions.first { $0.id == first.id }
        let secondAfter = confirmed.actions.first { $0.id == second.id }
        #expect(isExecuted(firstAfter?.outcome))
        if case .executed(let id)? = firstAfter?.outcome {
            if case .record? = id {} else { Issue.record("createTask liefert .record") }
        }
        #expect(firstAfter?.executedAt != nil)
        #expect(secondAfter?.outcome == .skipped)
        #expect(await world.remindersTitled("Auswahl Eins") == 1)
        #expect(await world.remindersTitled("Auswahl Zwei") == 0)
        #expect(world.writing.calls == ["createTask"])
        #expect(try await world.store.get(Proposal.self, id: created.id) == confirmed)
        #expect(try await world.proposals.pending().isEmpty)
    }

    @Test("confirm mit allen Aktionen: confirmed, alle ausgeführt")
    func confirmAllActions() async throws {
        let world = await WP0016World()
        let created = try await world.proposals.create(
            [task(world, "Alle Eins"), task(world, "Alle Zwei")], origin: F.mcpOrigin, conversationID: nil
        )
        let confirmed = try await confirmAll(world, created.id).get()
        #expect(confirmed.status == .confirmed)
        #expect(confirmed.actions.allSatisfy { isExecuted($0.outcome) && $0.executedAt != nil })
        #expect(await world.remindersTitled("Alle Eins") == 1)
        #expect(await world.remindersTitled("Alle Zwei") == 1)
    }

    // MARK: Fall 17 — genau einmal (P10)

    @Test("Genau einmal (P10): Vorschlag über das Werkzeug, zweites confirm erzeugt keine zweite Aufgabe")
    func confirmTwiceCreatesOnce() async throws {
        let world = await WP0016World()
        try await world.allowEverything()
        let outcome = await world.call(C.createTask, ["title": .string("Genau einmal Aufgabe")])
        let id = try #require(outcome.proposalID)
        #expect(await world.remindersTitled("Genau einmal Aufgabe") == 0)

        let review = try await world.proposals.review(id)
        let selected = Set(review.proposal.actions.map(\.id))
        let first = try await WP0016User.confirm(world.proposals, id, selected: selected, token: review.reviewToken).get()
        let writesAfterFirst = await world.apple.writeCount()
        let second = try await WP0016User.confirm(world.proposals, id, selected: selected, token: review.reviewToken).get()

        #expect(first.status == .confirmed)
        #expect(second == first)
        #expect(await world.remindersTitled("Genau einmal Aufgabe") == 1)
        #expect(await world.apple.writeCount() == writesAfterFirst)
        #expect(world.writing.calls == ["createTask"])
    }

    @Test("Genau einmal: zwei gleichzeitige confirm erzeugen keine zweite Aufgabe und keinen zweiten Termin")
    func concurrentConfirmCreatesOnce() async throws {
        let world = await WP0016World()
        let created = try await world.proposals.create([
            task(world, "Gleichzeitig Aufgabe"),
            ProposedAction(id: world.ids.next(), payload: .createEvent(EventPlanDraft(
                title: "Gleichzeitig Termin", start: T.dec(10, 10), end: T.dec(10, 11), isAllDay: false, isWorkBlock: false, tasks: []
            ))),
        ], origin: F.mcpOrigin, conversationID: nil)
        let review = try await world.proposals.review(created.id)
        let selected = Set(created.actions.map(\.id))
        let writesBefore = await world.apple.writeCount()

        async let first = WP0016User.confirm(world.proposals, created.id, selected: selected, token: review.reviewToken)
        async let second = WP0016User.confirm(world.proposals, created.id, selected: selected, token: review.reviewToken)
        let results = await [first, second]

        #expect(results.contains { if case .success = $0 { return true } else { return false } })
        #expect(await world.remindersTitled("Gleichzeitig Aufgabe") == 1)
        #expect(await world.eventsTitled("Gleichzeitig Termin") == 1)
        #expect(await world.apple.writeCount() - writesBefore == 2)
        #expect(world.writing.calls.sorted() == ["createEvent", "createTask"])
        let stored = try #require(try await world.store.get(Proposal.self, id: created.id))
        #expect(stored.status == .confirmed)
        #expect(stored.actions.allSatisfy { isExecuted($0.outcome) })
    }

    @Test("Genau einmal: Termin über das Werkzeug, zweimal bestätigt, ein Termin")
    func confirmEventTwiceCreatesOnce() async throws {
        let world = await WP0016World()
        try await world.allowEverything()
        let outcome = await world.call(C.createEvent, [
            "title": .string("Lernblock einmalig"), "start": .string(T.iso(T.dec(10, 10))), "end": .string(T.iso(T.dec(10, 11))),
        ])
        let id = try #require(outcome.proposalID)
        _ = try await confirmAll(world, id).get()
        let again = try await confirmAll(world, id)
        #expect((try? again.get().status) == .confirmed)
        #expect(await world.eventsTitled("Lernblock einmalig") == 1)
        #expect(world.writing.calls == ["createEvent"])
    }

    // MARK: Fall 18 — unterbrochene Aktion (L37)

    @Test("Unterbrochene Aktion (executedAt ohne Ergebnis): nicht wiederholt, failed(\"unterbrochen\")")
    func interruptedActionNotRepeated() async throws {
        let world = await WP0016World()
        let interrupted = ProposedAction(
            id: world.ids.next(), payload: .createTask(TaskDraft(title: "Unterbrochen Eins", priority: 0, isDeadline: false)),
            executedAt: T.dec(9, 7, 59)
        )
        let open = task(world, "Unterbrochen Zwei")
        let proposal = Proposal(id: world.ids.next(), origin: F.mcpOrigin, createdAt: T.dec(9, 7, 50), status: .pending,
                                actions: [interrupted, open])
        try await world.store.apply([.upsert(proposal)])

        let restarted = world.freshProposalService()
        let review = try await restarted.review(proposal.id)
        let result = try await WP0016User.confirm(
            restarted, proposal.id, selected: [interrupted.id, open.id], token: review.reviewToken
        ).get()

        let first = result.actions.first { $0.id == interrupted.id }
        let second = result.actions.first { $0.id == open.id }
        #expect(first?.outcome == .failed("unterbrochen"))
        #expect(isExecuted(second?.outcome))
        #expect(await world.remindersTitled("Unterbrochen Eins") == 0)
        #expect(await world.remindersTitled("Unterbrochen Zwei") == 1)
        #expect(world.writing.calls == ["createTask"])
        #expect(result.status != .pending)
    }

    // MARK: Fall 19 — veralteter Stand

    @Test("Veralteter Stand: Änderung von aussen nach der Prüfung → stale, nichts ausgeführt; review zeigt den neuen Stand")
    func staleTaskIsRejected() async throws {
        let world = await WP0016World()
        try await world.seedStandard()
        try await world.allowEverything()
        let agenda = await world.call(C.listAgenda, ["from": .string("2026-12-07"), "to": .string("2026-12-13")])
        let handle = try #require(J.handle(agenda, "tasks", titled: W.sheet))
        let key = try #require(await world.reminderKey(W.sheet))
        let outcome = await world.call(C.updateTask, ["id": .string(handle), "title": .string("Blatt Neu")])
        let id = try #require(outcome.proposalID)

        let review = try await world.proposals.review(id)
        let action = try #require(review.actions.first)
        #expect(action.current?.title == W.sheet)
        #expect(action.isStale == false)
        #expect(action.isExecutable)

        await world.renameExternally(key, to: "Extern umbenannt")
        try await world.refresh()
        let writesBefore = await world.apple.writeCount()

        let stale = await WP0016User.confirm(world.proposals, id, selected: [action.actionID], token: review.reviewToken)
        #expect(isStale(stale))
        #expect(world.writing.calls.isEmpty)
        #expect(await world.apple.writeCount() == writesBefore)
        #expect(await world.remindersTitled("Extern umbenannt") == 1)
        #expect(try await world.store.get(Proposal.self, id: id)?.status == .pending)
        #expect(try await world.store.get(Proposal.self, id: id)?.actions.allSatisfy { $0.executedAt == nil && $0.outcome == nil } == true)

        let fresh = try await world.proposals.review(id)
        #expect(fresh.actions.first?.current?.title == "Extern umbenannt")
        #expect(fresh.actions.first?.isStale == true)
        #expect(fresh.reviewToken != review.reviewToken)

        // Mit dem neuen Prüfstand entscheidet der Nutzer bewusst und die Änderung wird ausgeführt.
        let confirmed = try await WP0016User.confirm(world.proposals, id, selected: [action.actionID], token: fresh.reviewToken).get()
        #expect(isExecuted(confirmed.actions.first?.outcome))
        #expect(await world.remindersTitled("Blatt Neu") == 1)
    }

    @Test("Veralteter Stand bei Terminen: verschoben von aussen → stale; erfundener Prüfstand → stale")
    func staleEventAndForgedToken() async throws {
        let world = await WP0016World()
        try await world.seedStandard()
        try await world.allowEverything()
        let agenda = await world.call(C.listAgenda, ["from": .string("2026-12-14"), "to": .string("2026-12-20")])
        let handle = try #require(J.handle(agenda, "events", titled: W.mondayMeeting))
        let key = try #require(await world.eventKey(W.mondayMeeting))
        let outcome = await world.call(C.updateEvent, ["id": .string(handle), "title": .string("Meeting neu")])
        let id = try #require(outcome.proposalID)
        let review = try await world.proposals.review(id)
        let selected = Set(review.proposal.actions.map(\.id))

        let forged = await WP0016User.confirm(world.proposals, id, selected: selected, token: "gefälscht")
        #expect(isStale(forged))
        #expect(world.writing.calls.isEmpty)

        var patch = EventPatch()
        patch.start = .set(T.dec(14, 9))
        await world.apple.externalUpdateEvent(key, patch, span: .thisOccurrence)
        try await world.refresh()
        let stale = await WP0016User.confirm(world.proposals, id, selected: selected, token: review.reviewToken)
        #expect(isStale(stale))
        #expect(world.writing.calls.isEmpty)
        #expect(await world.eventsTitled(W.mondayMeeting) == 1)
        let fresh = try await world.proposals.review(id)
        #expect(fresh.actions.first?.isStale == true)
        #expect(fresh.actions.first?.current?.start == T.dec(14, 9))
    }

    @Test("review nennt Konflikte einer Zeitänderung auch mit Terminen nicht freigegebener Kalender")
    func reviewShowsConflictsAgainstAllCalendars() async throws {
        let world = await WP0016World()
        try await world.seedStandard()
        try await world.allowEverything()
        let agenda = await world.call(C.listAgenda, ["from": .string("2026-12-14"), "to": .string("2026-12-20")])
        let handle = try #require(J.handle(agenda, "events", titled: W.mondayMeeting))
        let outcome = await world.call(C.updateEvent, [
            "id": .string(handle), "start": .string(T.iso(T.dec(16, 10))), "end": .string(T.iso(T.dec(16, 11))),
        ])
        #expect(!J.text(of: outcome.content).contains(W.secretMeeting))
        let id = try #require(outcome.proposalID)

        let review = try await world.proposals.review(id)
        let conflicts = review.actions.first?.conflicts ?? []
        #expect(!conflicts.isEmpty)
        #expect(conflicts.contains { conflict in
            if case .overlap(_, let interval, _) = conflict {
                return interval.intersects(DateInterval(start: T.dec(16, 10), end: T.dec(16, 11)))
            }
            return false
        })
    }

    // MARK: Fall 20 — replacing

    @Test("replacing: geänderte Nutzlast wird ausgeführt")
    func replacingSameKind() async throws {
        let world = await WP0016World()
        let created = try await world.proposals.create([task(world, "Entwurf A")], origin: F.mcpOrigin, conversationID: nil)
        let action = try #require(created.actions.first)
        let review = try await world.proposals.review(created.id)
        let replacement = ActionPayload.createTask(TaskDraft(title: "Ersetzt B", priority: 0, isDeadline: false))

        let result = await WP0016User.confirm(
            world.proposals, created.id, selected: [action.id], token: review.reviewToken, replacing: [action.id: replacement]
        )
        let confirmed = try result.get()
        #expect(isExecuted(confirmed.actions.first?.outcome))
        #expect(await world.remindersTitled("Ersetzt B") == 1)
        #expect(await world.remindersTitled("Entwurf A") == 0)
    }

    @Test("replacing mit Nutzlast anderer Art: invalidInput, nichts ausgeführt")
    func replacingOtherKind() async throws {
        let world = await WP0016World()
        let created = try await world.proposals.create([task(world, "Entwurf C")], origin: F.mcpOrigin, conversationID: nil)
        let action = try #require(created.actions.first)
        let review = try await world.proposals.review(created.id)

        let result = await WP0016User.confirm(
            world.proposals, created.id, selected: [action.id], token: review.reviewToken, replacing: [action.id: .complete(true)]
        )
        #expect(isInvalidInput(result))
        #expect(world.writing.calls.isEmpty)
        #expect(await world.apple.writeCount() == 0)
        let stored = try #require(try await world.store.get(Proposal.self, id: created.id))
        #expect(stored.status == .pending)
        #expect(stored.actions.allSatisfy { $0.executedAt == nil && $0.outcome == nil })
    }

    // MARK: Fall 21 — Abbruch

    @Test("cancel: Status cancelled, nichts ausgeführt; späteres confirm führt nichts aus")
    func cancelExecutesNothing() async throws {
        let world = await WP0016World()
        let created = try await world.proposals.create([task(world, "Abgebrochen")], origin: F.mcpOrigin, conversationID: nil)
        let review = try await world.proposals.review(created.id)

        try await world.proposals.cancel(created.id, by: UserConfirmation())
        let stored = try #require(try await world.store.get(Proposal.self, id: created.id))
        #expect(stored.status == .cancelled)
        #expect(try await world.proposals.pending().isEmpty)

        let later = await WP0016User.confirm(
            world.proposals, created.id, selected: Set(created.actions.map(\.id)), token: review.reviewToken
        )
        if case .success(let proposal) = later {
            #expect(proposal.status == .cancelled)
            #expect(proposal == stored)
        }
        #expect(world.writing.calls.isEmpty)
        #expect(await world.apple.writeCount() == 0)
        #expect(await world.remindersTitled("Abgebrochen") == 0)
        #expect(try await world.store.get(Proposal.self, id: created.id)?.status == .cancelled)
    }

    // MARK: Fall 25 — Fehlschlag einer Aktion

    @Test("Fehlschlag einer Aktion (schreibgeschützte Liste): failed, die übrigen ausgewählten werden ausgeführt")
    func failingActionDoesNotStopOthers() async throws {
        let world = await WP0016World()
        let created = try await world.proposals.create(
            [task(world, "Fehlschlag Schreibschutz", list: F.listRO), task(world, "Erfolg Normal")],
            origin: F.mcpOrigin, conversationID: nil
        )
        let failing = try #require(created.actions.first)
        let working = try #require(created.actions.last)

        let result = try await confirmAll(world, created.id).get()
        #expect(isFailed(result.actions.first { $0.id == failing.id }?.outcome))
        #expect(isExecuted(result.actions.first { $0.id == working.id }?.outcome))
        #expect(await world.remindersTitled("Erfolg Normal") == 1)
        #expect(await world.remindersTitled("Fehlschlag Schreibschutz") == 0)
        #expect(result.status != .pending)
        #expect(result.status != .cancelled)
    }

    // MARK: Fall 26, L25 — Beständigkeit

    @Test("Vorschläge überstehen einen Neustart und bleiben ausstehend; danach bestätigbar")
    func proposalsSurviveRestart() async throws {
        let world = await WP0016World()
        let created = try await world.proposals.create([task(world, "Nach Neustart")], origin: F.chatOrigin, conversationID: nil)

        let restarted = world.freshProposalService()
        let pending = try await restarted.pending()
        #expect(pending == [created])
        let confirmed = try await confirmAll(world, created.id, service: restarted).get()
        #expect(confirmed.status == .confirmed)
        #expect(await world.remindersTitled("Nach Neustart") == 1)
    }

    @Test("Vorschläge verfallen nicht (L25); pending listet die neuesten zuerst")
    func proposalsDoNotExpireAndAreNewestFirst() async throws {
        let world = await WP0016World()
        let older = try await world.proposals.create([task(world, "Älter")], origin: F.mcpOrigin, conversationID: nil)
        world.clock.advance(60)
        let newer = try await world.proposals.create([task(world, "Neuer")], origin: F.mcpOrigin, conversationID: nil)
        world.clock.advance(90 * 86_400)

        let pending = try await world.proposals.pending()
        #expect(pending.map(\.id) == [newer.id, older.id])
        #expect(pending.allSatisfy { $0.status == .pending })
        let confirmed = try await confirmAll(world, older.id).get()
        #expect(confirmed.status == .confirmed)
    }

    @Test("updates() meldet ausstehende Vorschläge nach create")
    func updatesReportPending() async throws {
        let world = await WP0016World()
        let stream = await world.proposals.updates()
        let waiter = Task { () -> Bool in
            for await list in stream where list.contains(where: { $0.status == .pending }) {
                return true
            }
            return false
        }
        let guardTask = Task {
            try? await Task.sleep(for: .seconds(20))
            waiter.cancel()
        }
        _ = try await world.proposals.create([task(world, "Gemeldet")], origin: F.mcpOrigin, conversationID: nil)
        let seen = await waiter.value
        guardTask.cancel()
        #expect(seen)
    }

    // MARK: Ausführung über die Fachschicht

    @Test("Ausführung: update über PlanningWriting, complete über setCompleted, move über Rescheduling.apply")
    func executionPaths() async throws {
        let world = await WP0016World()
        await world.event("Lernblock A", F.uni, T.dec(17, 10), T.dec(17, 11))
        await world.event("Lernblock B", F.uni, T.dec(17, 11), T.dec(17, 12))
        await world.reminder("Abzuhaken", due: T.dayDue(17))
        try await world.refresh()
        try await world.allowEverything()
        let agenda = await world.call(C.listAgenda, ["from": .string("2026-12-17"), "to": .string("2026-12-17")])
        let blockA = try #require(J.handle(agenda, "events", titled: "Lernblock A"))
        let blockB = try #require(J.handle(agenda, "events", titled: "Lernblock B"))
        let todo = try #require(J.handle(agenda, "tasks", titled: "Abzuhaken"))

        let update = await world.call(C.updateEvent, ["id": .string(blockB), "title": .string("Lernblock B neu")])
        let complete = await world.call(C.updateTask, ["id": .string(todo), "completed": .bool(true)])
        let move = await world.call(C.moveBlocks, ["moves": .array([.object([
            "id": .string(blockA), "start": .string(T.iso(T.dec(17, 8))),
        ])])])
        #expect(world.writing.calls.isEmpty)
        #expect(world.rescheduling.applyCount == 0)

        _ = try await confirmAll(world, try #require(update.proposalID)).get()
        #expect(world.writing.calls == ["updateEvent"])
        #expect(await world.eventsTitled("Lernblock B neu") == 1)

        try await world.refresh()
        _ = try await confirmAll(world, try #require(complete.proposalID)).get()
        #expect(world.writing.calls == ["updateEvent", "setCompleted"])
        #expect(await world.apple.storedReminders().first { $0.title == "Abzuhaken" }?.isCompleted == true)

        try await world.refresh()
        let moved = try await confirmAll(world, try #require(move.proposalID)).get()
        #expect(world.rescheduling.applyCount == 1)
        #expect(world.writing.calls == ["updateEvent", "setCompleted"])
        #expect(moved.actions.allSatisfy { isExecuted($0.outcome) })
        #expect(await world.apple.storedEvents().first { $0.title == "Lernblock A" }?.start == T.dec(17, 8))
    }
}
