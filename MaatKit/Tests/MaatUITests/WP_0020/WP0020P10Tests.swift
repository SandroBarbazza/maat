import Foundation
import Testing
@_spi(UserInterface) import MaatCore
import MaatFakes
import MaatUI

@Suite("WP_0020 Szenarien P10 Chat und Freigaben")
@MainActor
struct WP0020P10Tests {
    // P10 «Morgen»: Die Anfrage an den (Skript-)Anbieter und die Werkzeugantwort enthalten
    // ausschliesslich freigegebene, für morgen relevante Daten.
    @Test("P10 Morgen: nur freigegebene, für morgen relevante Daten", .timeLimit(.minutes(1)))
    func tomorrowOnlyApprovedData() async throws {
        let world = try await WP0020World.make()
        let study = WP0020World.studyList.id
        _ = try await world.task("Abgabe Essay", list: study, due: try WP0020Time.dayDue(2026, 12, 8))
        _ = try await world.task("Abgabe Laborbericht", list: study, due: try WP0020Time.dayDue(2026, 12, 10))
        _ = try await world.task("Steuererklärung einreichen", list: WP0020World.homeList.id, due: try WP0020Time.dayDue(2026, 12, 8))
        try await world.approve(calendars: [study, WP0020World.studyCalendar.id], actions: [.readEvents, .readReminders])
        try await world.load()
        try await world.configureModel(turns: [
            ScriptedTurn(events: [
                .toolCall(ToolCall(id: "call-morgen", name: "maat_list_deadlines", arguments: .object(["day": .string("2026-12-08")]))),
                .completed(stop: .toolUse, opaque: nil),
            ]),
            ScriptedTurn(events: [
                .textDelta("Morgen ist eine Abgabe fällig."),
                .completed(stop: .endTurn, opaque: nil),
            ]),
        ])
        #expect(await world.environment.chat.availability() != .notConfigured)

        var finished = false
        for try await update in world.environment.chat.send("Welche Abgaben habe ich morgen?", in: nil) {
            if case .finished = update {
                finished = true
            }
        }
        #expect(finished)

        let requests = world.provider.requests()
        #expect(requests.count == 2)
        let foreign = ["Abgabe Laborbericht", "Steuererklärung einreichen"]
        for request in requests {
            let text = String(describing: request)
            for title in foreign {
                #expect(!text.contains(title), "Anfrage enthält \(title)")
            }
        }
        let firstText = String(describing: try #require(requests.first))
        #expect(!firstText.contains("Abgabe Essay"), "vor dem Werkzeugaufruf keine Nutzerdaten")

        // Werkzeugantwort in der Folgeanfrage.
        let second = try #require(requests.last)
        var results: [(content: JSONValue, isError: Bool, tags: Set<String>)] = []
        for message in second.messages {
            for part in message.parts {
                if case .toolResult(let callID, let content, let isError, let tags) = part, callID == "call-morgen" {
                    results.append((content, isError, tags))
                }
            }
        }
        #expect(results.count == 1)
        let result = try #require(results.first)
        #expect(!result.isError)
        #expect(result.tags.isSubset(of: [study, WP0020World.studyCalendar.id]))
        let answer = String(describing: result.content)
        #expect(answer.contains("Abgabe Essay"))
        for title in foreign {
            #expect(!answer.contains(title), "Werkzeugantwort enthält \(title)")
        }
    }

    // P10 Schreibauftrag im Chat: vor Bestätigung keine Änderung; nach Bestätigung genau eine;
    // erneute Bestätigung ändert nichts.
    @Test("P10 Schreibauftrag im Chat: genau einmal nach Bestätigung", .timeLimit(.minutes(1)))
    func chatWriteConfirmedExactlyOnce() async throws {
        let title = "Literaturliste erstellen"
        let world = try await WP0020World.make()
        let study = WP0020World.studyList.id
        try await world.approve(calendars: [study], actions: [.readReminders, .proposeCreate])
        try await world.load()
        let selection = ModelSelection(providerID: MaatID(), modelID: "wp20-modell")
        // Handle über dasselbe Gateway, das der Chat nutzt (Handles gelten je Gateway).
        let handle = try await world.sourceHandle(titled: "Studium", origin: .chat(selection))
        try await world.configureModel(turns: [
            ScriptedTurn(events: [
                .toolCall(ToolCall(id: "call-schreiben", name: "maat_propose_create_task", arguments: .object([
                    "title": .string(title),
                    "list_id": .string(handle),
                    "due": .string("2026-12-09"),
                ]))),
                .completed(stop: .toolUse, opaque: nil),
            ]),
            ScriptedTurn(events: [
                .textDelta("Ich habe die Aufgabe vorgeschlagen."),
                .completed(stop: .endTurn, opaque: nil),
            ]),
        ])
        let writesBefore = await world.apple.writeCount()

        var proposalIDs: [MaatID] = []
        for try await update in world.environment.chat.send("Leg mir eine Aufgabe Literaturliste an.", in: nil) {
            if case .proposalCreated(let id) = update {
                proposalIDs.append(id)
            }
        }
        #expect(proposalIDs.count == 1)
        let proposalID = try #require(proposalIDs.first)

        // Vor Bestätigung: keine Änderung.
        #expect(await world.storedReminders(titled: title).isEmpty)
        #expect(await world.apple.writeCount() == writesBefore)
        let pending = try await world.environment.proposals.pending()
        let proposal = try #require(pending.first { $0.id == proposalID })
        #expect(proposal.status == .pending)
        if case .chat = proposal.origin {} else {
            Issue.record("Herkunft ist nicht Chat")
        }
        #expect(proposal.actions.count == 1)
        let actionID = try #require(proposal.actions.first?.id)

        // Bestätigung im gewohnten Fenster (Editor im Vorschlagsmodus).
        guard case .editor(let request) = ProposalRouting.sheet(for: proposal) else {
            Issue.record("Vorschlag öffnet nicht den Editor")
            return
        }
        let editor = EditorModel(request: request, environment: world.environment, navigation: world.navigation)
        await editor.load()
        #expect(editor.title == title)
        #expect(await editor.save())
        let afterConfirm = await world.storedReminders(titled: title)
        #expect(afterConfirm.count == 1)
        #expect(afterConfirm.first?.key.calendarID == study)
        #expect(await world.apple.writeCount() == writesBefore + 1)

        // Erneute Bestätigung: derselbe Editor, ein neuer Editor und direkt über den Dienst.
        #expect(await editor.save() == false)
        let again = EditorModel(request: request, environment: world.environment, navigation: world.navigation)
        await again.load()
        _ = await again.save()
        if let review = try? await world.environment.proposals.review(proposalID) {
            _ = try? await world.environment.proposals.confirm(
                proposalID,
                selected: [actionID],
                replacing: [:],
                reviewToken: review.reviewToken,
                by: UserConfirmation()
            )
        }
        #expect(await world.storedReminders(titled: title).count == 1)
        #expect(await world.apple.writeCount() == writesBefore + 1)
        #expect(try await world.environment.proposals.pending().contains { $0.id == proposalID } == false)
    }

    // P10 MCP, App-Seite: Ein Vorschlag mit Herkunft MCP, erzeugt über
    // `ModelGateway.call(_, origin: .mcp(clientName:))`, öffnet über `ShellModel` den Editor im
    // Vorschlagsmodus mit den vorgeschlagenen Werten und MCP-Herkunft; erst `EditorModel.save`
    // löst die Änderung aus.
    @Test("P10 MCP App-Seite: Editor im Vorschlagsmodus, erst save ändert", .timeLimit(.minutes(1)))
    func mcpProposalOpensEditor() async throws {
        let title = "Folien vorbereiten"
        let origin = ToolOrigin.mcp(clientName: "Claude Code")
        let world = try await WP0020World.make()
        let study = WP0020World.studyList.id
        try await world.approve(calendars: [study], actions: [.readReminders, .proposeCreate])
        let snapshot = try await world.load()

        let shell = ShellModel(environment: world.environment, navigation: world.navigation)
        shell.apply(snapshot)
        shell.apply(pending: try await world.environment.proposals.pending())
        #expect(world.navigation.sheet == nil)

        let handle = try await world.sourceHandle(titled: "Studium", origin: origin)
        let writesBefore = await world.apple.writeCount()
        let outcome = await world.callTool("maat_propose_create_task", [
            "title": .string(title),
            "list_id": .string(handle),
            "due": .string("2026-12-10"),
        ], origin: origin)
        #expect(!outcome.isError)
        #expect(outcome.content.wp0020("status")?.wp0020String == "confirmation_pending")
        let proposalID = try #require(outcome.proposalID)
        #expect(await world.storedReminders(titled: title).isEmpty)

        shell.apply(pending: try await world.environment.proposals.pending())
        #expect(shell.pendingProposalCount == 1)
        guard case .editor(let request)? = world.navigation.sheet,
              case .proposal(let shownID, _) = request else {
            Issue.record("ShellModel öffnet nicht den Editor im Vorschlagsmodus")
            return
        }
        #expect(shownID == proposalID)

        let editor = EditorModel(request: request, environment: world.environment, navigation: world.navigation)
        await editor.load()
        #expect(editor.mode == .proposal(origin))
        #expect(editor.originLabel == "via MCP · Claude Code")
        #expect(editor.title == title)
        let proposedDue = try WP0020Time.dayDue(2026, 12, 10)
        #expect(editor.due == proposedDue)
        #expect(await world.storedReminders(titled: title).isEmpty)
        #expect(await world.apple.writeCount() == writesBefore)

        #expect(await editor.save())
        let created = await world.storedReminders(titled: title)
        #expect(created.count == 1)
        #expect(created.first?.key.calendarID == study)
        #expect(await world.apple.writeCount() == writesBefore + 1)
        let status = await world.callTool("maat_get_proposal_status", ["proposal_id": .string(proposalID.description)], origin: origin)
        #expect(status.content.wp0020("status")?.wp0020String == "confirmed")
    }
}
