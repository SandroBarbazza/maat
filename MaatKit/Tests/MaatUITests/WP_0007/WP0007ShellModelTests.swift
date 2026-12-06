import Foundation
import Testing
import MaatCore
import MaatFakes
import MaatUI

@Suite("WP_0007 ShellModel: Stand, Abonnement und neuer Bereich", .timeLimit(.minutes(1)))
@MainActor
struct WP0007ShellModelTests {
    @Test("apply(_:) übernimmt nur nicht archivierte Bereiche, nach sortIndex")
    func applyFiltersAndSortsAreas() {
        let world = UITestEnvironment()
        let shell = ShellModel(environment: world.environment, navigation: world.makeNavigation())
        let mathe = UIFixtures.area("Mathematik", sortIndex: 2)
        let archiv = UIFixtures.area("Altes Semester", sortIndex: 0, archivedAt: UIFixtures.referenceDate)
        let lerngruppe = UIFixtures.area("Lerngruppe", sortIndex: 1)
        let sport = UIFixtures.area("Sport", sortIndex: 3)
        shell.apply(UIFixtures.snapshot(areas: [mathe, archiv, sport, lerngruppe]))
        #expect(shell.areas.map(\.id) == [lerngruppe.id, mathe.id, sport.id])
        #expect(shell.areas == [lerngruppe, mathe, sport])
    }

    @Test("apply(_:) übernimmt die Hinweise des Stands")
    func applyTakesIssues() {
        let world = UITestEnvironment()
        let shell = ShellModel(environment: world.environment, navigation: world.makeNavigation())
        let issues: [PlanningIssue] = [.accessMissing(.reminder), .sourceUnavailable(calendarID: "kalender-uni"), .loadFailed("Test")]
        shell.apply(UIFixtures.snapshot(issues: issues))
        #expect(shell.issues == issues)
        shell.apply(UIFixtures.snapshot(issues: []))
        #expect(shell.issues.isEmpty)
    }

    @Test("apply(_:) ersetzt den vorherigen Stand")
    func applyReplaces() {
        let world = UITestEnvironment()
        let shell = ShellModel(environment: world.environment, navigation: world.makeNavigation())
        let first = UIFixtures.area("Lerngruppe", sortIndex: 0)
        let second = UIFixtures.area("Mathematik", sortIndex: 0)
        shell.apply(UIFixtures.snapshot(areas: [first]))
        shell.apply(UIFixtures.snapshot(areas: [second]))
        #expect(shell.areas.map(\.id) == [second.id])
    }

    @Test("start(): ein neuer Snapshot aus reading.updates() aktualisiert die Bereiche; Abbruch beendet die Schleife")
    func startFollowsSnapshotsUntilCancelled() async {
        let world = UITestEnvironment()
        let shell = ShellModel(environment: world.environment, navigation: world.makeNavigation())
        // Lese-Double und Strom zeigen stets denselben Stand, damit ein zusätzliches Lesen beim Start nichts verfälscht.
        let mathe = UIFixtures.area("Mathematik", sortIndex: 1)
        let lerngruppe = UIFixtures.area("Lerngruppe", sortIndex: 0)
        let first = UIFixtures.snapshot(areas: [mathe, lerngruppe], issues: [.accessMissing(.event)])
        world.reading.snapshotValue = first
        let task = Task { await shell.start() }
        #expect(await world.reading.snapshots.waitForSubscribers(1))

        world.reading.snapshots.yield(first)
        #expect(await eventually { shell.areas.map(\.id) == [lerngruppe.id, mathe.id] })
        #expect(shell.issues == [.accessMissing(.event)])

        let sport = UIFixtures.area("Sport", sortIndex: 0)
        let second = UIFixtures.snapshot(areas: [sport])
        world.reading.snapshotValue = second
        world.reading.snapshots.yield(second)
        #expect(await eventually { shell.areas.map(\.id) == [sport.id] })

        task.cancel()
        await task.value

        let late = UIFixtures.area("Nach dem Abbruch", sortIndex: 0)
        world.reading.snapshots.yield(UIFixtures.snapshot(areas: [late]))
        await settle()
        #expect(shell.areas.map(\.id) == [sport.id])
        #expect(world.proposals.decisionCount == 0)
    }

    @Test("addArea(): saveArea mit nicht leerem Namen und nächstem sortIndex, danach Route .area(id)")
    func addAreaSavesAndShows() async {
        let world = UITestEnvironment()
        let navigation = world.makeNavigation()
        let shell = ShellModel(environment: world.environment, navigation: navigation)
        let snapshot = UIFixtures.snapshot(areas: [
            UIFixtures.area("Lerngruppe", sortIndex: 0),
            UIFixtures.area("Mathematik", sortIndex: 4),
            UIFixtures.area("Sport", sortIndex: 1),
        ])
        world.reading.snapshotValue = snapshot
        shell.apply(snapshot)

        await shell.addArea()

        #expect(world.writing.count(.saveArea) == 1)
        let saved = world.writing.savedAreas.first
        #expect(saved != nil)
        if let saved {
            #expect(!saved.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            #expect(saved.sortIndex > 4)
            #expect(!snapshot.areas.map(\.id).contains(saved.id))
            #expect(navigation.route == .area(saved.id))
        }
        #expect(shell.errorMessage == nil)
    }

    @Test("addArea(): ein Fehler erscheint als errorMessage, die Route bleibt")
    func addAreaFailureKeepsRoute() async {
        let world = UITestEnvironment()
        let navigation = world.makeNavigation()
        navigation.route = .week
        let shell = ShellModel(environment: world.environment, navigation: navigation)
        let snapshot = UIFixtures.snapshot(areas: [UIFixtures.area("Lerngruppe", sortIndex: 0)])
        world.reading.snapshotValue = snapshot
        shell.apply(snapshot)
        world.writing.fail(.saveArea, with: MaatError.persistence("Testfehler"))

        await shell.addArea()

        #expect(world.writing.count(.saveArea) == 1)
        #expect(navigation.route == .week)
        let message = shell.errorMessage
        #expect(message != nil)
        #expect(message?.isEmpty == false)
    }
}
