import Foundation
import Testing
import MaatCore
import MaatFakes
import MaatUI

private typealias F = WP0010Fixtures

@Suite("WP_0010 TodayModel: Jetzt, Als Nächstes, Überschneidungen und Überfälliges", .timeLimit(.minutes(1)))
@MainActor
struct WP0010TodayNowTests {
    // MARK: current und next

    @Test("Laufender Block: current ist der Block, der jetzt läuft; next der nächste danach")
    func runningBlock() {
        let world = F.world(at: F.at(2026, 12, 7, 10, 15))
        let model = TodayModel(environment: world.environment, navigation: world.makeNavigation())
        let frueh = F.event("Morgenroutine", F.at(2026, 12, 7, 9), minutes: 30)
        let block = F.event("Arbeitsblock Bericht", F.at(2026, 12, 7, 10), minutes: 60, isWorkBlock: true)
        let mittag = F.event("Mittagessen", F.at(2026, 12, 7, 13), minutes: 60)
        let spaet = F.event("Chorprobe", F.at(2026, 12, 7, 19), minutes: 90)
        model.apply(F.snapshot([spaet, mittag, frueh, block]))

        #expect(model.current?.id == block.id)
        #expect(model.next?.id == mittag.id)
    }

    @Test("Kein laufender Eintrag: current ist leer, next der nächste spätere Eintrag des Tages")
    func nothingRunning() {
        let world = F.world(at: F.at(2026, 12, 7, 11, 30))
        let model = TodayModel(environment: world.environment, navigation: world.makeNavigation())
        let vorbei = F.event("Vorlesung", F.at(2026, 12, 7, 9), minutes: 60)
        let spaeter = F.event("Seminar", F.at(2026, 12, 7, 15), minutes: 60)
        let naechster = F.event("Sprechstunde", F.at(2026, 12, 7, 13), minutes: 30)
        model.apply(F.snapshot([spaeter, vorbei, naechster]))

        #expect(model.current == nil)
        #expect(model.next?.id == naechster.id)
    }

    @Test("Letzter Eintrag des Tages vorbei: current und next leer, auch wenn morgen etwas ansteht")
    func lastEntryOver() {
        let world = F.world(at: F.at(2026, 12, 7, 18))
        let model = TodayModel(environment: world.environment, navigation: world.makeNavigation())
        let a = F.event("Vorlesung", F.at(2026, 12, 7, 9), minutes: 60)
        let b = F.event("Lerngruppe", F.at(2026, 12, 7, 14), minutes: 120)
        let morgen = F.event("Prüfung", F.at(2026, 12, 8, 8), minutes: 120)
        model.apply(F.snapshot([a, b, morgen]))

        #expect(model.current == nil)
        #expect(model.next == nil)
    }

    @Test("Mehrere laufende Einträge: current ist der früheste; next beginnt erst nach jetzt")
    func severalRunningEarliestWins() {
        let world = F.world(at: F.at(2026, 12, 7, 10, 30))
        let model = TodayModel(environment: world.environment, navigation: world.makeNavigation())
        let lang = F.event("Projektarbeit", F.at(2026, 12, 7, 10), minutes: 120)
        let frueh = F.event("Vorlesung", F.at(2026, 12, 7, 9, 30), minutes: 90)
        let kurz = F.event("Telefon", F.at(2026, 12, 7, 10, 15), minutes: 30)
        let danach = F.event("Mittagessen", F.at(2026, 12, 7, 12, 30), minutes: 45)
        model.apply(F.snapshot([lang, kurz, danach, frueh]))

        #expect(model.current?.id == frueh.id)
        #expect(model.next?.id == danach.id)
    }

    @Test("Ein Eintrag, der genau jetzt beginnt, ist current")
    func entryStartingNowIsCurrent() {
        let world = F.world(at: F.at(2026, 12, 7, 10))
        let model = TodayModel(environment: world.environment, navigation: world.makeNavigation())
        let jetzt = F.event("Arbeitsblock", F.at(2026, 12, 7, 10), minutes: 60, isWorkBlock: true)
        let spaeter = F.event("Seminar", F.at(2026, 12, 7, 14), minutes: 60)
        model.apply(F.snapshot([spaeter, jetzt]))

        #expect(model.current?.id == jetzt.id)
        #expect(model.next?.id == spaeter.id)
    }

    @Test("Ganztägige Einträge und Aufgaben sind weder current noch next")
    func allDayIsNotCurrent() {
        let world = F.world(at: F.at(2026, 12, 7, 10))
        let model = TodayModel(environment: world.environment, navigation: world.makeNavigation())
        let ganztag = F.allDayEvent("Projektwoche", on: F.monday)
        let aufgabe = F.task("Einkaufen", due: F.due(F.monday))
        let termin = F.event("Seminar", F.at(2026, 12, 7, 14), minutes: 60)
        model.apply(F.snapshot([ganztag, aufgabe, termin]))

        #expect(model.current == nil)
        #expect(model.next?.id == termin.id)
    }

    @Test("current und next folgen der Uhr bei jedem apply(_:)")
    func followsTheClock() {
        let world = F.world(at: F.at(2026, 12, 7, 9, 15))
        let model = TodayModel(environment: world.environment, navigation: world.makeNavigation())
        let a = F.event("Vorlesung", F.at(2026, 12, 7, 9), minutes: 60)
        let b = F.event("Übung", F.at(2026, 12, 7, 11), minutes: 60)
        let c = F.event("Labor", F.at(2026, 12, 7, 14), minutes: 60)
        let snapshot = F.snapshot([a, b, c])

        model.apply(snapshot)
        #expect(model.current?.id == a.id)
        #expect(model.next?.id == b.id)

        world.clock.set(F.at(2026, 12, 7, 11, 30))
        model.apply(snapshot)
        #expect(model.current?.id == b.id)
        #expect(model.next?.id == c.id)

        world.clock.set(F.at(2026, 12, 7, 12, 30))
        model.apply(snapshot)
        #expect(model.current == nil)
        #expect(model.next?.id == c.id)
    }

    @Test("Vergangener Tag: weder current noch next")
    func pastDayHasNoCurrentOrNext() {
        let world = F.world(at: F.at(2026, 12, 7, 10))
        let navigation = world.makeNavigation()
        let model = TodayModel(environment: world.environment, navigation: navigation)
        let gestern = F.event("Vorlesung", F.at(2026, 12, 6, 9), minutes: 60)
        let gesternSpaet = F.event("Kino", F.at(2026, 12, 6, 20), minutes: 120)
        navigation.focusDay = F.day(2026, 12, 6)
        model.apply(F.snapshot([gestern, gesternSpaet]))

        #expect(model.plan.timed.count == 2)
        #expect(model.current == nil)
        #expect(model.next == nil)
    }

    @Test("Über Mitternacht: ein Termin über Mitternacht ist vor und nach Mitternacht current")
    func acrossMidnight() {
        let world = F.world(at: F.at(2026, 12, 7, 23, 30))
        let navigation = world.makeNavigation()
        let model = TodayModel(environment: world.environment, navigation: navigation)
        let nacht = F.event(
            "Nachtschicht Labor", from: F.at(2026, 12, 7, 23), to: F.at(2026, 12, 8, 0, 45), isWorkBlock: true
        )
        let morgen = F.event("Vorlesung", F.at(2026, 12, 8, 9), minutes: 90)
        let snapshot = F.snapshot([nacht, morgen])

        model.apply(snapshot)
        #expect(model.day == F.monday)
        #expect(model.current?.id == nacht.id)
        #expect(model.next == nil)
        #expect(model.showsOverdue)

        world.clock.set(F.at(2026, 12, 8, 0, 15))
        navigation.goToToday(world.today)
        model.apply(snapshot)
        #expect(model.day == F.day(2026, 12, 8))
        #expect(model.current?.id == nacht.id)
        #expect(model.next?.id == morgen.id)
        #expect(model.showsOverdue)
    }

    @Test("Zeitumstellung (25-Stunden-Tag, Europe/Zurich): spätabendliche Einträge zählen zum Tag")
    func fallBackDay() {
        // Sonntag, 25. Oktober 2026: Ende der Sommerzeit, der Tag hat 25 Stunden.
        let world = F.world(at: F.at(2026, 10, 25, 23, 10))
        let model = TodayModel(environment: world.environment, navigation: world.makeNavigation())
        let laufend = F.event("Lesen", F.at(2026, 10, 25, 22), minutes: 90)
        let spaet = F.event("Tagesrückblick", F.at(2026, 10, 25, 23, 40), minutes: 15)
        let liegengeblieben = F.task("Rechnung bezahlen", due: F.due(F.day(2026, 10, 23)))
        model.apply(F.snapshot([laufend, spaet, liegengeblieben], around: F.at(2026, 10, 25, 12)))

        #expect(model.day == F.day(2026, 10, 25))
        #expect(model.current?.id == laufend.id)
        #expect(model.next?.id == spaet.id)
        #expect(model.showsOverdue)
        #expect(model.plan.overdue.map(\.id) == [liegengeblieben.id])
    }

    @Test("Zeitumstellung (23-Stunden-Tag, Europe/Zurich): next nach der Umstellung")
    func springForwardDay() {
        // Sonntag, 29. März 2026: Beginn der Sommerzeit, 02:00 wird 03:00.
        let world = F.world(at: F.at(2026, 3, 29, 1, 30))
        let model = TodayModel(environment: world.environment, navigation: world.makeNavigation())
        let frueh = F.event("Frühzug", F.at(2026, 3, 29, 3, 15), minutes: 45)
        let abend = F.event("Abendessen", F.at(2026, 3, 29, 23, 15), minutes: 30)
        model.apply(F.snapshot([abend, frueh], around: F.at(2026, 3, 29, 12)))

        #expect(model.day == F.day(2026, 3, 29))
        #expect(model.current == nil)
        #expect(model.next?.id == frueh.id)

        world.clock.set(F.at(2026, 3, 29, 23, 20))
        model.apply(F.snapshot([abend, frueh], around: F.at(2026, 3, 29, 12)))
        #expect(model.current?.id == abend.id)
        #expect(model.next == nil)
    }

    // MARK: overlapping

    @Test("Überschneidungen: sich schneidende Termine markiert; berührende, ganztägige und andere Tage nicht")
    func overlappingMarksOnlyIntersections() {
        let world = F.world(at: F.at(2026, 12, 7, 8))
        let model = TodayModel(environment: world.environment, navigation: world.makeNavigation())
        let a = F.event("Vorlesung", F.at(2026, 12, 7, 9), minutes: 120)
        let b = F.event("Telefonat", F.at(2026, 12, 7, 10), minutes: 120)
        let c = F.event("Seminar", F.at(2026, 12, 7, 13), minutes: 60)
        let d = F.event("Sprechstunde", F.at(2026, 12, 7, 14), minutes: 60)
        let ganztag = F.allDayEvent("Projekttag", on: F.monday)
        let morgen1 = F.event("Laborpraktikum", F.at(2026, 12, 8, 9), minutes: 120)
        let morgen2 = F.event("Gruppenarbeit", F.at(2026, 12, 8, 10), minutes: 120)
        let aufgabe = F.task("Zusammenfassung", due: DueDate(date: F.at(2026, 12, 7, 10, 30), hasTime: true))
        model.apply(F.snapshot([a, b, c, d, ganztag, morgen1, morgen2, aufgabe]))

        #expect(model.overlapping == [a.id, b.id])
    }

    @Test("Überschneidungen: ein Termin über Mitternacht schneidet einen Termin des Folgetags")
    func overlappingAcrossMidnight() {
        let world = F.world(at: F.at(2026, 12, 7, 8))
        let model = TodayModel(environment: world.environment, navigation: world.makeNavigation())
        let nacht = F.event("Nachtzug", from: F.at(2026, 12, 6, 23), to: F.at(2026, 12, 7, 1))
        let frueh = F.event("Ankunft", from: F.at(2026, 12, 7, 0, 30), to: F.at(2026, 12, 7, 2))
        let spaeter = F.event("Vorlesung", F.at(2026, 12, 7, 10), minutes: 60)
        model.apply(F.snapshot([nacht, frueh, spaeter]))

        #expect(model.overlapping == [nacht.id, frueh.id])
    }

    @Test("Überschneidungen werden bei jedem apply(_:) neu bestimmt")
    func overlappingIsRecomputed() {
        let world = F.world(at: F.at(2026, 12, 7, 8))
        let model = TodayModel(environment: world.environment, navigation: world.makeNavigation())
        let a = F.event("Vorlesung", F.at(2026, 12, 7, 9), minutes: 120)
        let b = F.event("Telefonat", F.at(2026, 12, 7, 10), minutes: 60)
        model.apply(F.snapshot([a, b]))
        #expect(model.overlapping == [a.id, b.id])

        var verschoben = b
        verschoben.event?.start = F.at(2026, 12, 7, 11)
        verschoben.event?.end = F.at(2026, 12, 7, 12)
        model.apply(F.snapshot([a, verschoben]))
        #expect(model.overlapping.isEmpty)
    }

    // MARK: showsOverdue

    @Test("showsOverdue nur für den heutigen Tag")
    func overdueOnlyToday() {
        let world = F.world(at: F.at(2026, 12, 7, 8))
        let navigation = world.makeNavigation()
        let model = TodayModel(environment: world.environment, navigation: navigation)
        let alt = F.task("Steuererklärung", due: F.due(F.day(2026, 12, 2)))
        let snapshot = F.snapshot([alt])

        model.apply(snapshot)
        #expect(model.showsOverdue)
        #expect(model.plan.overdue.map(\.id) == [alt.id])

        navigation.focusDay = F.day(2026, 12, 8)
        model.apply(snapshot)
        #expect(!model.showsOverdue)

        navigation.focusDay = F.day(2026, 12, 6)
        model.apply(snapshot)
        #expect(!model.showsOverdue)

        navigation.focusDay = F.day(2026, 12, 14)
        model.apply(snapshot)
        #expect(!model.showsOverdue)

        navigation.goToToday(world.today)
        model.apply(snapshot)
        #expect(model.showsOverdue)
    }

    @Test("showsOverdue folgt der Uhr: nach Mitternacht ist der bisher gezeigte Tag nicht mehr heute")
    func overdueFollowsClockAcrossMidnight() {
        let world = F.world(at: F.at(2026, 12, 7, 23, 50))
        let navigation = world.makeNavigation()
        let model = TodayModel(environment: world.environment, navigation: navigation)
        let snapshot = F.snapshot([F.task("Altpapier", due: F.due(F.day(2026, 12, 1)))])

        model.apply(snapshot)
        #expect(model.showsOverdue)

        world.clock.set(F.at(2026, 12, 8, 0, 10))
        model.apply(snapshot)
        #expect(model.day == F.monday)
        #expect(!model.showsOverdue)

        navigation.goToToday(world.today)
        model.apply(snapshot)
        #expect(model.day == F.day(2026, 12, 8))
        #expect(model.showsOverdue)
    }
}
