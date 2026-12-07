import Foundation
import MaatCore
import MaatFakes
import MaatUI

// Hilfen der WP_0018-Tests. Nur synthetische Daten, keine echten Geheimnisse.

/// Synthetische Werte der WP_0018-Tests.
enum WP0018Data {
    /// Offensichtlich erfundener Platzhalter für einen Anbieterschlüssel.
    static let secret = "sk-test-WP0018-SYNTHETISCH-0001"

    static let providerID = MaatID()
    static let otherProviderID = MaatID()

    static var selection: ModelSelection {
        ModelSelection(providerID: providerID, modelID: "testmodell-1")
    }

    static var otherSelection: ModelSelection {
        ModelSelection(providerID: otherProviderID, modelID: "testmodell-2")
    }

    static func url(_ text: String) -> URL {
        URL(string: text) ?? URL(fileURLWithPath: "/")
    }

    static func providerConfig(
        id: MaatID = providerID,
        kind: ProviderKind = .openAICompatible,
        name: String = "Testanbieter",
        baseURL: String = "http://192.168.1.20:11434"
    ) -> ProviderConfig {
        ProviderConfig(id: id, kind: kind, name: name, baseURL: url(baseURL))
    }

    static func original(_ title: String, calendarID: String = "liste-1") -> ItemValues {
        ItemValues(title: title, calendarID: calendarID)
    }

    static func updateTask(_ newTitle: String) -> ActionPayload {
        var patch = TaskPatch()
        patch.title = .set(newTitle)
        return .updateTask(patch)
    }

    static func updateEvent(_ newTitle: String) -> ActionPayload {
        var patch = EventPatch()
        patch.title = .set(newTitle)
        return .updateEvent(patch)
    }

    static func taskTarget(_ listID: String = "liste-1") -> PlanItemID {
        .apple(UIFixtures.appleKey(.reminder, calendarID: listID))
    }

    static func eventTarget(_ calendarID: String = "kalender-1") -> PlanItemID {
        .apple(UIFixtures.appleKey(.event, calendarID: calendarID))
    }
}

/// Ein Vorschlag mit drei Aktionen; die dritte ist laut Durchsicht nicht ausführbar.
struct WP0018ProposalCase {
    let updateID = MaatID()
    let createID = MaatID()
    let blockedID = MaatID()
    let proposal: Proposal
    let review: ProposalReview

    static let token = "review-token-A"

    init(origin: ToolOrigin = UIFixtures.mcpOrigin(), updateTitle: String = "Neues Thema", createTitle: String = "Lerngruppe") {
        let update = ProposedAction(
            id: updateID,
            target: WP0018Data.taskTarget(),
            original: WP0018Data.original("Altes Thema"),
            payload: WP0018Data.updateTask(updateTitle)
        )
        let create = UIFixtures.action(UIFixtures.createEventPayload(createTitle), id: createID)
        let blocked = ProposedAction(
            id: blockedID,
            target: WP0018Data.taskTarget("liste-gesperrt"),
            original: WP0018Data.original("Gesperrte Aufgabe", calendarID: "liste-gesperrt"),
            payload: .complete(true)
        )
        proposal = UIFixtures.proposal(origin: origin, actions: [update, create, blocked])
        review = ProposalReview(
            proposal: proposal,
            actions: [
                ActionReview(actionID: updateID, current: WP0018Data.original("Altes Thema"), isStale: false, conflicts: [], isExecutable: true),
                ActionReview(actionID: createID, current: nil, isStale: false, conflicts: [], isExecutable: true),
                ActionReview(
                    actionID: blockedID,
                    current: WP0018Data.original("Gesperrte Aufgabe", calendarID: "liste-gesperrt"),
                    isStale: false,
                    conflicts: [.readOnly(title: "Gesperrte Aufgabe")],
                    isExecutable: false
                ),
            ],
            reviewToken: Self.token
        )
    }

    /// Ergebnis von `confirm` mit den angegebenen Ergebnissen je Aktion.
    func outcome(status: ProposalStatus, _ results: [MaatID: ActionOutcome]) -> Proposal {
        var result = proposal
        result.status = status
        result.actions = proposal.actions.map { action in
            var action = action
            action.outcome = results[action.id]
            action.executedAt = results[action.id] == nil ? nil : UIFixtures.referenceDate
            return action
        }
        return result
    }
}

/// Merker für das Ende einer Task (MainActor).
@MainActor
final class WP0018Flag {
    private(set) var isSet = false

    func set() {
        isSet = true
    }
}

/// Text aller gespeicherten Eigenschaften eines Objekts (ohne in andere Objekte abzusteigen).
func wp0018StoredText(of object: AnyObject) -> String {
    Mirror(reflecting: object).children
        .map { String(reflecting: $0.value) }
        .joined(separator: "\n")
}
