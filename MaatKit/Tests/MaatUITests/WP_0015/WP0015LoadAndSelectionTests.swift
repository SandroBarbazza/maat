import Foundation
import Testing
import MaatCore
import MaatFakes
import MaatUI

@Suite("WP_0015 RescheduleModel: Laden, Auswahl und Fehler beim Planen", .timeLimit(.minutes(1)))
@MainActor
struct WP0015LoadAndSelectionTests {
    // Fall 1

    @Test("load mit Anfrage ruft rescheduling.plan genau einmal mit dieser Anfrage und übernimmt den Plan")
    func loadWithRequestPlansOnce() async {
        let request = WP0015Fixtures.request()
        let planned = WP0015Fixtures.chainPlan(request: request)
        let harness = WP0015Harness.forRequest(request, planned: planned)

        await harness.model.load()

        #expect(harness.rescheduling.calls == [.plan(request)])
        #expect(harness.model.plan == planned)
    }

    @Test("load mit übergebenem Plan ruft rescheduling nicht auf und zeigt diesen Plan")
    func loadWithPlanDoesNotCallRescheduling() async {
        let plan = WP0015Fixtures.chainPlan()
        let harness = WP0015Harness.forPlan(plan)

        await harness.model.load()
        await settle()

        #expect(harness.rescheduling.calls.isEmpty)
        #expect(harness.model.plan == plan)
    }

    // Fall 2

    @Test("Nach load mit Anfrage sind alle Änderungen des Plans ausgewählt")
    func requestFlowSelectsAllChanges() async {
        let request = WP0015Fixtures.request()
        let planned = WP0015Fixtures.chainPlan(request: request)
        let harness = WP0015Harness.forRequest(request, planned: planned)

        await harness.model.load()

        #expect(harness.model.selected == Set(planned.changes.map(\.id)))
    }

    @Test("Nach load mit übergebenem Plan sind alle Änderungen ausgewählt")
    func planFlowSelectsAllChanges() async {
        let plan = WP0015Fixtures.chainPlan()
        let harness = WP0015Harness.forPlan(plan)

        await harness.model.load()

        #expect(harness.model.selected == Set(plan.changes.map(\.id)))
    }

    @Test("toggle wählt eine Änderung ab und wieder an, ohne andere zu berühren")
    func toggleDeselectsAndReselects() async {
        let plan = WP0015Fixtures.chainPlan()
        let all = Set(plan.changes.map(\.id))
        let second = plan.changes[1].id
        let third = plan.changes[2].id
        let harness = WP0015Harness.forPlan(plan)
        await harness.model.load()

        harness.model.toggle(second)
        #expect(harness.model.selected == all.subtracting([second]))

        harness.model.toggle(third)
        #expect(harness.model.selected == all.subtracting([second, third]))

        harness.model.toggle(second)
        #expect(harness.model.selected == all.subtracting([third]))

        harness.model.toggle(third)
        #expect(harness.model.selected == all)
    }

    // Fall 11

    @Test("Fehler von plan (accessDenied) erscheint als errorMessage, ohne Plan und ohne Schreibaufruf")
    func planFailureBecomesErrorMessage() async {
        let request = WP0015Fixtures.request()
        let harness = WP0015Harness.forRequest(request, planned: WP0015Fixtures.chainPlan(request: request))
        harness.rescheduling.fail(.plan, with: MaatError.accessDenied(.event))

        await harness.model.load()

        let message = harness.model.errorMessage
        #expect(message != nil)
        #expect(message?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
        #expect(harness.model.plan == nil)
        #expect(harness.model.selected.isEmpty)
        #expect(harness.rescheduling.count(.plan) == 1)
        #expect(harness.rescheduling.count(.apply) == 0)
        #expect(harness.model.isApplying == false)
    }

    @Test("Nach einem Fehler von plan sendet confirm nichts")
    func confirmAfterPlanFailureSendsNothing() async {
        let request = WP0015Fixtures.request()
        let harness = WP0015Harness.forRequest(request, planned: WP0015Fixtures.chainPlan(request: request))
        harness.rescheduling.fail(.plan, with: MaatError.accessDenied(.event))
        await harness.model.load()

        await harness.model.confirm()
        await settle()

        #expect(harness.rescheduling.count(.apply) == 0)
        #expect(harness.world.writing.calls.isEmpty)
    }

    @Test("Ein beliebiger Fehler von plan führt ebenfalls zu errorMessage")
    func otherPlanFailureBecomesErrorMessage() async {
        let request = WP0015Fixtures.request()
        let harness = WP0015Harness.forRequest(request, planned: nil)
        harness.rescheduling.fail(.plan, with: MaatError.unavailable("Testdienst"))

        await harness.model.load()

        #expect(harness.model.errorMessage?.isEmpty == false)
        #expect(harness.model.plan == nil)
        #expect(harness.rescheduling.count(.apply) == 0)
    }
}
