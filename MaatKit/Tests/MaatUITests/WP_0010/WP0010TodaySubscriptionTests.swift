import Foundation
import Testing
import MaatCore
import MaatFakes
import MaatUI

private typealias F = WP0010Fixtures

@Suite("WP_0010 TodayModel: Abonnement über start()", .timeLimit(.minutes(1)))
@MainActor
struct WP0010TodaySubscriptionTests {
    @Test("start(): ein neuer Stand aktualisiert das Modell (neuer Titel am selben Eintrag); Abbruch beendet die Schleife")
    func startFollowsUpdatesUntilCancelled() async throws {
        let world = F.world(at: F.at(2026, 12, 7, 8))
        let model = TodayModel(environment: world.environment, navigation: world.makeNavigation())
        let aufgabe = F.task("Wäsche machen", due: F.due(F.monday))
        let erster = F.snapshot([aufgabe])
        // Lese-Double und Strom zeigen stets denselben Stand, damit ein zusätzliches Lesen beim Start nichts verfälscht.
        world.reading.snapshotValue = erster

        let task = Task { await model.start() }
        #expect(await world.reading.snapshots.waitForSubscribers(1))

        world.reading.snapshots.yield(erster)
        #expect(await eventually { model.plan.due.map(\.id) == [aufgabe.id] })

        let umbenannt = F.renamed(aufgabe, to: "Wäsche aufhängen")
        let termin = F.event("Lerngruppe", F.at(2026, 12, 7, 9), minutes: 60)
        let zweiter = F.snapshot([umbenannt, termin])
        world.reading.snapshotValue = zweiter
        world.reading.snapshots.yield(zweiter)
        #expect(await eventually { model.plan.due.first?.title == "Wäsche aufhängen" })
        #expect(model.plan.due.map(\.id) == [aufgabe.id])
        #expect(model.plan.timed.map(\.id) == [termin.id])
        #expect(model.next?.id == termin.id)

        task.cancel()
        await task.value
        #expect(await eventually { world.reading.snapshots.activeSubscribers == 0 })
        let subscriptions = world.reading.count(.updates)

        let spaet = F.snapshot([F.renamed(aufgabe, to: "Nach dem Abbruch")])
        world.reading.snapshotValue = zweiter
        world.reading.snapshots.yield(spaet)
        await settle()
        #expect(model.plan.due.first?.title == "Wäsche aufhängen")
        #expect(world.reading.count(.updates) == subscriptions)
        #expect(world.writing.calls.isEmpty)
    }

    @Test("start(): jede Lieferung wird für den aktuellen focusDay und die aktuelle Uhr gerechnet")
    func startUsesCurrentFocusAndClock() async {
        let world = F.world(at: F.at(2026, 12, 7, 8))
        let navigation = world.makeNavigation()
        let model = TodayModel(environment: world.environment, navigation: navigation)
        let heute = F.event("Vorlesung", F.at(2026, 12, 7, 10), minutes: 60)
        let morgen = F.event("Labor", F.at(2026, 12, 8, 10), minutes: 60)
        let stand = F.snapshot([heute, morgen])
        world.reading.snapshotValue = stand

        let task = Task { await model.start() }
        #expect(await world.reading.snapshots.waitForSubscribers(1))
        world.reading.snapshots.yield(stand)
        #expect(await eventually { model.plan.timed.map(\.id) == [heute.id] })
        #expect(model.next?.id == heute.id)

        // Jede Lieferung ist ein neuer Stand (eigener Erzeugungszeitpunkt) mit denselben Einträgen.
        world.clock.set(F.at(2026, 12, 7, 10, 30))
        let spaeter = F.snapshot([heute, morgen], around: F.at(2026, 12, 7, 10, 30))
        world.reading.snapshotValue = spaeter
        world.reading.snapshots.yield(spaeter)
        #expect(await eventually { model.current?.id == heute.id })
        #expect(model.next == nil)

        navigation.shiftDay(by: 1, calendar: world.clock.calendar)
        let naechster = F.snapshot([heute, morgen], around: F.at(2026, 12, 7, 10, 31))
        world.reading.snapshotValue = naechster
        world.reading.snapshots.yield(naechster)
        #expect(await eventually { model.day == F.day(2026, 12, 8) })
        #expect(model.plan.timed.map(\.id) == [morgen.id])
        #expect(!model.showsOverdue)

        task.cancel()
        await task.value
    }

    @Test("start(): ein beendeter Strom führt zu keiner Schleife erneuter Abonnements")
    func finishedStreamDoesNotLoop() async {
        let world = F.world(at: F.at(2026, 12, 7, 8))
        let model = TodayModel(environment: world.environment, navigation: world.makeNavigation())
        world.reading.snapshotValue = F.snapshot([])

        let task = Task { await model.start() }
        #expect(await world.reading.snapshots.waitForSubscribers(1))
        world.reading.snapshots.finish()
        await settle()
        await settle()

        #expect(world.reading.count(.updates) <= 2)
        task.cancel()
        await task.value
        #expect(world.reading.snapshots.activeSubscribers == 0)
    }

    @Test("start(): Abbruch vor der ersten Lieferung beendet start() ohne Änderung")
    func cancelBeforeFirstDelivery() async {
        let world = F.world(at: F.at(2026, 12, 7, 8))
        let model = TodayModel(environment: world.environment, navigation: world.makeNavigation())
        world.reading.snapshotValue = F.snapshot([])

        let task = Task { await model.start() }
        #expect(await world.reading.snapshots.waitForSubscribers(1))
        task.cancel()
        await task.value

        #expect(await eventually { world.reading.snapshots.activeSubscribers == 0 })
        #expect(world.writing.calls.isEmpty)
        #expect(model.errorMessage == nil)
    }
}
