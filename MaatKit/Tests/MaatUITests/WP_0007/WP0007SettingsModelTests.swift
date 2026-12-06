import Foundation
import Testing
import MaatCore
import MaatFakes
import MaatUI

@Suite("WP_0007 SettingsModel: Zugriff und fixe Kalender", .timeLimit(.minutes(1)))
@MainActor
struct WP0007SettingsModelTests {
    private static let calendars = [
        UIFixtures.calendar("kalender-uni", title: "Uni"),
        UIFixtures.calendar("kalender-feiertage", title: "Feiertage", allowsModifications: false),
        UIFixtures.calendar("liste-aufgaben", title: "Aufgaben", entity: .reminder),
    ]

    private static func snapshot(fixed: Set<String>, access: [AppleEntity: AccessState] = [.event: .fullAccess, .reminder: .denied]) -> PlanningSnapshot {
        UIFixtures.snapshot(access: access, calendars: calendars, fixedCalendarIDs: fixed)
    }

    @Test("load(): Zugriff, Kalender und fixe Kalender aus dem Snapshot")
    func loadTakesSnapshot() async {
        let world = UITestEnvironment()
        world.reading.snapshotValue = Self.snapshot(fixed: ["kalender-uni"])
        let settings = SettingsModel(environment: world.environment)
        await settings.load()
        #expect(settings.access[.event] == .fullAccess)
        #expect(settings.access[.reminder] == .denied)
        #expect(Set(settings.calendars) == Set(Self.calendars))
        #expect(settings.calendars.count == Self.calendars.count)
        #expect(settings.fixedCalendarIDs == ["kalender-uni"])
        #expect(settings.errorMessage == nil)
    }

    @Test("apply(_:): Zugriff, Kalender und fixe Kalender aus dem übergebenen Snapshot")
    func applyTakesSnapshot() {
        let world = UITestEnvironment()
        let settings = SettingsModel(environment: world.environment)
        settings.apply(Self.snapshot(fixed: ["kalender-feiertage"], access: [.event: .writeOnly, .reminder: .fullAccess]))
        #expect(settings.access[.event] == .writeOnly)
        #expect(settings.access[.reminder] == .fullAccess)
        #expect(Set(settings.calendars) == Set(Self.calendars))
        #expect(settings.fixedCalendarIDs == ["kalender-feiertage"])
    }

    @Test("requestAccess ruft reading.requestAccess für die Art und übernimmt den Stand")
    func requestAccessTakesState() async {
        let world = UITestEnvironment()
        world.reading.snapshotValue = Self.snapshot(fixed: [], access: [.event: .notDetermined, .reminder: .notDetermined])
        world.reading.accessAnswers = [.reminder: .fullAccess, .event: .denied]
        let settings = SettingsModel(environment: world.environment)
        await settings.load()

        await settings.requestAccess(.reminder)
        #expect(world.reading.requestedAccess == [.reminder])
        #expect(settings.access[.reminder] == .fullAccess)

        await settings.requestAccess(.event)
        #expect(world.reading.requestedAccess == [.reminder, .event])
        #expect(settings.access[.event] == .denied)
        #expect(settings.errorMessage == nil)
    }

    @Test("requestAccess: ein Fehler erscheint als errorMessage")
    func requestAccessFailure() async {
        let world = UITestEnvironment()
        world.reading.snapshotValue = Self.snapshot(fixed: [], access: [.event: .notDetermined, .reminder: .notDetermined])
        world.reading.fail(.requestAccess, with: MaatError.unavailable("Testfehler"))
        let settings = SettingsModel(environment: world.environment)
        await settings.load()

        await settings.requestAccess(.event)
        #expect(world.reading.requestedAccess == [.event])
        let message = settings.errorMessage
        #expect(message != nil)
        #expect(message?.isEmpty == false)
    }

    @Test("setFixed ruft writing.setCalendarFixed")
    func setFixedCallsWriting() async {
        let world = UITestEnvironment()
        world.reading.snapshotValue = Self.snapshot(fixed: [])
        let settings = SettingsModel(environment: world.environment)
        await settings.load()
        // Der Stand nach dem Schreiben, falls das Modell neu liest.
        world.reading.snapshotValue = Self.snapshot(fixed: ["kalender-uni"])

        await settings.setFixed(calendarID: "kalender-uni", true)
        #expect(world.writing.calls == [.setCalendarFixed(calendarID: "kalender-uni", fixed: true)])
        #expect(settings.errorMessage == nil)
    }

    @Test("setFixed: bei Fehler bleibt die Anzeige beim tatsächlichen Stand, errorMessage gesetzt", arguments: [true, false])
    func setFixedFailureKeepsActualState(fixed: Bool) async {
        let world = UITestEnvironment()
        let actual: Set<String> = fixed ? [] : ["kalender-uni"]
        world.reading.snapshotValue = Self.snapshot(fixed: actual)
        world.writing.fail(.setCalendarFixed, with: MaatError.persistence("Testfehler"))
        let settings = SettingsModel(environment: world.environment)
        await settings.load()
        #expect(settings.fixedCalendarIDs == actual)

        await settings.setFixed(calendarID: "kalender-uni", fixed)
        #expect(world.writing.calls == [.setCalendarFixed(calendarID: "kalender-uni", fixed: fixed)])
        #expect(settings.fixedCalendarIDs == actual)
        let message = settings.errorMessage
        #expect(message != nil)
        #expect(message?.isEmpty == false)
    }
}
