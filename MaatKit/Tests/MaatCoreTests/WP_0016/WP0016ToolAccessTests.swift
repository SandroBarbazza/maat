import Foundation
import Testing
import MaatCore
import MaatFakes

/// v1/WP_0016 — Werkzeugkatalog und Freigaben als Obergrenze (Fälle 1, 2, 22, 27; C12 Namen und Schemas).
@Suite("WP_0016 Werkzeugkatalog und Freigaben")
struct WP0016ToolAccessTests {
    private typealias C = WP0016Catalog
    private typealias F = WP0016Fixture
    private typealias J = WP0016JSON

    // MARK: Fall 1 — leere Freigabe

    @Test("Leere Freigabe: tools() enthält nur maat_get_context")
    func emptyPolicyListsOnlyContext() async throws {
        let world = await WP0016World()
        try await world.seedStandard()

        let names = await world.gateway.tools().map(\.name)
        #expect(names == [C.getContext])
    }

    @Test("Leere Freigabe: jeder andere Aufruf liefert not_allowed ohne Inhalt und ohne Änderung")
    func emptyPolicyDeniesEveryOtherTool() async throws {
        let world = await WP0016World()
        try await world.seedStandard()
        let before = try await world.probe()

        for name in C.all where name != C.getContext {
            let outcome = await world.callRaw(name, C.sampleArguments(name))
            #expect(outcome.isError, "\(name)")
            #expect(J.errorCode(outcome) == "not_allowed", "\(name)")
            #expect(outcome.proposalID == nil, "\(name)")
            #expect(outcome.sourceTags.isEmpty, "\(name)")
            let text = J.text(of: outcome.content)
            for title in WP0016Titles.allTitles {
                #expect(!text.contains(title), "\(name)")
            }
        }

        let changes = try await world.changes(since: before)
        #expect(changes.nothingChanged)
        #expect(try await world.proposals.pending().isEmpty)
        #expect(world.writing.calls.isEmpty)
    }

    @Test("Leere Freigabe: maat_get_context bleibt aufrufbar")
    func emptyPolicyContextStillWorks() async throws {
        let world = await WP0016World()
        let outcome = await world.call(C.getContext)
        #expect(!outcome.isError)
        #expect(J.string(J.object(outcome.content)?["today"]) == "2026-12-09")
    }

    // MARK: Fall 2 — je Werkzeug

    @Test("Ohne seine Freigabe: Werkzeug nicht gelistet, Aufruf not_allowed, kein Vorschlag",
          arguments: WP0016Catalog.all.filter { $0 != WP0016Catalog.getContext })
    func toolWithheldWithoutItsAction(name: String) async throws {
        let world = await WP0016World()
        try await world.seedStandard()
        let withheld = try #require(C.withheld[name])
        try await world.allow(F.allowedSources, F.allActions.subtracting(withheld))
        let before = try await world.probe()

        #expect(!(await world.toolNames()).contains(name))
        let outcome = await world.callRaw(name, C.sampleArguments(name))
        #expect(outcome.isError)
        #expect(J.errorCode(outcome) == "not_allowed")
        #expect(outcome.proposalID == nil)
        let text = J.text(of: outcome.content)
        for title in WP0016Titles.allTitles {
            #expect(!text.contains(title))
        }

        let changes = try await world.changes(since: before)
        #expect(changes.nothingChanged)
        #expect(try await world.proposals.pending().isEmpty)
    }

    @Test("Mit jeder einzelnen benötigten Freigabe ist das Werkzeug gelistet",
          arguments: WP0016Catalog.all.filter { $0 != WP0016Catalog.getContext })
    func toolListedWithEachEnablingAction(name: String) async throws {
        let world = await WP0016World()
        let enabling = try #require(C.enabling[name])
        #expect(!enabling.isEmpty)
        for action in enabling {
            try await world.allow(F.allowedSources, [action])
            let names = await world.toolNames()
            #expect(names.contains(name), "\(action)")
            #expect(names.contains(C.getContext), "\(action)")
        }
    }

    @Test("Werkzeuge nur mit ihren Freigaben: Lesefreigaben listen keine schreibenden Werkzeuge und umgekehrt")
    func readAndProposeSetsAreSeparate() async throws {
        let world = await WP0016World()
        try await world.allow(F.allowedSources, F.readActions)
        let readNames = await world.toolNames()
        #expect(readNames.isDisjoint(with: C.writeTools))
        #expect(!readNames.contains(C.proposalStatus))

        try await world.allow(F.allowedSources, F.proposeActions)
        let proposeNames = await world.toolNames()
        #expect(proposeNames == C.writeTools.union([C.getContext, C.proposalStatus]))
    }

    // MARK: C12 — Namen, Schemas, Kennzeichen

    @Test("Volle Freigabe: genau die 14 Werkzeuge aus C12")
    func fullCatalogHasExactlyTheC12Names() async throws {
        let world = await WP0016World()
        try await world.allowEverything()
        let tools = await world.gateway.tools()
        #expect(tools.map(\.name).sorted() == C.all.sorted())
        #expect(Set(tools.map(\.name)).count == tools.count)
    }

    @Test("Fall 22: kein Werkzeug zum Bestätigen, Abbrechen oder Löschen")
    func noConfirmCancelOrDeleteTool() async throws {
        let world = await WP0016World()
        try await world.allowEverything()
        let forbiddenWords = ["confirm", "cancel", "delete", "remove", "approve", "bestaet", "bestät", "abbrech", "loesch", "lösch"]
        for tool in await world.gateway.tools() {
            let name = tool.name.lowercased()
            for word in forbiddenWords {
                #expect(!name.contains(word), "\(tool.name)")
            }
        }
    }

    @Test("Schema je Werkzeug: Objekt, additionalProperties false, Felder und Pflichtfelder nach C12")
    func schemasFollowC12() async throws {
        let world = await WP0016World()
        try await world.allowEverything()
        let tools = await world.gateway.tools()
        #expect(tools.count == C.all.count)
        for tool in tools {
            let schema = try #require(J.object(tool.inputSchema), "\(tool.name)")
            #expect(J.string(schema["type"]) == "object", "\(tool.name)")
            #expect(J.bool(schema["additionalProperties"]) == false, "\(tool.name)")
            let properties = Set((J.object(schema["properties"]) ?? [:]).keys)
            #expect(properties == C.properties[tool.name], "\(tool.name)")
            let required = Set((J.array(schema["required"]) ?? []).compactMap { J.string($0) })
            #expect(required == C.required[tool.name], "\(tool.name)")
            #expect(!tool.description.isEmpty, "\(tool.name)")
        }
    }

    @Test("isWrite nur bei maat_propose_*; requires nach C12")
    func writeFlagAndRequirements() async throws {
        let world = await WP0016World()
        try await world.allowEverything()
        for tool in await world.gateway.tools() {
            #expect(tool.isWrite == C.writeTools.contains(tool.name), "\(tool.name)")
            if tool.name == C.updateTask {
                #expect(tool.requires.contains(.proposeUpdate))
                #expect(tool.requires.isSubset(of: [.proposeUpdate, .proposeComplete]))
            } else {
                #expect(tool.requires == C.enabling[tool.name], "\(tool.name)")
            }
        }
    }

    @Test("Unbekannte Werkzeuge: not_allowed, auch mit voller Freigabe und mit verlockenden Namen")
    func unknownToolsAreNotAllowed() async throws {
        let world = await WP0016World()
        try await world.seedStandard()
        try await world.allowEverything()
        let before = try await world.probe()

        for name in ["maat_confirm_proposal", "maat_cancel_proposal", "maat_delete_event", "maat_delete_task",
                     "confirm", "", "MAAT_LIST_AGENDA", "maat_list_agenda ", "../maat_get_context"] {
            let outcome = await world.call(name, ["proposal_id": .string(F.fixedID(0xEE).description)])
            #expect(outcome.isError, "\(name)")
            #expect(J.errorCode(outcome) == "not_allowed", "\(name)")
        }
        #expect(try await world.changes(since: before).nothingChanged)
    }

    // MARK: Fall 27 — Freigabe

    @Test("policy() ohne gespeicherte Freigabe ist leer und trägt die singletonID")
    func defaultPolicyIsEmpty() async throws {
        let world = await WP0016World()
        let policy = try await world.proposals.policy()
        #expect(policy.id == ModelAccessPolicy.singletonID)
        #expect(policy.allowedCalendarIDs.isEmpty)
        #expect(policy.allowedActions.isEmpty)
    }

    @Test("setPolicy speichert genau einen Datensatz unter der singletonID; ein neuer Dienst liest ihn")
    func setPolicyPersistsSingleton() async throws {
        let world = await WP0016World()
        try await world.allow([F.uni], [.readEvents])
        try await world.allow([F.uni, F.listUni], [.readEvents, .readReminders])

        let stored = try await world.store.all(ModelAccessPolicy.self)
        #expect(stored.count == 1)
        #expect(stored.first?.id == ModelAccessPolicy.singletonID)
        #expect(stored.first?.allowedCalendarIDs == [F.uni, F.listUni])
        #expect(stored.first?.allowedActions == [.readEvents, .readReminders])

        let restarted = world.freshProposalService()
        let policy = try await restarted.policy()
        #expect(policy.allowedCalendarIDs == [F.uni, F.listUni])
        #expect(policy.allowedActions == [.readEvents, .readReminders])
    }

    @Test("setPolicy wirkt sofort auf tools() und call, in beide Richtungen")
    func setPolicyTakesEffectImmediately() async throws {
        let world = await WP0016World()
        try await world.seedStandard()

        try await world.allow(F.allowedSources, [.readAreas])
        #expect(await world.toolNames() == [C.getContext, C.listAreas])
        let allowed = await world.call(C.listAreas)
        #expect(!allowed.isError)

        try await world.allow(F.allowedSources, [])
        #expect(await world.toolNames() == [C.getContext])
        let denied = await world.call(C.listAreas)
        #expect(J.errorCode(denied) == "not_allowed")
    }
}
