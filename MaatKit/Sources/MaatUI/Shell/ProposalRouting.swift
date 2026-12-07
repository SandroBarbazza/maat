import Foundation
import MaatCore

/// Bestimmt, welches Fenster einen Vorschlag zeigt (S19: dasselbe Fenster wie die manuelle
/// Aktion). Unabhängig von der Herkunft.
public enum ProposalRouting {
    /// Genau eine Aktion `createTask`, `createEvent`, `updateTask` oder `updateEvent` öffnet
    /// den Editor mit diesem Vorschlag; alles andere (andere Arten, mehrere Aktionen, keine
    /// Aktion) öffnet die Vorschlagsansicht.
    public static func sheet(for proposal: Proposal) -> SheetRequest {
        guard proposal.actions.count == 1, let action = proposal.actions.first else {
            return .proposal(proposal.id)
        }
        switch action.payload {
        case .createTask, .createEvent, .updateTask, .updateEvent:
            return .editor(.proposal(proposalID: proposal.id, actionID: action.id))
        case .complete, .move:
            return .proposal(proposal.id)
        }
    }

    /// «Vorschlag aus dem Chat» bzw. «via MCP · <Client>».
    public static func originLabel(_ origin: ToolOrigin) -> String {
        switch origin {
        case .chat:
            return "Vorschlag aus dem Chat"
        case .mcp(let clientName):
            let name = clientName.trimmingCharacters(in: .whitespacesAndNewlines)
            return "via MCP · " + (name.isEmpty ? "MCP-Client" : name)
        }
    }
}
