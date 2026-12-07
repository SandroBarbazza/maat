import Foundation
import Testing
import MaatCore
import MaatFakes
import MaatUI

@Suite("WP_0007 Ohne Modell bedienbar (S1)", .timeLimit(.minutes(1)))
@MainActor
struct WP0007WithoutModelTests {
    @Test("chat.availability() == .notConfigured: Schale, Navigation und Einstellungen arbeiten ohne Fehler")
    func everythingWorksWithoutModel() async {
        let world = UITestEnvironment()
        world.chat.availabilityValue = .notConfigured
        world.chat.sendBehavior = .scripted([], finishing: ModelProviderError.notConfigured)
        world.providers.fail(.models, with: ModelProviderError.notConfigured)
        world.providers.selectionValue = nil
        #expect(await world.environment.chat.availability() == .notConfigured)

        let snapshot = UIFixtures.snapshot(
            calendars: [UIFixtures.calendar("kalender-uni")],
            areas: [UIFixtures.area("Lerngruppe", sortIndex: 0)]
        )
        world.reading.snapshotValue = snapshot
        world.proposals.pendingValue = []

        let navigation = world.makeNavigation()
        navigation.show(.week)
        navigation.shiftWeek(by: 1, calendar: world.clock.calendar)
        navigation.goToToday(world.today)
        navigation.toggleChat()
        navigation.toggleChat()
        #expect(navigation.focusDay == world.today)

        let shell = ShellModel(environment: world.environment, navigation: navigation)
        let task = Task { await shell.start() }
        #expect(await world.reading.snapshots.waitForSubscribers(1))
        #expect(await world.proposals.pendingUpdates.waitForSubscribers(1))
        world.reading.snapshots.yield(snapshot)
        world.proposals.pendingUpdates.yield([])
        #expect(await eventually { shell.areas.count == 1 })
        shell.apply(snapshot)
        shell.apply(pending: [])
        await shell.addArea()
        task.cancel()
        await task.value
        #expect(shell.errorMessage == nil)
        #expect(shell.pendingProposalCount == 0)

        let settings = SettingsModel(environment: world.environment)
        await settings.load()
        await settings.requestAccess(.event)
        await settings.setFixed(calendarID: "kalender-uni", true)
        settings.apply(snapshot)
        #expect(settings.errorMessage == nil)
        #expect(world.proposals.decisionCount == 0)
    }
}
