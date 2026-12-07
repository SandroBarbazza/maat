import Foundation
import Testing
import MaatCore
import MaatFakes
import MaatUI

private typealias F = WP0010Fixtures

@Suite("WP_0010 TodayModel: Tagesplan, Zugriff und Blättern", .timeLimit(.minutes(1)))
@MainActor
struct WP0010TodayPlanTests {
    @Test("P1: Termine und Erinnerungen ohne maat-Daten erscheinen vollständig im Plan des Tages")
    func existingAppleDataAppearsWithoutAreas() throws {
        let world = F.world(at: F.at(2026, 12, 7, 8))
        let navigation = world.makeNavigation()
        let model = TodayModel(environment: world.environment, navigation: navigation)

        let seminar = F.event("Seminar Statistik", F.at(2026, 12, 7, 10), minutes: 90)
        let ferientag = F.allDayEvent("Projekttag", on: F.monday)
        let abgabe = F.task("Übungsblatt abgeben", due: F.due(F.monday))
        let anruf = F.task("Velo abholen", due: DueDate(date: F.at(2026, 12, 7, 14), hasTime: true))
        let liegengeblieben = F.task("Formular ausfüllen", due: F.due(F.day(2026, 12, 4)))
        let morgen = F.event("Lerngruppe", F.at(2026, 12, 8, 10), minutes: 60)
        let items = [morgen, liegengeblieben, anruf, abgabe, ferientag, seminar]
        for item in items {
            #expect(item.record == nil)
            #expect(item.areaIDs.isEmpty)
        }

        model.apply(F.snapshot(items))

        #expect(model.day == F.monday)
        #expect(model.plan.day == F.monday)
        #expect(model.plan.timed.map(\.id) == [seminar.id])
        #expect(model.plan.allDay.map(\.id) == [ferientag.id])
        #expect(Set(model.plan.due.map(\.id)) == [abgabe.id, anruf.id])
        #expect(model.plan.overdue.map(\.id) == [liegengeblieben.id])
        #expect(!F.allIDs(model.plan).contains(morgen.id))
        let shown = try #require(F.find(seminar.id, in: model.plan))
        #expect(shown.title == "Seminar Statistik")
    }

    @Test("apply(_:) übernimmt Zugriffsstand und Hinweise des Stands")
    func applyTakesAccessAndIssues() {
        let world = F.world()
        let model = TodayModel(environment: world.environment, navigation: world.makeNavigation())
        let issues: [PlanningIssue] = [.sourceUnavailable(calendarID: "kalender-uni"), .loadFailed("Testgrund")]
        model.apply(UIFixtures.snapshot(
            access: [.event: .fullAccess, .reminder: .writeOnly],
            issues: issues
        ))
        #expect(model.access == [.event: .fullAccess, .reminder: .writeOnly])
        #expect(model.issues == issues)

        model.apply(UIFixtures.snapshot(issues: []))
        #expect(model.access == [.event: .fullAccess, .reminder: .fullAccess])
        #expect(model.issues.isEmpty)
    }

    @Test("Ohne Zugriff: access nennt den Stand, der Plan ist leer, die Hinweise nennen den fehlenden Zugriff")
    func withoutAccessPlanIsEmpty() {
        let world = F.world()
        let model = TodayModel(environment: world.environment, navigation: world.makeNavigation())
        let issues: [PlanningIssue] = [.accessMissing(.event), .accessMissing(.reminder)]
        model.apply(UIFixtures.snapshot(
            access: [.event: .denied, .reminder: .notDetermined],
            items: [],
            issues: issues
        ))
        #expect(model.access[.event] == .denied)
        #expect(model.access[.reminder] == .notDetermined)
        #expect(model.issues == issues)
        #expect(F.isEmpty(model.plan))
        #expect(model.current == nil)
        #expect(model.next == nil)
        #expect(model.overlapping.isEmpty)
        #expect(model.errorMessage == nil)
    }

    @Test("Teilweiser Zugriff: nur Erinnerungen erlaubt; access nennt beide Stände, Aufgaben erscheinen")
    func partialAccess() {
        let world = F.world()
        let model = TodayModel(environment: world.environment, navigation: world.makeNavigation())
        let aufgabe = F.task("Bibliotheksbuch zurückgeben", due: F.due(F.monday))
        model.apply(UIFixtures.snapshot(
            access: [.event: .denied, .reminder: .fullAccess],
            items: [aufgabe],
            issues: [.accessMissing(.event)]
        ))
        #expect(model.access == [.event: .denied, .reminder: .fullAccess])
        #expect(model.issues == [.accessMissing(.event)])
        #expect(model.plan.due.map(\.id) == [aufgabe.id])
        #expect(model.plan.timed.isEmpty)
    }

    @Test("Blättern: apply(_:) rechnet für den focusDay zum Zeitpunkt des Aufrufs")
    func applyFollowsFocusDay() {
        let world = F.world(at: F.at(2026, 12, 7, 8))
        let navigation = world.makeNavigation()
        let model = TodayModel(environment: world.environment, navigation: navigation)
        let heute = F.event("Vorlesung Analysis", F.at(2026, 12, 7, 10), minutes: 90)
        let morgen = F.event("Laborpraktikum", F.at(2026, 12, 8, 13), minutes: 120)
        let gestern = F.event("Sport", F.at(2026, 12, 6, 18), minutes: 60)
        let snapshot = F.snapshot([gestern, heute, morgen])

        navigation.shiftDay(by: 1, calendar: world.clock.calendar)
        model.apply(snapshot)
        #expect(model.day == F.day(2026, 12, 8))
        #expect(model.plan.day == F.day(2026, 12, 8))
        #expect(model.plan.timed.map(\.id) == [morgen.id])

        navigation.shiftDay(by: -2, calendar: world.clock.calendar)
        model.apply(snapshot)
        #expect(model.day == F.day(2026, 12, 6))
        #expect(model.plan.timed.map(\.id) == [gestern.id])

        navigation.goToToday(world.today)
        model.apply(snapshot)
        #expect(model.day == F.monday)
        #expect(model.plan.timed.map(\.id) == [heute.id])
    }

    @Test("Vorgemerkte Aufgabe: «Vorgemerkt» am Vormerktag, «Fällig» am Fälligkeitstag")
    func earmarkAndDueOnDifferentDays() {
        let world = F.world(at: F.at(2026, 12, 7, 8))
        let navigation = world.makeNavigation()
        let model = TodayModel(environment: world.environment, navigation: navigation)
        let tests = F.earmarkedTask("Tests schreiben", earmark: F.day(2026, 12, 9), due: F.due(F.day(2026, 12, 10)))
        let snapshot = F.snapshot([tests])

        navigation.focusDay = F.day(2026, 12, 9)
        model.apply(snapshot)
        #expect(model.plan.earmarked.map(\.id) == [tests.id])
        #expect(!model.plan.due.map(\.id).contains(tests.id))

        navigation.focusDay = F.day(2026, 12, 10)
        model.apply(snapshot)
        #expect(model.plan.due.map(\.id) == [tests.id])
        #expect(!model.plan.earmarked.map(\.id).contains(tests.id))

        navigation.focusDay = F.day(2026, 12, 8)
        model.apply(snapshot)
        #expect(!F.allIDs(model.plan).contains(tests.id))
    }

    @Test("P2: Ein neuer Titel aus einem neuen Stand erscheint am selben Eintrag")
    func renamedTitleKeepsIdentity() throws {
        let world = F.world(at: F.at(2026, 12, 7, 8))
        let model = TodayModel(environment: world.environment, navigation: world.makeNavigation())
        let vorher = F.task("Wäsche machen", due: F.due(F.monday))
        model.apply(F.snapshot([vorher]))
        #expect(model.plan.due.map(\.title) == ["Wäsche machen"])

        let nachher = F.renamed(vorher, to: "Wäsche aufhängen")
        model.apply(F.snapshot([nachher]))

        #expect(model.plan.due.count == 1)
        let shown = try #require(model.plan.due.first)
        #expect(shown.id == vorher.id)
        #expect(shown.title == "Wäsche aufhängen")
        #expect(F.allIDs(model.plan).filter { $0 == vorher.id }.count == 1)
    }

    @Test("Schreibgeschützte Einträge bleiben im Plan und behalten ihre Kennzeichnung")
    func readOnlyItemsStayMarked() throws {
        let world = F.world(at: F.at(2026, 12, 7, 8))
        let model = TodayModel(environment: world.environment, navigation: world.makeNavigation())
        let feiertag = F.event("Kolloquium", F.at(2026, 12, 7, 16), minutes: 60, calendarID: "kalender-abo", isReadOnly: true)
        let geteilt = F.task("Geteilte Aufgabe", due: F.due(F.monday), isReadOnly: true)
        model.apply(F.snapshot([feiertag, geteilt]))

        let event = try #require(F.find(feiertag.id, in: model.plan))
        #expect(event.isReadOnly)
        let task = try #require(F.find(geteilt.id, in: model.plan))
        #expect(task.isReadOnly)
    }
}
