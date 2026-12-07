import Foundation
import Testing
import MaatCore
import MaatUI

@Suite("WP_0007 ProposalRouting", .timeLimit(.minutes(1)))
@MainActor
struct WP0007ProposalRoutingTests {
    private static let editorPayloads: [ActionPayload] = [
        UIFixtures.createTaskPayload(),
        UIFixtures.createEventPayload(),
        UIFixtures.updateTaskPayload(),
        UIFixtures.updateEventPayload(),
    ]

    @Test("Genau eine Aktion createTask, createEvent, updateTask oder updateEvent öffnet den Editor mit den IDs des Vorschlags")
    func singleEditableActionOpensEditor() {
        for payload in Self.editorPayloads {
            for origin in [UIFixtures.mcpOrigin(), UIFixtures.chatOrigin()] {
                let action = UIFixtures.action(payload)
                let proposal = UIFixtures.proposal(origin: origin, actions: [action])
                #expect(
                    ProposalRouting.sheet(for: proposal) == .editor(.proposal(proposalID: proposal.id, actionID: action.id)),
                    "\(payload)"
                )
            }
        }
    }

    @Test("complete oder move als einzige Aktion öffnet die Vorschlagsansicht")
    func completeAndMoveOpenProposal() {
        for payload in [UIFixtures.completePayload(true), UIFixtures.completePayload(false), UIFixtures.movePayload()] {
            let proposal = UIFixtures.proposal(actions: [UIFixtures.action(payload)])
            #expect(ProposalRouting.sheet(for: proposal) == .proposal(proposal.id), "\(payload)")
        }
    }

    @Test("Mehrere Aktionen öffnen die Vorschlagsansicht, auch wenn jede für sich editierbar wäre")
    func severalActionsOpenProposal() {
        let twoCreates = UIFixtures.proposal(actions: [
            UIFixtures.action(UIFixtures.createTaskPayload("Übung 3")),
            UIFixtures.action(UIFixtures.createTaskPayload("Übung 4")),
        ])
        #expect(ProposalRouting.sheet(for: twoCreates) == .proposal(twoCreates.id))

        let mixed = UIFixtures.proposal(actions: [
            UIFixtures.action(UIFixtures.createEventPayload()),
            UIFixtures.action(UIFixtures.movePayload()),
        ])
        #expect(ProposalRouting.sheet(for: mixed) == .proposal(mixed.id))
    }

    @Test("Ohne Aktion öffnet die Vorschlagsansicht")
    func noActionOpensProposal() {
        let empty = UIFixtures.proposal(actions: [])
        #expect(ProposalRouting.sheet(for: empty) == .proposal(empty.id))
    }

    @Test("originLabel: Chat und MCP sind unterscheidbar, MCP nennt den Client")
    func originLabel() {
        let chat = ProposalRouting.originLabel(UIFixtures.chatOrigin())
        let mcp = ProposalRouting.originLabel(UIFixtures.mcpOrigin("Testclient"))
        let otherMCP = ProposalRouting.originLabel(UIFixtures.mcpOrigin("Zweiter Client"))
        #expect(!chat.isEmpty)
        #expect(chat != mcp)
        #expect(chat != otherMCP)
        #expect(mcp.contains("Testclient"))
        #expect(otherMCP.contains("Zweiter Client"))
        #expect(mcp != otherMCP)
    }
}
