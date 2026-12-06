import Foundation
import Testing
import MaatCore
import MaatFakes
import MaatUI

/// Ein Vorschlag mit genau einer Aktion.
private func wp0007Proposal(_ payload: ActionPayload, origin: ToolOrigin) -> (Proposal, ProposedAction) {
    let action = UIFixtures.action(payload)
    return (UIFixtures.proposal(origin: origin, actions: [action]), action)
}

@Suite("WP_0007 ShellModel: eintreffende Vorschläge (S19)", .timeLimit(.minutes(1)))
@MainActor
struct WP0007ProposalArrivalTests {
    private struct Setup {
        let world: UITestEnvironment
        let navigation: NavigationModel
        let shell: ShellModel
    }

    private func makeSetup() -> Setup {
        let world = UITestEnvironment()
        let navigation = world.makeNavigation()
        let shell = ShellModel(environment: world.environment, navigation: navigation)
        return Setup(world: world, navigation: navigation, shell: shell)
    }

    @Test("Zähler entspricht den ausstehenden Vorschlägen")
    func counterFollowsPending() async {
        let setup = makeSetup()
        let (first, _) = wp0007Proposal(UIFixtures.createTaskPayload(), origin: UIFixtures.chatOrigin())
        let (second, _) = wp0007Proposal(UIFixtures.completePayload(), origin: UIFixtures.chatOrigin())
        let (third, _) = wp0007Proposal(UIFixtures.createEventPayload(), origin: UIFixtures.chatOrigin())
        setup.shell.apply(pending: [first, second, third])
        #expect(setup.shell.pendingProposalCount == 3)
        setup.shell.apply(pending: [second])
        #expect(setup.shell.pendingProposalCount == 1)
        setup.shell.apply(pending: [])
        #expect(setup.shell.pendingProposalCount == 0)
        #expect(setup.world.proposals.decisionCount == 0)
    }

    @Test("Die erste Lieferung öffnet nichts, auch mit einem MCP-Vorschlag")
    func firstDeliveryOpensNothing() async {
        let setup = makeSetup()
        let (proposal, _) = wp0007Proposal(UIFixtures.createTaskPayload(), origin: UIFixtures.mcpOrigin())
        setup.shell.apply(pending: [proposal])
        await settle()
        #expect(setup.navigation.sheet == nil)
        #expect(setup.shell.pendingProposalCount == 1)
        #expect(setup.world.proposals.decisionCount == 0)
    }

    @Test("Ein danach neuer MCP-Vorschlag mit einer Anlegeaktion öffnet den Editor bei leerem Sheet")
    func newMCPProposalOpensEditor() async {
        let setup = makeSetup()
        setup.shell.apply(pending: [])
        let (proposal, action) = wp0007Proposal(UIFixtures.createTaskPayload(), origin: UIFixtures.mcpOrigin("Testclient"))
        setup.shell.apply(pending: [proposal])
        let expected = SheetRequest.editor(.proposal(proposalID: proposal.id, actionID: action.id))
        #expect(await eventually { setup.navigation.sheet == expected })
        #expect(setup.navigation.sheet == ProposalRouting.sheet(for: proposal))
        #expect(setup.shell.pendingProposalCount == 1)
        #expect(setup.world.proposals.decisionCount == 0)
    }

    @Test("Neuer MCP-Vorschlag mit mehreren Aktionen oder einer Verschiebung öffnet die Vorschlagsansicht")
    func newMCPProposalOpensProposalSheet() async {
        let setup = makeSetup()
        setup.shell.apply(pending: [])
        let several = UIFixtures.proposal(
            origin: UIFixtures.mcpOrigin(),
            actions: [UIFixtures.action(UIFixtures.createTaskPayload()), UIFixtures.action(UIFixtures.createTaskPayload("Übung 4"))]
        )
        setup.shell.apply(pending: [several])
        #expect(await eventually { setup.navigation.sheet == .proposal(several.id) })

        setup.navigation.sheet = nil
        let (move, _) = wp0007Proposal(UIFixtures.movePayload(), origin: UIFixtures.mcpOrigin())
        setup.shell.apply(pending: [several, move])
        #expect(await eventually { setup.navigation.sheet == .proposal(move.id) })
        #expect(setup.shell.pendingProposalCount == 2)
        #expect(setup.world.proposals.decisionCount == 0)
    }

    @Test("Bei offenem Sheet bleibt es beim Zähler")
    func openSheetIsKept() async {
        let setup = makeSetup()
        setup.shell.apply(pending: [])
        let open = SheetRequest.editor(.newTask(NewTaskSeed()))
        setup.navigation.sheet = open
        let (proposal, _) = wp0007Proposal(UIFixtures.createEventPayload(), origin: UIFixtures.mcpOrigin())
        setup.shell.apply(pending: [proposal])
        await settle()
        #expect(setup.navigation.sheet == open)
        #expect(setup.shell.pendingProposalCount == 1)
        #expect(setup.world.proposals.decisionCount == 0)
    }

    @Test("Ein neuer Vorschlag aus dem Chat öffnet nichts")
    func chatOriginOpensNothing() async {
        let setup = makeSetup()
        setup.shell.apply(pending: [])
        let (proposal, _) = wp0007Proposal(UIFixtures.createTaskPayload(), origin: UIFixtures.chatOrigin())
        setup.shell.apply(pending: [proposal])
        await settle()
        #expect(setup.navigation.sheet == nil)
        #expect(setup.shell.pendingProposalCount == 1)
        #expect(setup.world.proposals.decisionCount == 0)
    }

    @Test("Ein bereits bekannter Vorschlag öffnet nichts: aus der ersten Lieferung")
    func knownFromFirstDeliveryOpensNothing() async {
        let setup = makeSetup()
        let (proposal, _) = wp0007Proposal(UIFixtures.updateTaskPayload(), origin: UIFixtures.mcpOrigin())
        setup.shell.apply(pending: [proposal])
        setup.shell.apply(pending: [proposal])
        await settle()
        #expect(setup.navigation.sheet == nil)
        #expect(setup.shell.pendingProposalCount == 1)
        #expect(setup.world.proposals.decisionCount == 0)
    }

    @Test("Ein bereits bekannter Vorschlag öffnet nach dem Schliessen des Sheets nicht erneut")
    func knownAfterDismissOpensNothing() async {
        let setup = makeSetup()
        setup.shell.apply(pending: [])
        let (proposal, action) = wp0007Proposal(UIFixtures.updateEventPayload(), origin: UIFixtures.mcpOrigin())
        setup.shell.apply(pending: [proposal])
        #expect(await eventually {
            setup.navigation.sheet == .editor(.proposal(proposalID: proposal.id, actionID: action.id))
        })
        setup.navigation.sheet = nil
        setup.shell.apply(pending: [proposal])
        await settle()
        #expect(setup.navigation.sheet == nil)
        #expect(setup.shell.pendingProposalCount == 1)
        #expect(setup.world.proposals.decisionCount == 0)
    }

    @Test("start(): erste Lieferung aus proposals.updates() öffnet nichts, ein danach neuer MCP-Vorschlag öffnet sein Sheet")
    func startRoutesNewMCPProposals() async {
        let setup = makeSetup()
        let world = setup.world
        let (known, _) = wp0007Proposal(UIFixtures.createTaskPayload(), origin: UIFixtures.mcpOrigin())
        // Lesen und Strom zeigen denselben Stand.
        world.proposals.pendingValue = [known]
        let task = Task { await setup.shell.start() }
        #expect(await world.proposals.pendingUpdates.waitForSubscribers(1))

        world.proposals.pendingUpdates.yield([known])
        #expect(await eventually { setup.shell.pendingProposalCount == 1 })
        await settle()
        #expect(setup.navigation.sheet == nil)

        let (arriving, action) = wp0007Proposal(UIFixtures.createEventPayload(), origin: UIFixtures.mcpOrigin("Zweiter Client"))
        world.proposals.pendingValue = [known, arriving]
        world.proposals.pendingUpdates.yield([known, arriving])
        #expect(await eventually {
            setup.navigation.sheet == .editor(.proposal(proposalID: arriving.id, actionID: action.id))
        })
        #expect(setup.shell.pendingProposalCount == 2)

        task.cancel()
        await task.value
        #expect(world.proposals.decisionCount == 0)
        #expect(world.proposals.count(.confirm) == 0)
        #expect(world.proposals.count(.cancel) == 0)
    }
}
