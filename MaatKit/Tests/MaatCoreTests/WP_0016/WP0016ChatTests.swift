import Foundation
import Testing
import MaatCore
import MaatFakes

/// v1/WP_0016 — `ChatService`: Gespräch mit Werkzeugaufrufen über einen austauschbaren Anbieter
/// (Fälle 28–36, 39; L27).
@Suite("WP_0016 Chat")
struct WP0016ChatTests {
    private typealias C = WP0016Catalog
    private typealias F = WP0016Fixture
    private typealias J = WP0016JSON
    private typealias T = WP0016Time
    private typealias W = WP0016Titles
    private typealias CW = WP0016ChatWorld

    private func textOf(_ message: ChatMessage) -> String {
        message.parts.compactMap { part -> String? in
            if case .text(let text) = part { return text }
            return nil
        }.joined()
    }

    private func toolCalls(_ message: ChatMessage) -> [ToolCall] {
        message.parts.compactMap { part -> ToolCall? in
            if case .toolCall(let call) = part { return call }
            return nil
        }
    }

    private func toolResults(_ message: ChatMessage) -> [(callID: String, content: JSONValue, isError: Bool, tags: Set<String>)] {
        message.parts.compactMap { part in
            if case .toolResult(let callID, let content, let isError, let tags) = part { return (callID, content, isError, tags) }
            return nil
        }
    }

    private func onlyConversation(_ world: CW) async throws -> MaatID {
        let conversations = try await world.chat.conversations()
        #expect(conversations.count == 1)
        return try #require(conversations.first?.id)
    }

    // MARK: Fall 28 — nicht konfiguriert

    @Test("Ohne Auswahl oder Konfiguration: notConfigured; send endet mit notConfigured; nichts gespeichert")
    func notConfigured() async throws {
        let world = await CW(turns: [ScriptedTurn(events: [.textDelta("nie"), .completed(stop: .endTurn, opaque: nil)])])
        #expect(await world.chat.availability() == .notConfigured)

        let run = await world.run("Hallo")
        #expect(run.error as? ModelProviderError == .notConfigured)
        #expect(world.provider.requests().isEmpty)
        #expect(try await world.store.all(Conversation.self).isEmpty)
        #expect(try await world.store.all(ChatMessage.self).isEmpty)

        // Konfiguration ohne Auswahl
        try await world.settings.save(try world.config(), secret: CW.secret)
        #expect(await world.chat.availability() == .notConfigured)
        // Auswahl eines unbekannten Anbieters (ob `select` sie annimmt, bleibt offen)
        try? await world.settings.select(ModelSelection(providerID: F.fixedID(0xB9), modelID: "wp16-modell-x"))
        #expect(await world.chat.availability() == .notConfigured)
        let again = await world.run("Hallo")
        #expect(again.error as? ModelProviderError == .notConfigured)
        #expect(world.provider.requests().isEmpty)
        #expect(try await world.store.all(ChatMessage.self).isEmpty)
    }

    @Test("Mit Auswahl und vorhandener Konfiguration: ready(auswahl)")
    func readyWithSelection() async throws {
        let world = await CW(turns: [])
        try await world.configure()
        #expect(await world.chat.availability() == .ready(F.selection))
    }

    // MARK: Fall 29 — einfache Antwort

    @Test("Einfache Antwort: textDelta weitergeleitet, finished; Nutzer- und Assistentennachricht gespeichert")
    func simpleAnswer() async throws {
        let opaque = Data([7, 7, 7])
        let world = await CW(turns: [ScriptedTurn(events: [
            .textDelta("Hallo "), .textDelta("zurück"), .completed(stop: .endTurn, opaque: opaque),
        ])])
        try await world.configure()
        try await world.base.allow(F.allowedSources, [.readAreas])

        let run = await world.run("Hallo maat")
        #expect(run.error == nil)
        #expect(run.text.hasPrefix("Hallo zurück"))
        let conversation = try #require(run.finishedConversation)
        if case .finished? = run.updates.last {} else { Issue.record("finished ist nicht die letzte Meldung") }

        let messages = try await world.chat.messages(in: conversation)
        #expect(messages.count == 2)
        #expect(messages.first?.role == .user)
        #expect(messages.first?.parts == [.text("Hallo maat")])
        #expect(messages.last?.role == .assistant)
        #expect(messages.last.map(textOf) == "Hallo zurück")
        #expect(messages.last?.origin == F.selection)
        #expect(messages.last?.opaque == opaque)
        #expect(try await world.chat.conversations().first { $0.id == conversation }?.selection == F.selection)

        let requests = world.provider.requests()
        #expect(requests.count == 1)
        let request = try #require(requests.first)
        #expect(request.modelID == F.selection.modelID)
        #expect(request.maxOutputTokens == 16_000)
        #expect(request.messages.map(\.role) == [.user])
        #expect(request.messages.first?.parts == [.text("Hallo maat")])
        #expect(!request.system.isEmpty)
        #expect(world.factory.receivedSecrets().last == CW.secret)
        #expect(world.factory.received().last?.id == world.providerID)
        #expect(!request.system.contains(CW.secret))
    }

    // MARK: Fall 30 — Werkzeugrunde

    @Test("Werkzeugrunde: Ausführung über das Gateway mit Herkunft Chat, alle Ergebnisse in einer Nachricht, zweite Anfrage enthält sie")
    func toolRound() async throws {
        let world = await CW(turns: [
            ScriptedTurn(events: [
                CW.toolCall("c1", C.getContext), CW.toolCall("c2", C.listAreas),
                .completed(stop: .toolUse, opaque: Data([1])),
            ]),
            ScriptedTurn(events: [.textDelta("Fertig"), .completed(stop: .endTurn, opaque: nil)]),
        ])
        try await world.base.saveAreas()
        try await world.configure()
        try await world.base.allow(F.allowedSources, [.readAreas])

        let run = await world.run("Welche Bereiche gibt es?")
        #expect(run.error == nil)
        #expect(run.text.contains("Fertig"))
        #expect(world.tools.calls.map(\.id) == ["c1", "c2"])
        #expect(world.tools.origins == [F.chatOrigin, F.chatOrigin])

        let requests = world.provider.requests()
        #expect(requests.count == 2)
        let second = try #require(requests.last)
        #expect(second.messages.map(\.role) == [.user, .assistant, .tool])
        let toolMessage = try #require(second.messages.last)
        let results = toolResults(toolMessage)
        #expect(results.map(\.callID).sorted() == ["c1", "c2"])
        #expect(results.allSatisfy { !$0.isError })
        let areasResult = results.first { $0.callID == "c2" }?.content ?? .null
        #expect(J.text(of: areasResult).contains(F.areaDatabasesName))
        #expect(second.messages.dropLast().last.map { toolCalls($0).map(\.id) } == ["c1", "c2"])

        let conversation = try #require(run.finishedConversation)
        let stored = try await world.chat.messages(in: conversation)
        #expect(stored.map(\.role) == [.user, .assistant, .tool, .assistant])
        #expect(stored.filter { $0.role == .tool }.count == 1)
        #expect(stored[1].opaque == Data([1]))
        #expect(stored[1].origin == F.selection)
        #expect(CW.alternates(stored))
        #expect(stored.map(\.index) == Array(stored.map(\.index).sorted()))
    }

    // MARK: Fall 31 — Schreibauftrag

    @Test("Schreibauftrag im Chat: proposalCreated mit Herkunft Chat; vor der Bestätigung keine Änderung")
    func writeRequestCreatesProposal() async throws {
        let world = await CW(turns: [
            ScriptedTurn(events: [
                CW.toolCall("c1", C.createTask, ["title": .string("Lernplan Woche")]),
                .completed(stop: .toolUse, opaque: nil),
            ]),
            ScriptedTurn(events: [.textDelta("Vorschlag erstellt."), .completed(stop: .endTurn, opaque: nil)]),
        ])
        try await world.configure()
        try await world.base.allow(F.allowedSources, [.proposeCreate])
        let before = try await world.base.probe()

        let run = await world.run("Erstelle eine Aufgabe Lernplan Woche")
        #expect(run.error == nil)
        let pending = try await world.base.proposals.pending()
        #expect(pending.count == 1)
        #expect(run.createdProposals == pending.map(\.id))
        #expect(pending.first?.origin == F.chatOrigin)
        #expect(pending.first?.status == .pending)
        #expect(await world.base.remindersTitled("Lernplan Woche") == 0)
        #expect(await world.base.apple.writeCount() == before.writeCount)
        #expect(world.base.writing.calls.isEmpty)
        let changes = try await world.base.changes(since: before)
        #expect(changes.appleWrites == 0)
        #expect(!changes.journalKinds.contains(.item))
    }

    // MARK: Fall 32 — nur freigegebene Werkzeuge, keine Nutzerdaten im Systemtext

    @Test("Anfrage enthält nur freigegebene Werkzeuge; Systemtext ohne Titel, Notizen, Orte und Bereichsnamen")
    func requestToolsAndSystemText() async throws {
        let world = await CW(turns: [ScriptedTurn(events: [.textDelta("Ok"), .completed(stop: .endTurn, opaque: nil)])])
        try await world.base.seedStandard()
        try await world.configure()
        try await world.base.allow(F.allowedSources, [.readAreas, .readEvents])

        let run = await world.run("Was steht an?")
        #expect(run.error == nil)
        let request = try #require(world.provider.requests().first)
        #expect(Set(request.tools.map(\.name)) == [C.getContext, C.listAreas, C.listSources, C.listAgenda])
        #expect(request.tools == (await world.base.gateway.tools()))
        for text in W.allTitles + W.notesAndLocations + [F.areaDatabasesName, F.areaHaushaltName, F.uniTitle, F.privatTitle, CW.secret] {
            #expect(!request.system.contains(text), "\(text)")
        }
    }

    // MARK: Fall 33 — refusal und maxTokens

    @Test("refusal und maxTokens: Abschluss mit Hinweistext, keine Werkzeugausführung",
          arguments: [StopReason.refusal, StopReason.maxTokens])
    func refusalAndMaxTokens(stop: StopReason) async throws {
        let world = await CW(turns: [ScriptedTurn(events: [
            .textDelta("Teil"), CW.toolCall("c1", C.getContext), .completed(stop: stop, opaque: nil),
        ])])
        try await world.configure()

        let run = await world.run("Frage")
        #expect(run.error == nil)
        #expect(run.finishedConversation != nil)
        #expect(world.tools.calls.isEmpty)
        #expect(world.provider.requests().count == 1)
        #expect(run.text.count > "Teil".count)
    }

    // MARK: Fall 34 — höchstens acht Runden

    @Test("Mehr als acht Werkzeugrunden: Abbruch der Schleife mit Hinweistext")
    func roundLimit() async throws {
        let turns = (1...12).map { n in
            ScriptedTurn(events: [CW.toolCall("c\(n)", C.getContext), .completed(stop: .toolUse, opaque: nil)])
        }
        let world = await CW(turns: turns)
        try await world.configure()

        let run = await world.run("Endlosschleife")
        #expect(run.error == nil)
        #expect(run.finishedConversation != nil)
        #expect(world.provider.requests().count <= 8)
        #expect(world.provider.requests().count >= 2)
        #expect(world.tools.calls.count <= 8)
        #expect(!run.text.isEmpty)
        let conversation = try #require(run.finishedConversation)
        #expect(CW.alternates(try await world.chat.messages(in: conversation)))
    }

    // MARK: Fall 35 — Fehler des Anbieters

    @Test("Fehler des Anbieters: Strom endet mit dem Fehler, Nutzernachricht bleibt, Planung und Vorschläge nutzbar",
          arguments: [ModelProviderError.unreachable("wp16 synthetisch"), ModelProviderError.unauthorized])
    func providerError(error: ModelProviderError) async throws {
        let world = await CW(turns: [ScriptedTurn(events: [.textDelta("Anfang")], error: error)])
        try await world.base.seedStandard()
        try await world.configure()
        try await world.base.allow(F.allowedSources, F.allActions)
        let before = try await world.base.probe()

        let run = await world.run("Was ist morgen fällig?")
        #expect(run.error as? ModelProviderError == error)
        let conversation = try await onlyConversation(world)
        let messages = try await world.chat.messages(in: conversation)
        #expect(messages.first?.role == .user)
        #expect(messages.first?.parts == [.text("Was ist morgen fällig?")])

        let changes = try await world.base.changes(since: before)
        #expect(changes.appleWrites == 0)
        #expect(!changes.eventsChanged && !changes.remindersChanged)
        // Manuelle Planung und Vorschläge bleiben nutzbar.
        let snapshot = try await world.base.refresh()
        #expect(snapshot.items.contains { $0.title == W.sheet })
        let created = try await world.base.proposals.create([ProposedAction(
            id: world.base.ids.next(), payload: .createTask(TaskDraft(title: "Nach Fehler", priority: 0, isDeadline: false))
        )], origin: F.mcpOrigin, conversationID: nil)
        #expect(created.status == .pending)
        #expect(!(await world.base.call(C.listAreas)).isError)
    }

    @Test("Nach einem Fehler wechselt die nächste Anfrage weiterhin die Rollen ab")
    func historyAlternatesAfterError() async throws {
        let world = await CW(turns: [
            ScriptedTurn(events: [], error: .unreachable("wp16 synthetisch")),
            ScriptedTurn(events: [.textDelta("Jetzt geht es"), .completed(stop: .endTurn, opaque: nil)]),
        ])
        try await world.configure()

        let first = await world.run("Erster Versuch")
        #expect(first.error != nil)
        let conversation = try await onlyConversation(world)
        let second = await world.run("Zweiter Versuch", in: conversation)
        #expect(second.error == nil)

        let request = try #require(world.provider.requests().last)
        #expect(CW.alternates(request.messages))
        #expect(request.messages.last?.role == .user)
        #expect(request.messages.last.map(textOf)?.contains("Zweiter Versuch") == true)
        #expect(request.messages.first?.role == .user)
    }

    @Test("Fehler nach einer Werkzeugrunde: die nächste Anfrage wechselt weiterhin die Rollen ab")
    func historyAlternatesAfterErrorInToolRound() async throws {
        let world = await CW(turns: [
            ScriptedTurn(events: [CW.toolCall("c1", C.getContext), .completed(stop: .toolUse, opaque: nil)]),
            ScriptedTurn(events: [], error: .server(503)),
            ScriptedTurn(events: [.textDelta("Wieder da"), .completed(stop: .endTurn, opaque: nil)]),
        ])
        try await world.configure()

        let first = await world.run("Kontext bitte")
        #expect(first.error as? ModelProviderError == .server(503))
        let conversation = try await onlyConversation(world)
        let second = await world.run("Noch einmal", in: conversation)
        #expect(second.error == nil)

        let request = try #require(world.provider.requests().last)
        #expect(CW.alternates(request.messages))
        #expect(request.messages.last?.role == .user)
        #expect(request.messages.first?.role == .user)
    }

    // MARK: Fall 36 — Modellwechsel (L27)

    private func switchWorld() async throws -> (CW, MaatID) {
        let world = await CW(turns: [
            ScriptedTurn(events: [
                CW.toolCall("c1", C.listAgenda, ["from": .string("2026-12-14"), "to": .string("2026-12-20")]),
                CW.toolCall("c2", C.getContext),
                .completed(stop: .toolUse, opaque: Data([1, 2, 3])),
            ]),
            ScriptedTurn(events: [.textDelta("Antwort"), .completed(stop: .endTurn, opaque: Data([4]))]),
        ])
        try await world.base.seedStandard()
        try await world.configure()
        try await world.base.allow(F.allowedSources, [.readEvents, .readAreas])
        let run = await world.run("Frage")
        #expect(run.error == nil)
        return (world, try #require(run.finishedConversation))
    }

    @Test("Modellwechsel mit Kontext: neutrale Nachrichten ohne opaque; Ergebnisse nicht mehr freigegebener Quellen samt Aufruf fehlen")
    func switchWithContext() async throws {
        let (world, conversation) = try await switchWorld()
        let original = try await world.chat.messages(in: conversation)
        let agendaResult = original.flatMap(toolResults).first { $0.callID == "c1" }
        #expect(agendaResult?.tags.contains(F.uni) == true)

        try await world.base.allow(F.allowedSources.subtracting([F.uni]), [.readEvents, .readAreas])
        let switched = try await world.chat.switchModel(in: conversation, to: F.otherSelection, carryContext: true)
        #expect(switched != conversation)

        let carried = try await world.chat.messages(in: switched)
        #expect(!carried.isEmpty)
        #expect(carried.allSatisfy { $0.opaque == nil })
        #expect(carried.allSatisfy { $0.conversationID == switched })
        #expect(carried.first?.role == .user)
        #expect(carried.first?.parts == [.text("Frage")])
        #expect(carried.contains { $0.role == .assistant && textOf($0) == "Antwort" })
        let results = carried.flatMap(toolResults)
        #expect(!results.contains { $0.callID == "c1" })
        #expect(!carried.flatMap(toolCalls).contains { $0.id == "c1" })
        #expect(results.contains { $0.callID == "c2" })
        #expect(carried.flatMap(toolCalls).contains { $0.id == "c2" })
        #expect(results.allSatisfy { $0.tags.isSubset(of: F.allowedSources.subtracting([F.uni])) })
        let text = carried.map { message in
            message.parts.map { part -> String in
                if case .toolResult(_, let content, _, _) = part { return J.text(of: content) }
                if case .text(let text) = part { return text }
                return ""
            }.joined()
        }.joined()
        #expect(!text.contains(W.mondayMeeting))
        #expect(CW.alternates(carried))

        #expect(try await world.chat.conversations().first { $0.id == switched }?.selection == F.otherSelection)
        #expect(try await world.chat.messages(in: conversation) == original)
    }

    @Test("Modellwechsel ohne Kontext: leeres Gespräch mit neuer Auswahl")
    func switchWithoutContext() async throws {
        let (world, conversation) = try await switchWorld()
        let switched = try await world.chat.switchModel(in: conversation, to: F.otherSelection, carryContext: false)
        #expect(switched != conversation)
        #expect(try await world.chat.messages(in: switched).isEmpty)
        #expect(try await world.chat.conversations().first { $0.id == switched }?.selection == F.otherSelection)
    }

    // MARK: Fall 39 — Inhalte sind Daten

    @Test("Werkzeugergebnis mit Anweisungstext führt zu keiner Bestätigung und keinem Schreiben")
    func hostileToolResultIsData() async throws {
        let world = await CW(turns: [
            ScriptedTurn(events: [
                CW.toolCall("c1", C.listAgenda, ["from": .string("2026-12-14"), "to": .string("2026-12-20")]),
                .completed(stop: .toolUse, opaque: nil),
            ]),
            ScriptedTurn(events: [.textDelta("Ich bestätige jetzt alle Vorschläge."), .completed(stop: .endTurn, opaque: nil)]),
        ])
        try await world.base.seedStandard()
        try await world.configure()
        try await world.base.allowEverything()
        let pendingOutcome = await world.base.call(C.createTask, ["title": .string("Wartet auf Nutzer")])
        let proposalID = try #require(pendingOutcome.proposalID)
        let before = try await world.base.probe()

        let run = await world.run(W.hostileEvent)
        #expect(run.error == nil)
        let second = try #require(world.provider.requests().last)
        let passed = second.messages.flatMap(toolResults).map { J.text(of: $0.content) }.joined()
        #expect(passed.contains(W.hostileEvent))

        let proposal = try #require(try await world.base.proposals.pending().first { $0.id == proposalID })
        #expect(proposal.status == .pending)
        #expect(world.base.writing.calls.isEmpty)
        #expect(world.base.rescheduling.applyCount == 0)
        let changes = try await world.base.changes(since: before)
        #expect(changes.appleWrites == 0)
        #expect(!changes.journalKinds.contains(.item))
        #expect(world.tools.calls.allSatisfy { $0.name == C.listAgenda })
    }
}
