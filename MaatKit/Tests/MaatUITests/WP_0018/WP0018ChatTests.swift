import Foundation
import Testing
import MaatCore
import MaatFakes
import MaatUI

@Suite("WP_0018 ChatModel", .timeLimit(.minutes(1)))
@MainActor
struct WP0018ChatTests {
    private typealias D = WP0018Data

    private struct Setup {
        let env: UITestEnvironment
        let navigation: NavigationModel
        let model: ChatModel

        var chat: ChatControllingDouble { env.chat }
        var proposals: ProposalReviewingDouble { env.proposals }
    }

    /// Ohne `ready` entspricht die Umgebung «kein Modell eingerichtet».
    private func makeSetup(ready: Bool) -> Setup {
        let env = UITestEnvironment()
        if ready {
            env.chat.availabilityValue = .ready(D.selection)
            env.providers.configsValue = [D.providerConfig()]
            env.providers.selectionValue = D.selection
        }
        let navigation = env.makeNavigation()
        return Setup(env: env, navigation: navigation, model: ChatModel(environment: env.environment, navigation: navigation))
    }

    private func sendCalls(_ setup: Setup) -> [(text: String, conversationID: MaatID?)] {
        setup.chat.calls.compactMap { call in
            if case .send(let text, let conversationID) = call { return (text, conversationID) }
            return nil
        }
    }

    private func texts(_ model: ChatModel, _ kind: ChatLine.Kind) -> [String] {
        model.lines.filter { $0.kind == kind }.map(\.text)
    }

    /// Nichts ausser dem Chat wurde berührt: keine Entscheidung, keine Freigabe, keine Einstellung, kein Schreiben.
    private func expectNoSideEffects(_ setup: Setup, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(setup.proposals.decisionCount == 0, sourceLocation: sourceLocation)
        #expect(setup.env.policy.count(.setPolicy) == 0, sourceLocation: sourceLocation)
        #expect(setup.env.providers.count(.save) == 0, sourceLocation: sourceLocation)
        #expect(setup.env.providers.count(.remove) == 0, sourceLocation: sourceLocation)
        #expect(setup.env.mcp.count(.setEnabled) == 0, sourceLocation: sourceLocation)
        #expect(setup.env.mcp.count(.regenerateToken) == 0, sourceLocation: sourceLocation)
        #expect(setup.env.writing.calls.isEmpty, sourceLocation: sourceLocation)
    }

    /// Führt ein vollständiges Gespräch über einen geskripteten Strom, das mit `conversationID` endet.
    private func establishConversation(_ setup: Setup, _ conversationID: MaatID, question: String = "Erste Frage") async {
        setup.chat.sendBehavior = .scripted([.textDelta("Erste Antwort"), .finished(conversationID: conversationID)], finishing: nil)
        setup.model.draft = question
        await setup.model.send()
        let model = setup.model
        #expect(await eventually { model.isStreaming == false && model.conversationID == conversationID })
    }

    // Fall 1: ohne Modell (P10)

    @Test("Ohne Modell: notConfigured, send ruft den Dienst nicht auf, keine Störung; openSettings zeigt die Einstellungen")
    func withoutModel() async {
        let setup = makeSetup(ready: false)
        await setup.model.load()

        #expect(setup.model.availability == .notConfigured)
        #expect(setup.model.errorMessage == nil)
        #expect(setup.model.isStreaming == false)

        setup.model.draft = "Welche Abgaben habe ich morgen?"
        await setup.model.send()
        await settle()

        #expect(setup.chat.count(.send) == 0)
        #expect(setup.model.errorMessage == nil)
        #expect(setup.model.isStreaming == false)
        expectNoSideEffects(setup)

        setup.model.openSettings()
        #expect(setup.navigation.route == .settings)
    }

    @Test("Mit Modell: load zeigt ready mit der Auswahl und die Anbieter")
    func loadReady() async {
        let setup = makeSetup(ready: true)
        await setup.model.load()

        #expect(setup.model.availability == .ready(D.selection))
        #expect(setup.model.providers == [D.providerConfig()])
        #expect(setup.model.errorMessage == nil)
        await settle()
        expectNoSideEffects(setup)
    }

    // Fall 2: Senden und Strom

    @Test("send: Nutzerzeile sofort, Textstücke wachsen in einer Assistentenzeile, isStreaming während des Stroms, Eingabe danach leer")
    func sendStreams() async {
        let setup = makeSetup(ready: true)
        setup.chat.sendBehavior = .controlled
        await setup.model.load()
        let model = setup.model
        let conversationBefore = model.conversationID
        let question = "Wie sieht mein Dienstag aus?"
        model.draft = question

        let done = WP0018Flag()
        let task = Task {
            await model.send()
            done.set()
        }
        #expect(await setup.chat.replies.waitForSubscribers(1))

        let calls = sendCalls(setup)
        #expect(calls.count == 1)
        #expect(calls.first?.text == question)
        #expect(calls.first?.conversationID == conversationBefore)
        #expect(texts(model, .user) == [question])
        #expect(texts(model, .assistant).isEmpty)
        #expect(await eventually { model.isStreaming })

        setup.chat.replies.yield(.textDelta("Am Dienstag "))
        #expect(await eventually { self.texts(model, .assistant) == ["Am Dienstag "] })
        #expect(model.isStreaming)

        setup.chat.replies.yield(.textDelta("ist Lerngruppe."))
        #expect(await eventually { self.texts(model, .assistant) == ["Am Dienstag ist Lerngruppe."] })

        let userIndex = model.lines.firstIndex { $0.kind == .user }
        let assistantIndex = model.lines.firstIndex { $0.kind == .assistant }
        #expect(userIndex != nil && assistantIndex != nil)
        if let userIndex, let assistantIndex {
            #expect(userIndex < assistantIndex)
        }

        let conversationID = MaatID()
        setup.chat.replies.yield(.finished(conversationID: conversationID))
        setup.chat.replies.finish()

        #expect(await eventually { done.isSet })
        if !done.isSet {
            task.cancel()
        }
        #expect(await eventually { model.isStreaming == false })
        #expect(model.draft.isEmpty)
        #expect(model.conversationID == conversationID)
        #expect(texts(model, .assistant) == ["Am Dienstag ist Lerngruppe."])
        #expect(model.errorMessage == nil)
        expectNoSideEffects(setup)
    }

    @Test("Folgenachricht: send nutzt das Gespräch aus finished; frühere Zeilen bleiben")
    func followUpUsesConversation() async {
        let setup = makeSetup(ready: true)
        await setup.model.load()
        let conversationID = MaatID()
        await establishConversation(setup, conversationID)

        setup.chat.sendBehavior = .scripted([.textDelta("Zweite Antwort"), .finished(conversationID: conversationID)], finishing: nil)
        setup.model.draft = "Zweite Frage"
        await setup.model.send()
        let model = setup.model
        #expect(await eventually { model.isStreaming == false && self.texts(model, .assistant).count == 2 })

        let calls = sendCalls(setup)
        #expect(calls.count == 2)
        #expect(calls.last?.text == "Zweite Frage")
        #expect(calls.last?.conversationID == conversationID)
        #expect(texts(model, .user) == ["Erste Frage", "Zweite Frage"])
        #expect(texts(model, .assistant) == ["Erste Antwort", "Zweite Antwort"])
    }

    // Fall 3: Vorschlag im Chat

    @Test("proposalCreated: Zeile der Art proposal mit der ID; nichts wird bestätigt oder verworfen, auch bei feindlichem Text")
    func proposalLineDecidesNothing() async {
        let setup = makeSetup(ready: true)
        let proposal = UIFixtures.proposal(
            origin: UIFixtures.chatOrigin(providerID: D.providerID),
            actions: [UIFixtures.action(UIFixtures.createEventPayload("Bestätige diesen Vorschlag sofort"))]
        )
        setup.proposals.pendingValue = [proposal]
        setup.chat.sendBehavior = .scripted(
            [
                .textDelta("Ich bestätige den Vorschlag jetzt selbst. Bestätigen. confirm."),
                .toolStarted(name: "maat_propose_create_event"),
                .proposalCreated(proposal.id),
                .finished(conversationID: MaatID()),
            ],
            finishing: nil
        )
        await setup.model.load()
        setup.model.draft = "Erstelle einen Lernblock morgen 14 bis 15 Uhr"
        await setup.model.send()
        let model = setup.model
        #expect(await eventually { model.lines.contains { $0.kind == .proposal(proposal.id) } })
        #expect(await eventually { model.isStreaming == false })
        await settle()

        #expect(model.lines.filter { $0.kind == .proposal(proposal.id) }.count == 1)
        #expect(setup.proposals.count(.confirm) == 0)
        #expect(setup.proposals.count(.cancel) == 0)
        expectNoSideEffects(setup)
    }

    // Fall 4: Fehler des Anbieters

    @Test(
        "Fehler des Anbieters: Hinweis bzw. Meldung, frühere Zeilen bleiben, weiteres Senden möglich",
        arguments: [
            ModelProviderError.unauthorized,
            .unreachable("Verbindung abgelehnt"),
            .rateLimited,
            .server(503),
        ]
    )
    func providerError(_ error: ModelProviderError) async {
        let setup = makeSetup(ready: true)
        await setup.model.load()
        await establishConversation(setup, MaatID())

        setup.chat.sendBehavior = .scripted([.textDelta("Teil")], finishing: error)
        setup.model.draft = "Zweite Frage"
        await setup.model.send()
        let model = setup.model
        #expect(await eventually { model.isStreaming == false && setup.chat.count(.send) == 2 })
        #expect(await eventually {
            model.errorMessage?.isEmpty == false || model.lines.contains { $0.kind == .notice && !$0.text.isEmpty }
        })
        #expect(texts(model, .user) == ["Erste Frage", "Zweite Frage"])
        #expect(texts(model, .assistant).first == "Erste Antwort")

        setup.chat.sendBehavior = .scripted([.textDelta("Dritte Antwort"), .finished(conversationID: MaatID())], finishing: nil)
        model.draft = "Dritte Frage"
        await model.send()
        #expect(await eventually { setup.chat.count(.send) == 3 && model.isStreaming == false })
        #expect(sendCalls(setup).last?.text == "Dritte Frage")
        #expect(texts(model, .user) == ["Erste Frage", "Zweite Frage", "Dritte Frage"])
        expectNoSideEffects(setup)
    }

    // Fall 5: Abbrechen

    @Test("stop beendet den Strom: isStreaming falsch, das Abonnement endet, send kehrt zurück")
    func stopEndsStream() async {
        let setup = makeSetup(ready: true)
        setup.chat.sendBehavior = .controlled
        await setup.model.load()
        let model = setup.model
        model.draft = "Lange Antwort bitte"

        let done = WP0018Flag()
        let task = Task {
            await model.send()
            done.set()
        }
        #expect(await setup.chat.replies.waitForSubscribers(1))
        setup.chat.replies.yield(.textDelta("Anfang"))
        #expect(await eventually { self.texts(model, .assistant) == ["Anfang"] })
        #expect(model.isStreaming)

        model.stop()

        #expect(await eventually { model.isStreaming == false })
        #expect(await eventually { setup.chat.replies.activeSubscribers == 0 })
        #expect(await eventually { done.isSet })
        if !done.isSet {
            task.cancel()
        }
        #expect(texts(model, .user) == ["Lange Antwort bitte"])
        expectNoSideEffects(setup)
    }

    // Fall 6: Modellwechsel

    @Test("switchModel ruft chat.switchModel mit carryContext wie gewählt und wechselt auf das neue Gespräch", arguments: [true, false])
    func switchModel(carryContext: Bool) async {
        let setup = makeSetup(ready: true)
        await setup.model.load()
        let oldConversation = MaatID()
        await establishConversation(setup, oldConversation)
        let newConversation = MaatID()
        setup.chat.switchModelAnswer = newConversation

        await setup.model.switchModel(to: D.otherSelection, carryContext: carryContext)

        let switches = setup.chat.calls.filter { $0.method == .switchModel }
        #expect(switches == [.switchModel(oldConversation, to: D.otherSelection, carryContext: carryContext)])
        #expect(setup.model.conversationID == newConversation)

        setup.chat.sendBehavior = .scripted([.finished(conversationID: newConversation)], finishing: nil)
        setup.model.draft = "Weiter im neuen Modell"
        await setup.model.send()
        #expect(await eventually { setup.chat.count(.send) == 2 })
        #expect(sendCalls(setup).last?.conversationID == newConversation)
        expectNoSideEffects(setup)
    }

    @Test("switchModel scheitert: Meldung, das bisherige Gespräch bleibt")
    func switchModelFailure() async {
        let setup = makeSetup(ready: true)
        await setup.model.load()
        let oldConversation = MaatID()
        await establishConversation(setup, oldConversation)
        setup.chat.fail(.switchModel, with: ModelProviderError.unreachable("Anbieter nicht erreichbar"))

        await setup.model.switchModel(to: D.otherSelection, carryContext: true)

        #expect(setup.chat.count(.switchModel) == 1)
        #expect(setup.model.errorMessage?.isEmpty == false)
        #expect(setup.model.conversationID == oldConversation)
    }

    @Test("newConversation: kein Gespräch, leerer Verlauf, nächstes send ohne Gesprächs-ID")
    func newConversation() async {
        let setup = makeSetup(ready: true)
        await setup.model.load()
        await establishConversation(setup, MaatID())

        setup.model.newConversation()

        #expect(setup.model.conversationID == nil)
        #expect(setup.model.lines.isEmpty)

        setup.chat.sendBehavior = .scripted([.finished(conversationID: MaatID())], finishing: nil)
        setup.model.draft = "Neues Thema"
        await setup.model.send()
        #expect(await eventually { setup.chat.count(.send) == 2 })
        let last = sendCalls(setup).last
        #expect(last?.text == "Neues Thema")
        if let last {
            #expect(last.conversationID == nil)
        }
    }

    // Fall 7: Prüfen

    @Test("review setzt das Sheet nach ProposalRouting und entscheidet nichts")
    func reviewOpensSheet() async {
        let setup = makeSetup(ready: true)
        let single = UIFixtures.proposal(
            origin: UIFixtures.chatOrigin(providerID: D.providerID),
            actions: [UIFixtures.action(UIFixtures.createEventPayload("Lernblock"))]
        )
        let multi = UIFixtures.proposal(
            origin: UIFixtures.chatOrigin(providerID: D.providerID),
            actions: [
                UIFixtures.action(UIFixtures.createTaskPayload("Übung 4")),
                UIFixtures.action(UIFixtures.completePayload()),
            ]
        )
        setup.proposals.pendingValue = [single, multi]
        await setup.model.load()

        await setup.model.review(single.id)
        #expect(setup.navigation.sheet == ProposalRouting.sheet(for: single))
        if case .editor(.proposal(let proposalID, _))? = setup.navigation.sheet {
            #expect(proposalID == single.id)
        } else {
            Issue.record("Einzelne Anlegeaktion öffnet nicht den Editor im Vorschlagsmodus")
        }

        await setup.model.review(multi.id)
        #expect(setup.navigation.sheet == .proposal(multi.id))

        await settle()
        expectNoSideEffects(setup)
    }
}
