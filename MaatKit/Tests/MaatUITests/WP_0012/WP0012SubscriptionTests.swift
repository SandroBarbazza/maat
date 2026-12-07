import Foundation
import Testing
import MaatCore
import MaatFakes
import MaatUI

@Suite("WP_0012 KanbanModel und AreaModel: Abonnement des Planungsstands", .timeLimit(.minutes(1)))
@MainActor
struct WP0012SubscriptionTests {
    @Test("KanbanModel.start() übernimmt Snapshots aus reading.updates(), auch mit geändertem Titel (P2)")
    func kanbanFollowsUpdates() async {
        let harness = WP0012KanbanHarness(applySnapshot: false)
        let task = Task { await harness.model.start() }
        #expect(await harness.world.reading.snapshots.waitForSubscribers(1))

        harness.world.reading.snapshots.yield(harness.plan.snapshot)
        #expect(await eventually {
            harness.model.board == Projections.kanban(areaIDs: nil, in: harness.plan.snapshot)
        })

        var plan = harness.plan
        plan.openTask.title = "Skript zusammenfassen"
        plan.openTask.reminder?.title = "Skript zusammenfassen"
        harness.world.reading.snapshotValue = plan.snapshot
        harness.world.reading.snapshots.yield(plan.snapshot)
        #expect(await eventually {
            harness.model.board == Projections.kanban(areaIDs: nil, in: plan.snapshot)
        })
        #expect(WP0012Fixtures.column(of: plan.openTask.id, in: harness.model.board) == .open)

        task.cancel()
        await task.value
    }

    @Test("KanbanModel: Abbruch der Task beendet das Abonnement; danach ändert ein Snapshot nichts")
    func kanbanSubscriptionEndsOnCancel() async {
        let harness = WP0012KanbanHarness(applySnapshot: false)
        let task = Task { await harness.model.start() }
        #expect(await harness.world.reading.snapshots.waitForSubscribers(1))
        harness.world.reading.snapshots.yield(harness.plan.snapshot)
        #expect(await eventually {
            harness.model.board == Projections.kanban(areaIDs: nil, in: harness.plan.snapshot)
        })

        task.cancel()
        await task.value
        #expect(await eventually { harness.world.reading.snapshots.activeSubscribers == 0 })

        let before = harness.model.board
        harness.world.reading.snapshots.yield(UIFixtures.snapshot())
        await settle()
        #expect(harness.model.board == before)
    }

    @Test("AreaModel.start() übernimmt Snapshots aus reading.updates()")
    func areaFollowsUpdates() async throws {
        let world = UITestEnvironment()
        var plan = WP0012AreaPlan()
        let model = AreaModel(areaID: plan.area.id, environment: world.environment, navigation: world.makeNavigation())
        world.reading.snapshotValue = plan.snapshot
        let task = Task { await model.start() }
        #expect(await world.reading.snapshots.waitForSubscribers(1))

        world.reading.snapshots.yield(plan.snapshot)
        #expect(await eventually { model.area?.name == "Bereich Alpha" })

        plan.area.name = "Bereich Gamma"
        world.reading.snapshotValue = plan.snapshot
        world.reading.snapshots.yield(plan.snapshot)
        #expect(await eventually { model.area?.name == "Bereich Gamma" })
        #expect(model.overview == Projections.overview(areaIDs: [plan.area.id], in: plan.snapshot))

        task.cancel()
        await task.value
    }

    @Test("AreaModel: Abbruch der Task beendet das Abonnement; danach ändert ein Snapshot nichts")
    func areaSubscriptionEndsOnCancel() async {
        let world = UITestEnvironment()
        let plan = WP0012AreaPlan()
        let model = AreaModel(areaID: plan.area.id, environment: world.environment, navigation: world.makeNavigation())
        world.reading.snapshotValue = plan.snapshot
        let task = Task { await model.start() }
        #expect(await world.reading.snapshots.waitForSubscribers(1))
        world.reading.snapshots.yield(plan.snapshot)
        #expect(await eventually { model.area == plan.area })

        task.cancel()
        await task.value
        #expect(await eventually { world.reading.snapshots.activeSubscribers == 0 })

        world.reading.snapshots.yield(UIFixtures.snapshot())
        await settle()
        #expect(model.area == plan.area)
    }
}
