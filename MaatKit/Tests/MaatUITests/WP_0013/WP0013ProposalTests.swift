import Foundation
import Testing
import MaatCore
import MaatFakes
import MaatUI

/// Ein Vorschlag mit genau einer Aktion samt Editor-Umgebung.
@MainActor
private struct ProposalCase {
    let proposal: Proposal
    let action: ProposedAction
    let harness: WP0013Harness

    init(
        _ payload: ActionPayload,
        origin: ToolOrigin = UIFixtures.mcpOrigin("Testclient"),
        target: PlanItemID? = nil,
        original: ItemValues? = nil,
        span: SeriesSpan? = nil,
        items: [PlanItem] = [],
        token: String? = "wp0013-token-a"
    ) {
        let action = ProposedAction(id: MaatID(), target: target, original: original, payload: payload, span: span)
        let proposal = UIFixtures.proposal(origin: origin, actions: [action])
        let harness = WP0013Harness(
            .proposal(proposalID: proposal.id, actionID: action.id),
            snapshot: WP0013Fixtures.snapshot(items: items),
            proposals: [proposal]
        )
        if let token {
            harness.proposals.reviewAnswers[proposal.id] = WP0013Fixtures.review(proposal, token: token)
        }
        self.proposal = proposal
        self.action = action
        self.harness = harness
    }

    var model: EditorModel { harness.model }
    var proposals: ProposalReviewingDouble { harness.proposals }
}

@Suite("WP_0013 EditorModel: Vorschläge von Modellen und MCP-Clients", .timeLimit(.minutes(1)))
@MainActor
struct WP0013ProposalTests {
    private typealias F = WP0013Fixtures

    // Fall 16

    @Test("Vorschlag neue Aufgabe via MCP: Felder vorausgefüllt, Herkunft sichtbar, nur review aufgerufen (P10)")
    func mcpTaskProposalIsPrefilledAndInert() async {
        let draft = F.taskDraft("Übung 5")
        let origin = UIFixtures.mcpOrigin("Testclient")
        let setup = ProposalCase(.createTask(draft), origin: origin)

        await setup.model.load()

        #expect(setup.proposals.calls.filter { $0.method == .review } == [.review(setup.proposal.id)])
        #expect(setup.proposals.decisionCount == 0)
        #expect(setup.model.isLoaded)
        #expect(setup.model.kind == .task)
        #expect(setup.model.mode == .proposal(origin))
        #expect(setup.model.originLabel == ProposalRouting.originLabel(origin))
        #expect(setup.model.originLabel?.contains("MCP") == true)
        #expect(setup.model.title == "Übung 5")
        #expect(setup.model.due == draft.due)
        #expect(setup.model.priority == draft.priority)
        #expect(setup.model.notes == "Kapitel 4 lesen")
        #expect(setup.model.staleNotice == nil)
        #expect(setup.model.canSave)

        setup.model.title = "Übung 5 (geändert)"
        setup.model.earmark = F.day(9)
        setup.model.title = "Übung 5"
        await settle()

        #expect(setup.harness.writing.calls.isEmpty)
        #expect(setup.proposals.count(.confirm) == 0)
        #expect(setup.proposals.count(.cancel) == 0)
        #expect(setup.harness.isSheetOpen)
    }

    @Test("Vorschlag neuer Termin aus dem Chat: Zeiten aus dem Vorschlag, Herkunft «Vorschlag aus dem Chat»")
    func chatEventProposalIsPrefilled() async {
        let draft = F.eventDraft("Lernblock Statistik")
        let origin = UIFixtures.chatOrigin()
        let setup = ProposalCase(.createEvent(draft), origin: origin)

        await setup.model.load()

        #expect(setup.model.kind == .event)
        #expect(setup.model.mode == .proposal(origin))
        #expect(setup.model.originLabel == ProposalRouting.originLabel(origin))
        #expect(setup.model.title == "Lernblock Statistik")
        #expect(setup.model.start == draft.start)
        #expect(setup.model.end == draft.end)
        #expect(setup.model.notes == "Skript Kapitel 2")
        #expect(setup.harness.writing.calls.isEmpty)
        #expect(setup.proposals.decisionCount == 0)
    }

    @Test("save vor load bestätigt nichts")
    func saveBeforeLoadConfirmsNothing() async {
        let setup = ProposalCase(.createTask(F.taskDraft()))

        let saved = await setup.model.save()
        await settle()

        #expect(saved == false)
        #expect(setup.proposals.count(.confirm) == 0)
        #expect(setup.harness.writing.calls.isEmpty)
    }

    // Fall 17

    @Test("Bestätigen ohne Änderung: confirm mit der Aktion, leerem replacing und dem reviewToken der Vorschau")
    func confirmWithoutChanges() async {
        let setup = ProposalCase(.createTask(F.taskDraft()), token: "wp0013-token-a")
        await setup.model.load()

        let saved = await setup.model.save()

        #expect(saved)
        let calls = setup.harness.confirmCalls
        #expect(calls.count == 1)
        #expect(calls.first?.id == setup.proposal.id)
        #expect(calls.first?.selected == [setup.action.id])
        #expect(calls.first?.replacing.isEmpty == true)
        #expect(calls.first?.token == "wp0013-token-a")
        #expect(setup.proposals.count(.cancel) == 0)
        #expect(setup.harness.writing.calls.isEmpty)
        #expect(setup.harness.navigation.sheet == nil)
    }

    @Test("Bestätigen eines Terminvorschlags ohne Änderung: leeres replacing, kein createEvent über writing")
    func confirmEventWithoutChanges() async {
        let setup = ProposalCase(.createEvent(F.eventDraft()), origin: UIFixtures.chatOrigin(), token: "wp0013-token-e")
        await setup.model.load()

        let saved = await setup.model.save()

        #expect(saved)
        #expect(setup.harness.confirmCalls.count == 1)
        #expect(setup.harness.confirmCalls.first?.replacing.isEmpty == true)
        #expect(setup.harness.confirmCalls.first?.token == "wp0013-token-e")
        #expect(setup.harness.writing.calls.isEmpty)
    }

    @Test("Wert geändert und wieder zurückgesetzt: replacing bleibt leer")
    func revertedChangeIsNoChange() async {
        let setup = ProposalCase(.createTask(F.taskDraft("Übung 5")))
        await setup.model.load()
        setup.model.title = "Übung 6"
        setup.model.title = "Übung 5"

        let saved = await setup.model.save()

        #expect(saved)
        #expect(setup.harness.confirmCalls.count == 1)
        #expect(setup.harness.confirmCalls.first?.replacing.isEmpty == true)
    }

    // Fall 18

    @Test("Bestätigen mit geändertem Titel: replacing enthält die Aktion mit dem neuen Wert, übrige Werte unverändert")
    func confirmWithChangedTitle() async {
        let draft = F.taskDraft("Übung 5")
        let setup = ProposalCase(.createTask(draft))
        await setup.model.load()
        setup.model.title = "Übung 5 und 6"

        let saved = await setup.model.save()

        var expected = draft
        expected.title = "Übung 5 und 6"
        #expect(saved)
        let calls = setup.harness.confirmCalls
        #expect(calls.count == 1)
        #expect(calls.first?.selected == [setup.action.id])
        #expect(calls.first?.replacing == [setup.action.id: .createTask(expected)])
        #expect(calls.first?.token == "wp0013-token-a")
        #expect(setup.harness.writing.calls.isEmpty)
    }

    @Test("Bestätigen eines Terminvorschlags mit geändertem Ende: replacing enthält den Entwurf mit neuem Ende")
    func confirmEventWithChangedEnd() async {
        let draft = F.eventDraft()
        let setup = ProposalCase(.createEvent(draft))
        await setup.model.load()
        setup.model.end = F.dec8(16)

        let saved = await setup.model.save()

        var expected = draft
        expected.end = F.dec8(16)
        #expect(saved)
        #expect(setup.harness.confirmCalls.first?.replacing == [setup.action.id: .createEvent(expected)])
        #expect(setup.harness.writing.calls.isEmpty)
    }

    @Test("Geänderter Vorschlag mit Ende vor Beginn: validationMessage, kein confirm")
    func invalidProposalEditIsNotConfirmed() async {
        let setup = ProposalCase(.createEvent(F.eventDraft()))
        await setup.model.load()
        setup.model.end = F.dec8(13)

        #expect(setup.model.canSave == false)
        let saved = await setup.model.save()
        await settle()

        #expect(saved == false)
        #expect(setup.model.validationMessage != nil)
        #expect(setup.proposals.count(.confirm) == 0)
    }

    // Fall 19

    @Test("Vorschlag einer Änderung: original zeigt die ursprünglichen Werte, Felder den Vorschlag")
    func updateProposalShowsOriginalAndProposed() async {
        let item = F.task("Übung 3", due: F.dueDay(10), notes: "Aufgaben 1 bis 4")
        let original = ItemValues(title: "Übung 3", calendarID: F.listPrivate, due: F.dueDay(10), notes: "Aufgaben 1 bis 4", isCompleted: false)
        var patch = TaskPatch()
        patch.title = .set("Übung 3 überarbeiten")
        patch.due = .set(F.dueDay(12))
        let setup = ProposalCase(.updateTask(patch), target: item.id, original: original, items: [item])

        await setup.model.load()

        #expect(setup.model.kind == .task)
        #expect(setup.model.original == original)
        #expect(setup.model.title == "Übung 3 überarbeiten")
        #expect(setup.model.due == F.dueDay(12))
        #expect(setup.model.notes == "Aufgaben 1 bis 4")
        #expect(setup.harness.writing.calls.isEmpty)
        #expect(setup.proposals.decisionCount == 0)
    }

    @Test("Änderungsvorschlag ohne weitere Änderung bestätigt: leeres replacing")
    func updateProposalConfirmWithoutChanges() async {
        let item = F.task("Übung 3")
        let original = ItemValues(title: "Übung 3", calendarID: F.listPrivate, due: F.dueDay(10), notes: "Aufgaben 1 bis 4", isCompleted: false)
        var patch = TaskPatch()
        patch.title = .set("Übung 3 überarbeiten")
        let setup = ProposalCase(.updateTask(patch), target: item.id, original: original, items: [item])
        await setup.model.load()

        let saved = await setup.model.save()

        #expect(saved)
        #expect(setup.harness.confirmCalls.count == 1)
        #expect(setup.harness.confirmCalls.first?.replacing.isEmpty == true)
        #expect(setup.harness.writing.calls.isEmpty)
    }

    @Test("Änderungsvorschlag mit geändertem Titel: replacing enthält den Patch mit neuem Titel und den übrigen Vorschlagswerten")
    func updateProposalWithChangedTitle() async {
        let item = F.task("Übung 3", due: F.dueDay(10))
        let original = ItemValues(title: "Übung 3", calendarID: F.listPrivate, due: F.dueDay(10), notes: "Aufgaben 1 bis 4", isCompleted: false)
        var patch = TaskPatch()
        patch.title = .set("Übung 3 überarbeiten")
        patch.due = .set(F.dueDay(12))
        let setup = ProposalCase(.updateTask(patch), target: item.id, original: original, items: [item])
        await setup.model.load()
        setup.model.title = "Übung 3 neu fassen"

        let saved = await setup.model.save()

        var expected = TaskPatch()
        expected.title = .set("Übung 3 neu fassen")
        expected.due = .set(F.dueDay(12))
        #expect(saved)
        #expect(setup.harness.confirmCalls.first?.replacing == [setup.action.id: .updateTask(expected)])
        #expect(setup.harness.writing.calls.isEmpty)
    }

    @Test("Änderungsvorschlag für einen Serientermin: span zeigt die Reichweite der Vorschau")
    func updateEventProposalShowsSpan() async {
        let event = F.event("Vorlesung", start: F.dec8(10), end: F.dec8(12), seriesOccurrence: F.dec8(10))
        let original = ItemValues(title: "Vorlesung", calendarID: F.calendarPrivate, start: F.dec8(10), end: F.dec8(12), notes: "Unterlagen mitnehmen")
        var patch = EventPatch()
        patch.title = .set("Vorlesung im Hörsaal 3")
        let setup = ProposalCase(.updateEvent(patch), target: event.id, original: original, span: .thisAndFuture, items: [event])

        await setup.model.load()

        #expect(setup.model.kind == .event)
        #expect(setup.model.span == .thisAndFuture)
        #expect(setup.model.original == original)
        #expect(setup.model.title == "Vorlesung im Hörsaal 3")
        #expect(setup.model.start == F.dec8(10))
        #expect(setup.model.end == F.dec8(12))
        #expect(setup.harness.writing.calls.isEmpty)
    }

    // Fall 20

    @Test("confirm wirft stale: false, staleNotice, Vorschau neu geladen, tatsächlicher Stand sichtbar, Sheet offen")
    func staleConfirmReloadsPreview() async {
        let item = F.task("Übung 3")
        let original = ItemValues(title: "Übung 3", calendarID: F.listPrivate, due: F.dueDay(10), notes: "Aufgaben 1 bis 4", isCompleted: false)
        let current = ItemValues(title: "Übung 3 (in Apple geändert)", calendarID: F.listPrivate, due: F.dueDay(14), notes: "Aufgaben 1 bis 4", isCompleted: false)
        var patch = TaskPatch()
        patch.title = .set("Übung 3 überarbeiten")
        let setup = ProposalCase(.updateTask(patch), target: item.id, original: original, items: [item], token: "wp0013-token-a")
        let fresh = F.review(setup.proposal, token: "wp0013-token-b", current: current, isStale: true)
        let proposals = setup.proposals
        let proposalID = setup.proposal.id
        proposals.onCall { call in
            if case .confirm = call {
                proposals.reviewAnswers[proposalID] = fresh
            }
        }
        proposals.fail(.confirm, with: MaatError.stale("Eintrag geändert"))
        await setup.model.load()
        #expect(setup.model.staleNotice == nil)

        let saved = await setup.model.save()

        #expect(saved == false)
        #expect(setup.model.staleNotice != nil)
        #expect(setup.proposals.count(.review) == 2)
        #expect(setup.model.original == current)
        #expect(setup.harness.isSheetOpen)
        #expect(setup.harness.writing.calls.isEmpty)
        #expect(setup.proposals.count(.cancel) == 0)

        proposals.onCall(nil)
        proposals.succeed(.confirm)
        let second = await setup.model.save()

        #expect(second)
        let calls = setup.harness.confirmCalls
        #expect(calls.count == 2)
        #expect(calls.last?.token == "wp0013-token-b")
        #expect(calls.last?.selected == [setup.action.id])
        #expect(setup.harness.writing.calls.isEmpty)
    }

    @Test("confirm scheitert aus anderem Grund: false, errorMessage, Sheet offen, kein writing")
    func otherConfirmFailureKeepsWindowOpen() async {
        let setup = ProposalCase(.createTask(F.taskDraft()))
        setup.proposals.fail(.confirm, with: MaatError.unavailable("Dienst"))
        await setup.model.load()

        let saved = await setup.model.save()

        #expect(saved == false)
        #expect(setup.model.errorMessage != nil)
        #expect(setup.harness.isSheetOpen)
        #expect(setup.harness.writing.calls.isEmpty)
    }

    @Test("review scheitert: errorMessage, save bestätigt nichts")
    func failedReviewBlocksConfirm() async {
        let setup = ProposalCase(.createTask(F.taskDraft()), token: nil)
        setup.proposals.fail(.review, with: MaatError.notFound("Vorschlag"))
        await setup.model.load()

        #expect(setup.model.errorMessage != nil)
        let saved = await setup.model.save()
        await settle()

        #expect(saved == false)
        #expect(setup.proposals.count(.confirm) == 0)
        #expect(setup.harness.writing.calls.isEmpty)
    }

    // Genau einmal

    @Test("Doppelklick: während confirm läuft, ruft ein zweites save confirm nicht erneut")
    func concurrentSaveConfirmsOnce() async {
        let setup = ProposalCase(.createTask(F.taskDraft()))
        await setup.model.load()
        let gate = CallGate()
        defer { gate.open() }
        setup.proposals.hold(.confirm, at: gate)
        let model = setup.model

        let first = Task { await model.save() }
        #expect(await gate.waitForArrivals(1))
        let second = Task { await model.save() }
        await settle()
        #expect(setup.proposals.count(.confirm) == 1)

        gate.open()
        let results = [await first.value, await second.value]
        await settle()

        #expect(setup.proposals.count(.confirm) == 1)
        #expect(results.contains(true))
        #expect(setup.harness.writing.calls.isEmpty)
        #expect(setup.harness.navigation.sheet == nil)
    }

    @Test("Nach erfolgreicher Bestätigung ruft ein weiteres save confirm nicht erneut")
    func secondSaveAfterConfirmDoesNothing() async {
        let setup = ProposalCase(.createTask(F.taskDraft()))
        await setup.model.load()

        let first = await setup.model.save()
        _ = await setup.model.save()
        await settle()

        #expect(first)
        #expect(setup.proposals.count(.confirm) == 1)
        #expect(setup.proposals.count(.cancel) == 0)
        #expect(setup.harness.writing.calls.isEmpty)
    }

    // Fall 21

    @Test("Vorschlag abbrechen: proposals.cancel mit der Vorschlags-ID, kein confirm, kein writing, Sheet schliesst")
    func cancelProposal() async {
        let setup = ProposalCase(.createTask(F.taskDraft()))
        await setup.model.load()
        setup.model.title = "verworfen"

        await setup.model.cancel()
        await settle()

        #expect(setup.proposals.calls.filter { $0.method == .cancel } == [.cancel(setup.proposal.id)])
        #expect(setup.proposals.count(.confirm) == 0)
        #expect(setup.harness.writing.calls.isEmpty)
        #expect(setup.harness.navigation.sheet == nil)
    }

    // Kein direktes Schreiben im Vorschlagsmodus

    @Test("delete im Modus proposal ist ohne Wirkung")
    func deleteInProposalDoesNothing() async {
        let item = F.task("Übung 3")
        var patch = TaskPatch()
        patch.title = .set("Übung 3 überarbeiten")
        let setup = ProposalCase(.updateTask(patch), target: item.id, items: [item])
        await setup.model.load()

        let deleted = await setup.model.delete()
        await settle()

        #expect(deleted == false)
        #expect(setup.harness.writing.calls.isEmpty)
        #expect(setup.proposals.decisionCount == 0)
        #expect(setup.harness.isSheetOpen)
    }

    @Test("addSubtask im Modus proposal schreibt nicht über writing")
    func addSubtaskInProposalWritesNothing() async {
        let setup = ProposalCase(.createTask(F.taskDraft()))
        await setup.model.load()

        await setup.model.addSubtask(title: "Teil A")
        await settle()

        #expect(setup.harness.writing.calls.isEmpty)
        #expect(setup.proposals.decisionCount == 0)
    }

    @Test("Beziehungsfelder im Vorschlag geändert: Bestätigung nur über confirm, nie über writing")
    func relationEditsInProposalGoThroughConfirm() async {
        let setup = ProposalCase(.createTask(F.taskDraft()))
        await setup.model.load()
        setup.model.earmark = F.day(9)
        setup.model.estimateMinutes = 45

        let saved = await setup.model.save()

        #expect(saved)
        #expect(setup.proposals.count(.confirm) == 1)
        #expect(setup.harness.writing.calls.isEmpty)
        if case .createTask(let replaced)? = setup.harness.confirmCalls.first?.replacing[setup.action.id] {
            #expect(replaced.earmark == F.day(9))
            #expect(replaced.estimateMinutes == 45)
        } else {
            Issue.record("replacing mit createTask erwartet")
        }
    }
}
