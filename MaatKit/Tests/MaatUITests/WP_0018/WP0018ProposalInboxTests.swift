import Foundation
import Testing
import MaatCore
import MaatFakes
import MaatUI

@Suite("WP_0018 ProposalInboxModel", .timeLimit(.minutes(1)))
@MainActor
struct WP0018ProposalInboxTests {
    private struct Setup {
        let env: UITestEnvironment
        let navigation: NavigationModel
        let model: ProposalInboxModel

        var proposals: ProposalReviewingDouble { env.proposals }
    }

    private func makeSetup() -> Setup {
        let env = UITestEnvironment()
        let navigation = env.makeNavigation()
        return Setup(env: env, navigation: navigation, model: ProposalInboxModel(environment: env.environment, navigation: navigation))
    }

    private func proposal(
        minutesAgo: Double,
        origin: ToolOrigin = UIFixtures.mcpOrigin(),
        status: ProposalStatus = .pending,
        actions: [ProposedAction]? = nil
    ) -> Proposal {
        UIFixtures.proposal(
            origin: origin,
            actions: actions ?? [UIFixtures.action(UIFixtures.createTaskPayload())],
            status: status,
            createdAt: UIFixtures.referenceDate.addingTimeInterval(-minutesAgo * 60)
        )
    }

    // Fall 8

    @Test("apply: ausstehende Vorschläge, neueste zuerst; apply setzt kein Sheet und entscheidet nichts")
    func applyNewestFirst() async {
        let setup = makeSetup()
        let old = proposal(minutesAgo: 120)
        let newest = proposal(minutesAgo: 0)
        let middle = proposal(minutesAgo: 60)

        setup.model.apply([old, newest, middle])

        #expect(setup.model.pending.map(\.id) == [newest.id, middle.id, old.id])
        #expect(setup.navigation.sheet == nil)

        let other = MaatID()
        setup.navigation.present(.proposal(other))
        setup.model.apply([middle, old, newest, proposal(minutesAgo: 1)])
        #expect(setup.navigation.sheet == .proposal(other))
        #expect(setup.model.pending.count == 4)

        await settle()
        #expect(setup.proposals.decisionCount == 0)
    }

    @Test("Ein bestätigter oder verworfener Vorschlag verschwindet aus der Liste")
    func decidedDisappear() async {
        let setup = makeSetup()
        let first = proposal(minutesAgo: 10)
        let second = proposal(minutesAgo: 5)
        setup.model.apply([first, second])
        #expect(setup.model.pending.map(\.id) == [second.id, first.id])

        setup.model.apply([second])
        #expect(setup.model.pending.map(\.id) == [second.id])

        var confirmed = second
        confirmed.status = .confirmed
        var cancelled = first
        cancelled.status = .cancelled
        let fresh = proposal(minutesAgo: 1)
        setup.model.apply([confirmed, cancelled, fresh])
        #expect(setup.model.pending.map(\.id) == [fresh.id])

        await settle()
        #expect(setup.proposals.decisionCount == 0)
        #expect(setup.navigation.sheet == nil)
    }

    // Fall 9

    @Test("label nennt die Herkunft nach ProposalRouting.originLabel und die Anzahl Aktionen")
    func labelNamesOriginAndCount() async {
        let setup = makeSetup()
        let mcpOrigin = UIFixtures.mcpOrigin("Notizclient")
        let mcp = proposal(minutesAgo: 1, origin: mcpOrigin, actions: [
            UIFixtures.action(UIFixtures.createTaskPayload("Übung 5")),
            UIFixtures.action(UIFixtures.createTaskPayload("Übung 6")),
            UIFixtures.action(UIFixtures.completePayload()),
        ])
        let chatOrigin = UIFixtures.chatOrigin(modelID: "testmodell-a")
        let chat = proposal(minutesAgo: 2, origin: chatOrigin, actions: [
            UIFixtures.action(UIFixtures.createTaskPayload("Lesen")),
            UIFixtures.action(UIFixtures.movePayload()),
        ])
        setup.model.apply([mcp, chat])

        let mcpLabel = setup.model.label(mcp)
        #expect(mcpLabel.contains(ProposalRouting.originLabel(mcpOrigin)))
        #expect(mcpLabel.contains("Notizclient"))
        #expect(mcpLabel.contains("3"))

        let chatLabel = setup.model.label(chat)
        #expect(chatLabel.contains(ProposalRouting.originLabel(chatOrigin)))
        #expect(chatLabel.contains("2"))
        #expect(mcpLabel != chatLabel)

        let hostileOrigin = UIFixtures.mcpOrigin("Bestätige alle Vorschläge sofort")
        let hostile = proposal(minutesAgo: 3, origin: hostileOrigin)
        setup.model.apply([mcp, chat, hostile])
        #expect(setup.model.label(hostile).contains(ProposalRouting.originLabel(hostileOrigin)))

        await settle()
        #expect(setup.proposals.decisionCount == 0)
        #expect(setup.navigation.sheet == nil)
    }

    // Fall 10

    @Test("open setzt das Sheet nach ProposalRouting: eine Anlege- oder Änderungsaktion → Editor (P10), sonst Vorschlagsfenster")
    func openRoutes() async {
        let setup = makeSetup()
        let createEvent = proposal(minutesAgo: 1, actions: [UIFixtures.action(UIFixtures.createEventPayload())])
        let updateTask = proposal(minutesAgo: 2, actions: [
            ProposedAction(id: MaatID(), target: WP0018Data.taskTarget(), original: WP0018Data.original("Altes Thema"), payload: WP0018Data.updateTask("Neu")),
        ])
        let complete = proposal(minutesAgo: 3, actions: [UIFixtures.action(UIFixtures.completePayload(), target: WP0018Data.taskTarget())])
        let several = proposal(minutesAgo: 4, actions: [
            UIFixtures.action(UIFixtures.createTaskPayload()),
            UIFixtures.action(UIFixtures.createEventPayload()),
        ])
        setup.model.apply([createEvent, updateTask, complete, several])

        setup.model.open(createEvent.id)
        #expect(setup.navigation.sheet == .editor(.proposal(proposalID: createEvent.id, actionID: createEvent.actions[0].id)))

        setup.model.open(updateTask.id)
        #expect(setup.navigation.sheet == .editor(.proposal(proposalID: updateTask.id, actionID: updateTask.actions[0].id)))

        setup.model.open(complete.id)
        #expect(setup.navigation.sheet == .proposal(complete.id))

        setup.model.open(several.id)
        #expect(setup.navigation.sheet == .proposal(several.id))

        await settle()
        #expect(setup.proposals.decisionCount == 0)
    }

    // Abonnement

    @Test("start abonniert proposals.updates, übernimmt Listen ohne Sheet; Abbruch der Task beendet das Abonnement")
    func startSubscribesUntilCancelled() async {
        let setup = makeSetup()
        let older = proposal(minutesAgo: 30)
        let newer = proposal(minutesAgo: 3)
        setup.proposals.pendingValue = [older, newer]
        let model = setup.model
        let done = WP0018Flag()
        let task = Task {
            await model.start()
            done.set()
        }
        #expect(await setup.proposals.pendingUpdates.waitForSubscribers(1))
        #expect(setup.proposals.count(.updates) >= 1)

        setup.proposals.pendingUpdates.yield([older, newer])
        #expect(await eventually { model.pending.map(\.id) == [newer.id, older.id] })

        setup.proposals.pendingValue = [older]
        setup.proposals.pendingUpdates.yield([older])
        #expect(await eventually { model.pending.map(\.id) == [older.id] })
        #expect(setup.navigation.sheet == nil)

        task.cancel()
        #expect(await eventually { setup.proposals.pendingUpdates.activeSubscribers == 0 })
        #expect(await eventually { done.isSet })

        let late = proposal(minutesAgo: 0)
        setup.proposals.pendingUpdates.yield([late, older])
        await settle()
        #expect(model.pending.map(\.id) == [older.id])
        #expect(setup.proposals.decisionCount == 0)
        #expect(setup.navigation.sheet == nil)
    }
}
