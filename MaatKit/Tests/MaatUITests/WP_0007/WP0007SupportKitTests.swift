import Foundation
import Testing
import MaatCore
import MaatFakes
import MaatUI

/// Prüft den gemeinsamen Baukasten in `Support/`, auf den spätere UI-WPs bauen.
@Suite("WP_0007 Support: Doubles und Ströme", .timeLimit(.minutes(1)))
@MainActor
struct WP0007SupportKitTests {
    @Test("UITestEnvironment: jede Fassade der AppEnvironment ist das zugehörige Double")
    func environmentUsesDoubles() async throws {
        let world = UITestEnvironment(isDemo: true, startupIssue: "Hinweis")
        #expect(world.environment.isDemo)
        #expect(world.environment.startupIssue == "Hinweis")
        #expect(world.environment.clock.now() == UIFixtures.referenceDate)
        #expect(world.today == DayKey(year: 2026, month: 12, day: 7))

        _ = await world.environment.reading.snapshot()
        _ = try await world.environment.writing.createTask(TaskDraft(title: "Übung 3", priority: 0, isDeadline: false))
        _ = await world.environment.timer.state()
        _ = try await world.environment.time.report(TimeQuery())
        _ = try await world.environment.rescheduling.plan(MoveRequest(moves: []))
        _ = try await world.environment.proposals.pending()
        _ = try await world.environment.policy.policy()
        _ = await world.environment.chat.availability()
        _ = try await world.environment.providers.configs()
        _ = await world.environment.mcp.status()

        #expect(world.reading.calledMethods == [.snapshot])
        #expect(world.writing.calledMethods == [.createTask])
        #expect(world.timer.calledMethods == [.state])
        #expect(world.time.calledMethods == [.report])
        #expect(world.rescheduling.calledMethods == [.plan])
        #expect(world.proposals.calledMethods == [.pending])
        #expect(world.policy.calledMethods == [.policy])
        #expect(world.chat.calledMethods == [.availability])
        #expect(world.providers.calledMethods == [.configs])
        #expect(world.mcp.calledMethods == [.status])
        #expect(world.totalCallCount == 10)
    }

    @Test("Vorgaben: kein Modell, MCP aus, leere Freigabe, leerer Stand")
    func defaults() async throws {
        let world = UITestEnvironment()
        #expect(await world.chat.availability() == .notConfigured)
        #expect(await world.mcp.status() == .disabled)
        #expect(try await world.policy.policy().allowedActions.isEmpty)
        #expect(await world.reading.snapshot() == .empty)
        #expect(try await world.providers.selection() == nil)
        var failure: (any Error)?
        do {
            for try await _ in world.chat.send("Hallo", in: nil) {}
        } catch {
            failure = error
        }
        #expect(failure as? ModelProviderError == .notConfigured)
        #expect(world.chat.sentTexts == ["Hallo"])
    }

    @Test("Antworten und Fehler sind je Methode vorgebbar")
    func answersAndFailures() async throws {
        let world = UITestEnvironment()
        world.reading.accessAnswers = [.reminder: .denied]
        #expect(try await world.reading.requestAccess(.reminder) == .denied)
        #expect(try await world.reading.requestAccess(.event) == .fullAccess)
        #expect(world.reading.requestedAccess == [.reminder, .event])

        world.writing.fail(.saveArea, with: DoubleError("speichern"))
        let area = UIFixtures.area("Lerngruppe", sortIndex: 0)
        await #expect(throws: DoubleError("speichern")) {
            try await world.writing.saveArea(area)
        }
        #expect(world.writing.savedAreas == [area])
        world.writing.succeed(.saveArea)
        try await world.writing.saveArea(area)
        #expect(world.writing.count(.saveArea) == 2)

        let fixedID = PlanItemID.record(MaatID())
        world.writing.createTaskAnswer = fixedID
        #expect(try await world.writing.createTask(TaskDraft(title: "Übung 3", priority: 0, isDeadline: false)) == fixedID)

        world.writing.resetCalls()
        #expect(world.writing.calls.isEmpty)
    }

    @Test("onCall bildet eine Wirkung nach")
    func onCallHook() async throws {
        let world = UITestEnvironment()
        let reading = world.reading
        world.writing.onCall { call in
            if case .setCalendarFixed(let id, let fixed) = call {
                var snapshot = reading.snapshotValue
                if fixed { snapshot.fixedCalendarIDs.insert(id) } else { snapshot.fixedCalendarIDs.remove(id) }
                reading.snapshotValue = snapshot
            }
        }
        try await world.writing.setCalendarFixed(calendarID: "kalender-1", true)
        #expect(await world.reading.snapshot().fixedCalendarIDs == ["kalender-1"])
        #expect(world.writing.calls == [.setCalendarFixed(calendarID: "kalender-1", fixed: true)])
    }

    @Test("ControllableStream: abonnieren, liefern, beenden; jeder Aufruf ein eigener Strom")
    func controllableStream() async {
        let world = UITestEnvironment()
        let first = await world.reading.updates()
        let second = await world.reading.updates()
        #expect(world.reading.snapshots.activeSubscribers == 2)
        let snapshot = UIFixtures.snapshot(areas: [UIFixtures.area("Lerngruppe", sortIndex: 0)])
        #expect(world.reading.snapshots.yield(snapshot) == 2)
        world.reading.snapshots.finish()

        var firstValues: [PlanningSnapshot] = []
        for await value in first { firstValues.append(value) }
        var secondValues: [PlanningSnapshot] = []
        for await value in second { secondValues.append(value) }
        #expect(firstValues == [snapshot])
        #expect(secondValues == [snapshot])

        var late: [PlanningSnapshot] = []
        for await value in await world.reading.updates() { late.append(value) }
        #expect(late.isEmpty)
        #expect(world.reading.snapshots.subscriptionCount == 3)
    }

    @Test("ControllableStream: Abbruch des Abonnenten gibt den Strom frei")
    func streamCancellation() async {
        let world = UITestEnvironment()
        let proposals = world.proposals
        let consumer = Task {
            var count = 0
            for await _ in await proposals.updates() { count += 1 }
            return count
        }
        #expect(await proposals.pendingUpdates.waitForSubscribers(1))
        proposals.pendingUpdates.yield([])
        consumer.cancel()
        _ = await consumer.value
        #expect(await eventually { proposals.pendingUpdates.activeSubscribers == 0 })
    }

    @Test("ControllableThrowingStream: Chat im gesteuerten Modus liefert und endet mit Fehler")
    func controlledChat() async {
        let world = UITestEnvironment()
        world.chat.sendBehavior = .controlled
        let chat = world.chat
        let consumer = Task { () -> ([ChatUpdate], ModelProviderError?) in
            var updates: [ChatUpdate] = []
            do {
                for try await update in chat.send("Plane die Woche", in: nil) { updates.append(update) }
                return (updates, nil)
            } catch {
                return (updates, error as? ModelProviderError)
            }
        }
        #expect(await chat.replies.waitForSubscribers(1))
        chat.replies.yield(.textDelta("Gerne"))
        chat.replies.fail(ModelProviderError.rateLimited)
        let (updates, error) = await consumer.value
        #expect(updates == [.textDelta("Gerne")])
        #expect(error == .rateLimited)
    }

    @Test("CallGate hält einen Aufruf an, bis er geöffnet wird")
    func callGate() async throws {
        let world = UITestEnvironment()
        let gate = CallGate()
        world.writing.hold(.setCalendarFixed, at: gate)
        let writing = world.writing
        let call = Task { try await writing.setCalendarFixed(calendarID: "kalender-1", true) }
        #expect(await gate.waitForArrivals(1))
        #expect(gate.waitingCount == 1)
        gate.open()
        try await call.value
        #expect(gate.waitingCount == 0)
        #expect(writing.count(.setCalendarFixed) == 1)
    }

    @Test("Vorschlags-Double: Durchsicht und Bestätigung aus pendingValue")
    func proposalDouble() async throws {
        let world = UITestEnvironment()
        let action = UIFixtures.action(UIFixtures.createTaskPayload())
        let proposal = UIFixtures.proposal(actions: [action])
        world.proposals.pendingValue = [proposal]
        let review = try await world.proposals.review(proposal.id)
        #expect(review.proposal == proposal)
        #expect(review.actions.map(\.actionID) == [action.id])
        #expect(review.reviewToken == ProposalReviewingDouble.defaultReviewToken)
        await #expect(throws: MaatError.self) {
            try await world.proposals.review(MaatID())
        }
        #expect(world.proposals.decisionCount == 0)
    }

    @Test("Fixtures: Einträge, Kalender und Vorschläge sind in sich stimmig")
    func fixtures() {
        let task = UIFixtures.taskItem("Übung 3", listID: "liste-uni")
        #expect(task.entity == .reminder)
        #expect(task.reminder?.title == "Übung 3")
        #expect(task.calendarID == "liste-uni")
        #expect(task.kanban == .open)
        let start = UIFixtures.date(2026, 12, 8, 14)
        let event = UIFixtures.eventItem("Lerngruppe", start: start, end: start.addingTimeInterval(3_600))
        #expect(event.entity == .event)
        #expect(event.event?.start == start)
        #expect(event.kanban == nil)
        #expect(task.id != event.id)
        let calendar = UIFixtures.calendar("kalender-uni", allowsModifications: false)
        #expect(calendar.title == "kalender-uni")
        #expect(!calendar.allowsModifications)
        #expect(UIFixtures.date(2026, 12, 7, 8) == UIFixtures.referenceDate)
    }
}
