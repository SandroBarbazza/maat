import Foundation
import Testing
import MaatCore
import MaatFakes
import MaatUI

@Suite("WP_0015 RescheduleModel: Bestätigen, Abbrechen und Teilfehler", .timeLimit(.minutes(1)))
@MainActor
struct WP0015ConfirmTests {
    // Fall 3

    @Test("Vor confirm wird rescheduling.apply nie aufgerufen (Anfrage, Auswahl, Texte)")
    func nothingIsWrittenBeforeConfirm() async {
        let request = WP0015Fixtures.request()
        let planned = WP0015Fixtures.chainPlan(request: request)
        let harness = WP0015Harness.forRequest(request, planned: planned)

        await harness.model.load()
        harness.model.toggle(planned.changes[0].id)
        harness.model.toggle(planned.changes[0].id)
        harness.model.toggle(planned.changes[2].id)
        for conflict in planned.conflicts {
            _ = harness.model.conflictText(conflict)
        }
        for change in planned.changes {
            _ = harness.model.causeText(change.cause)
            for warning in change.warnings {
                _ = harness.model.warningText(warning)
            }
        }
        await settle()

        #expect(harness.rescheduling.calls == [.plan(request)])
        #expect(harness.world.writing.calls.isEmpty)
        #expect(harness.model.result == nil)
        #expect(harness.navigation.sheet == harness.openSheet)
    }

    @Test("Vor confirm wird rescheduling.apply nie aufgerufen (übergebener Plan)")
    func nothingIsWrittenBeforeConfirmWithGivenPlan() async {
        let plan = WP0015Fixtures.chainPlan()
        let harness = WP0015Harness.forPlan(plan)

        await harness.model.load()
        harness.model.toggle(plan.changes[1].id)
        await settle()

        #expect(harness.rescheduling.calls.isEmpty)
        #expect(harness.world.writing.calls.isEmpty)
        #expect(harness.navigation.sheet == harness.openSheet)
    }

    @Test("cancel schliesst das Sheet ohne Aufruf von apply")
    func cancelClosesWithoutApply() async {
        let request = WP0015Fixtures.request()
        let harness = WP0015Harness.forRequest(request, planned: WP0015Fixtures.chainPlan(request: request))
        await harness.model.load()

        harness.model.cancel()
        await settle()

        #expect(harness.navigation.sheet == nil)
        #expect(harness.rescheduling.calls == [.plan(request)])
        #expect(harness.world.writing.calls.isEmpty)
    }

    @Test("cancel bei übergebenem Plan schliesst ohne jeden Aufruf von rescheduling")
    func cancelWithGivenPlanMakesNoCall() async {
        let harness = WP0015Harness.forPlan(WP0015Fixtures.chainPlan())
        await harness.model.load()

        harness.model.cancel()
        await settle()

        #expect(harness.navigation.sheet == nil)
        #expect(harness.rescheduling.calls.isEmpty)
        #expect(harness.world.writing.calls.isEmpty)
    }

    // Fall 4

    @Test("confirm übergibt den Plan und genau die ausgewählten IDs (P5: Einzelauswahl, gemeinsame Bestätigung)")
    func confirmSendsExactlyTheSelection() async {
        let request = WP0015Fixtures.request()
        let planned = WP0015Fixtures.chainPlan(request: request)
        let harness = WP0015Harness.forRequest(request, planned: planned)
        await harness.model.load()
        harness.model.toggle(planned.changes[1].id)

        await harness.model.confirm()

        let calls = harness.applyCalls
        #expect(calls.count == 1)
        #expect(calls.first?.plan == planned)
        #expect(calls.first?.selected == [planned.changes[0].id, planned.changes[2].id])
        #expect(harness.rescheduling.count(.plan) == 1)
    }

    @Test("confirm mit genau einer gewählten Änderung sendet nur diese")
    func confirmSendsSingleSelection() async {
        let plan = WP0015Fixtures.chainPlan()
        let harness = WP0015Harness.forPlan(plan)
        await harness.model.load()
        harness.model.toggle(plan.changes[0].id)
        harness.model.toggle(plan.changes[2].id)

        await harness.model.confirm()

        let calls = harness.applyCalls
        #expect(calls.count == 1)
        #expect(calls.first?.plan == plan)
        #expect(calls.first?.selected == [plan.changes[1].id])
    }

    @Test("confirm ohne Abwahl sendet alle Änderungen des Plans in einem Aufruf")
    func confirmSendsAllByDefault() async {
        let plan = WP0015Fixtures.chainPlan()
        let harness = WP0015Harness.forPlan(plan)
        await harness.model.load()

        await harness.model.confirm()

        let calls = harness.applyCalls
        #expect(calls.count == 1)
        #expect(calls.first?.plan == plan)
        #expect(calls.first?.selected == Set(plan.changes.map(\.id)))
    }

    // Fall 5

    @Test("Alles übernommen: Sheet geschlossen, isApplying zurückgesetzt")
    func fullSuccessClosesSheet() async {
        let plan = WP0015Fixtures.chainPlan()
        let harness = WP0015Harness.forPlan(plan)
        await harness.model.load()
        harness.model.toggle(plan.changes[2].id)

        await harness.model.confirm()

        #expect(harness.applyCalls.count == 1)
        #expect(harness.navigation.sheet == nil)
        #expect(harness.model.isApplying == false)
    }

    @Test("Nach vollständiger Übernahme sendet ein weiteres confirm nichts erneut")
    func secondConfirmAfterSuccessSendsNothing() async {
        let plan = WP0015Fixtures.chainPlan()
        let harness = WP0015Harness.forPlan(plan)
        await harness.model.load()

        await harness.model.confirm()
        await harness.model.confirm()
        await settle()

        #expect(harness.applyCalls.count == 1)
        for change in plan.changes {
            #expect(harness.timesSent(change.id) == 1)
        }
    }

    @Test("Teilfehler: Sheet bleibt offen, Ergebnis nennt Übernommene und je Fehler den Grund")
    func partialFailureKeepsSheetOpen() async {
        let plan = WP0015Fixtures.chainPlan()
        let first = plan.changes[0].id
        let second = plan.changes[1].id
        let third = plan.changes[2].id
        let harness = WP0015Harness.forPlan(plan)
        await harness.model.load()
        harness.rescheduling.applyAnswer = ApplyResult(
            applied: [first],
            failed: [second: .stale("Testeintrag geändert"), third: .readOnly(calendarID: "kalender-test")]
        )

        await harness.model.confirm()

        #expect(harness.applyCalls.count == 1)
        #expect(harness.navigation.sheet == harness.openSheet)
        #expect(harness.model.isApplying == false)
        let result = harness.model.result
        #expect(result != nil)
        #expect(result?.applied.contains(first) == true)
        #expect(result?.failed[second] == .stale("Testeintrag geändert"))
        #expect(result?.failed[third] == .readOnly(calendarID: "kalender-test"))
        #expect(result?.failed[first] == nil)
    }

    @Test("Teilfehler: zweites confirm sendet keine übernommene und keine abgewählte Änderung erneut")
    func secondConfirmAfterPartialFailureSkipsApplied() async {
        let plan = WP0015Fixtures.chainPlan()
        let first = plan.changes[0].id
        let second = plan.changes[1].id
        let third = plan.changes[2].id
        let harness = WP0015Harness.forPlan(plan)
        await harness.model.load()
        harness.model.toggle(third)
        harness.rescheduling.applyAnswer = ApplyResult(applied: [first], failed: [second: .stale("Testeintrag geändert")])

        await harness.model.confirm()
        #expect(harness.applyCalls.map(\.selected) == [[first, second]])
        #expect(harness.navigation.sheet == harness.openSheet)

        // Zweiter Versuch: das Double übernimmt jetzt alles, was gesendet wird.
        harness.rescheduling.applyAnswer = nil
        await harness.model.confirm()
        await settle()

        let calls = harness.applyCalls
        #expect(calls.count <= 2)
        if calls.count == 2 {
            #expect(calls[1].selected.isSubset(of: [second]))
            #expect(!calls[1].selected.isEmpty)
        }
        #expect(harness.timesSent(first) == 1)
        #expect(harness.timesSent(third) == 0)
        #expect(harness.navigation.sheet == nil)
    }

    @Test("Teilfehler: eine übernommene Änderung wird auch nach erneutem Anwählen nicht wieder gesendet")
    func appliedChangeIsNotResentAfterReselecting() async {
        let plan = WP0015Fixtures.chainPlan()
        let first = plan.changes[0].id
        let second = plan.changes[1].id
        let third = plan.changes[2].id
        let harness = WP0015Harness.forPlan(plan)
        await harness.model.load()
        harness.rescheduling.applyAnswer = ApplyResult(applied: [first, third], failed: [second: .notFound("Testeintrag")])

        await harness.model.confirm()
        #expect(harness.navigation.sheet == harness.openSheet)

        // Der Nutzer versucht, die übernommenen Änderungen erneut anzuwählen.
        if !harness.model.selected.contains(first) {
            harness.model.toggle(first)
        }
        if !harness.model.selected.contains(third) {
            harness.model.toggle(third)
        }
        harness.rescheduling.applyAnswer = nil
        await harness.model.confirm()
        await settle()

        #expect(harness.timesSent(first) == 1)
        #expect(harness.timesSent(third) == 1)
        for call in harness.applyCalls.dropFirst() {
            #expect(call.selected.isSubset(of: [second]))
        }
    }

    @Test("apply wirft: nichts gilt als übernommen, das Sheet bleibt offen, isApplying zurückgesetzt")
    func applyThrowingKeepsSheetOpen() async {
        let plan = WP0015Fixtures.chainPlan()
        let harness = WP0015Harness.forPlan(plan)
        await harness.model.load()
        harness.rescheduling.fail(.apply, with: MaatError.unavailable("Testdienst"))

        await harness.model.confirm()

        #expect(harness.applyCalls.count == 1)
        #expect(harness.navigation.sheet == harness.openSheet)
        #expect(harness.model.isApplying == false)
    }

    // Fall 6

    @Test("Leere Auswahl: confirm ruft apply nicht auf und schliesst das Sheet")
    func emptySelectionSendsNothingAndCloses() async {
        let plan = WP0015Fixtures.chainPlan()
        let harness = WP0015Harness.forPlan(plan)
        await harness.model.load()
        for change in plan.changes {
            harness.model.toggle(change.id)
        }
        #expect(harness.model.selected.isEmpty)

        await harness.model.confirm()
        await settle()

        #expect(harness.rescheduling.count(.apply) == 0)
        #expect(harness.world.writing.calls.isEmpty)
        #expect(harness.navigation.sheet == nil)
    }

    // Fall 7

    @Test("Plan nur mit Konflikten: nichts ausgewählt, Konflikttexte vorhanden, confirm sendet nichts")
    func conflictOnlyPlan() async {
        let request = WP0015Fixtures.request()
        let planned = WP0015Fixtures.conflictOnlyPlan(request: request)
        let harness = WP0015Harness.forRequest(request, planned: planned)

        await harness.model.load()

        #expect(harness.model.plan == planned)
        #expect(harness.model.selected.isEmpty)
        let texts = planned.conflicts.map { harness.model.conflictText($0) }
        #expect(texts.count == 2)
        #expect(texts[0].contains("Vorlesung"))
        #expect(texts[1].contains("Lernblock"))

        await harness.model.confirm()
        await settle()

        #expect(harness.rescheduling.count(.apply) == 0)
        #expect(harness.navigation.sheet == nil)
    }

    @Test("Plan nur mit Konflikten: cancel schliesst ohne Aufruf von apply")
    func conflictOnlyPlanCancel() async {
        let harness = WP0015Harness.forPlan(WP0015Fixtures.conflictOnlyPlan())
        await harness.model.load()

        harness.model.cancel()
        await settle()

        #expect(harness.navigation.sheet == nil)
        #expect(harness.rescheduling.calls.isEmpty)
    }

    // Fall 12

    @Test("Während confirm läuft, ist isApplying gesetzt; ein zweiter Aufruf in dieser Zeit sendet nichts doppelt")
    func concurrentConfirmSendsOnce() async {
        let plan = WP0015Fixtures.chainPlan()
        let harness = WP0015Harness.forPlan(plan)
        await harness.model.load()
        let gate = CallGate()
        defer { gate.open() }
        harness.rescheduling.hold(.apply, at: gate)
        let model = harness.model
        #expect(model.isApplying == false)

        let first = Task { await model.confirm() }
        #expect(await gate.waitForArrivals(1))
        #expect(model.isApplying)

        let second = Task { await model.confirm() }
        await settle()
        #expect(harness.rescheduling.count(.apply) == 1)
        #expect(model.isApplying)

        gate.open()
        await first.value
        await second.value
        await settle()

        #expect(harness.rescheduling.count(.apply) == 1)
        for change in plan.changes {
            #expect(harness.timesSent(change.id) == 1)
        }
        #expect(model.isApplying == false)
        #expect(harness.navigation.sheet == nil)
    }
}
