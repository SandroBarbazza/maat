import Foundation
import Testing
import MaatCore
import MaatFakes
import MaatUI

private typealias F = WP0010Fixtures

/// Alle Aufrufe von `reading.setWindow` in Reihenfolge.
@MainActor
private func windowRequests(_ world: UITestEnvironment) -> [DateInterval] {
    world.reading.calls.compactMap { call in
        if case .setWindow(let interval) = call { return interval }
        return nil
    }
}

private func covers(_ outer: DateInterval, _ inner: DateInterval) -> Bool {
    outer.start <= inner.start && outer.end >= inner.end
}

@Suite("WP_0010 WeekModel: Woche, Fristen, Überschneidungen und Aktionen", .timeLimit(.minutes(1)))
@MainActor
struct WP0010WeekModelTests {
    // MARK: Woche

    @Test("Sieben Tage ab Montag, auch wenn focusDay ein Sonntag ist")
    func sevenDaysFromMonday() {
        let world = F.world(at: F.at(2026, 12, 7, 8))
        let navigation = world.makeNavigation()
        let model = WeekModel(environment: world.environment, navigation: navigation)
        let expected = (7...13).map { F.day(2026, 12, $0) }

        for focus in [F.day(2026, 12, 13), F.day(2026, 12, 7), F.day(2026, 12, 9)] {
            navigation.focusDay = focus
            model.apply(F.snapshot([]))
            #expect(model.week.days.map(\.day) == expected, "focusDay \(focus.iso)")
        }
    }

    @Test("Woche über einen Monatswechsel und über die Zeitumstellung")
    func weekAcrossMonthAndDSTChange() {
        let world = F.world(at: F.at(2026, 12, 7, 8))
        let navigation = world.makeNavigation()
        let model = WeekModel(environment: world.environment, navigation: navigation)

        navigation.focusDay = F.day(2026, 12, 31)
        model.apply(F.snapshot([]))
        #expect(model.week.days.map(\.day) == [
            F.day(2026, 12, 28), F.day(2026, 12, 29), F.day(2026, 12, 30), F.day(2026, 12, 31),
            F.day(2027, 1, 1), F.day(2027, 1, 2), F.day(2027, 1, 3),
        ])

        let spaet = F.event("Rückblick", F.at(2026, 10, 25, 23, 40), minutes: 15)
        navigation.focusDay = F.day(2026, 10, 25)
        model.apply(F.snapshot([spaet], around: F.at(2026, 10, 25, 12)))
        #expect(model.week.days.map(\.day) == (19...25).map { F.day(2026, 10, $0) })
        #expect(model.week.days.last?.timed.map(\.id) == [spaet.id])
    }

    @Test("P1: Termine und Erinnerungen der Woche stehen am richtigen Tag, ohne Bereichszuordnung")
    func itemsOnTheirDays() throws {
        let world = F.world(at: F.at(2026, 12, 7, 8))
        let model = WeekModel(environment: world.environment, navigation: world.makeNavigation())
        let mittwoch = F.event("Projektabgabe Besprechung", F.at(2026, 12, 9, 10), minutes: 60)
        let freitag = F.allDayEvent("Exkursion", on: F.day(2026, 12, 11))
        let donnerstag = F.task("Bericht lesen", due: F.due(F.day(2026, 12, 10)))
        let naechsteWoche = F.event("Ausblick", F.at(2026, 12, 15, 10), minutes: 60)
        model.apply(F.snapshot([naechsteWoche, donnerstag, freitag, mittwoch]))

        try #require(model.week.days.count == 7)
        #expect(model.week.days[2].timed.map(\.id) == [mittwoch.id])
        #expect(model.week.days[4].allDay.map(\.id) == [freitag.id])
        #expect(model.week.days[3].due.map(\.id) == [donnerstag.id])
        let all = model.week.days.flatMap(F.allIDs)
        #expect(!all.contains(naechsteWoche.id))
    }

    @Test("deadlines: Fristen der gezeigten Woche, nicht die der Folgewoche und keine gewöhnlichen Aufgaben")
    func deadlinesOfTheWeek() {
        let world = F.world(at: F.at(2026, 12, 7, 8))
        let model = WeekModel(environment: world.environment, navigation: world.makeNavigation())
        let abgabe = F.task("Projektabgabe", due: F.due(F.day(2026, 12, 11)), isDeadline: true)
        let spaeter = F.task("Seminararbeit", due: F.due(F.day(2026, 12, 15)), isDeadline: true)
        let gewoehnlich = F.task("Einkaufen", due: F.due(F.day(2026, 12, 10)))
        model.apply(F.snapshot([spaeter, gewoehnlich, abgabe]))

        #expect(model.week.deadlines.map(\.id) == [abgabe.id])
    }

    @Test("Blättern: apply(_:) rechnet die Woche des focusDay zum Zeitpunkt des Aufrufs")
    func pagingByWeek() {
        let world = F.world(at: F.at(2026, 12, 7, 8))
        let navigation = world.makeNavigation()
        let model = WeekModel(environment: world.environment, navigation: navigation)
        let snapshot = F.snapshot([])

        navigation.shiftWeek(by: 1, calendar: world.clock.calendar)
        model.apply(snapshot)
        #expect(model.week.days.first?.day == F.day(2026, 12, 14))
        #expect(model.week.days.last?.day == F.day(2026, 12, 20))

        navigation.shiftWeek(by: -2, calendar: world.clock.calendar)
        model.apply(snapshot)
        #expect(model.week.days.first?.day == F.day(2026, 11, 30))
        #expect(model.week.days.last?.day == F.day(2026, 12, 6))
    }

    @Test("Überschneidungen in der Woche: sich schneidende markiert; berührende und ganztägige nicht")
    func overlappingInWeek() {
        let world = F.world(at: F.at(2026, 12, 7, 8))
        let model = WeekModel(environment: world.environment, navigation: world.makeNavigation())
        let a = F.event("Vorlesung", F.at(2026, 12, 8, 9), minutes: 120)
        let b = F.event("Arzttermin", F.at(2026, 12, 8, 10), minutes: 60)
        let c = F.event("Seminar", F.at(2026, 12, 10, 13), minutes: 60)
        let d = F.event("Sprechstunde", F.at(2026, 12, 10, 14), minutes: 60)
        let ganztag = F.allDayEvent("Exkursion", on: F.day(2026, 12, 11))
        let e = F.event("Bus", F.at(2026, 12, 11, 8), minutes: 30)
        model.apply(F.snapshot([a, b, c, d, ganztag, e]))

        #expect(model.overlapping == [a.id, b.id])
    }

    @Test("showDay setzt focusDay und zeigt «Heute»")
    func showDaySetsFocusAndRoute() async {
        let world = F.world(at: F.at(2026, 12, 7, 8))
        let navigation = world.makeNavigation()
        navigation.route = .week
        let model = WeekModel(environment: world.environment, navigation: navigation)
        model.apply(F.snapshot([]))

        model.showDay(F.day(2026, 12, 10))
        await settle()

        #expect(navigation.focusDay == F.day(2026, 12, 10))
        #expect(navigation.route == .today)
        #expect(navigation.sheet == nil)
        #expect(world.writing.calls.isEmpty)
    }

    // MARK: Aktionen

    @Test("open: Sheet .editor(.edit(id))")
    func openPresentsEditor() async {
        let world = F.world(at: F.at(2026, 12, 7, 8))
        let navigation = world.makeNavigation()
        let model = WeekModel(environment: world.environment, navigation: navigation)
        let termin = F.event("Seminar", F.at(2026, 12, 9, 10), minutes: 60)
        model.apply(F.snapshot([termin]))

        model.open(termin.id)
        await settle()

        #expect(navigation.sheet == .editor(.edit(termin.id)))
        #expect(world.writing.calls.isEmpty)
        #expect(world.rescheduling.calls.isEmpty)
    }

    @Test("requestMove: Sheet .reschedule mit einem BlockMove auf den gewünschten Beginn; nichts sonst")
    func requestMovePresentsRescheduleOnly() async throws {
        let world = F.world(at: F.at(2026, 12, 7, 8))
        let navigation = world.makeNavigation()
        let model = WeekModel(environment: world.environment, navigation: navigation)
        let block = F.event("Arbeitsblock Thesis", F.at(2026, 12, 9, 10), minutes: 120, isWorkBlock: true)
        let snapshot = F.snapshot([block])
        world.reading.snapshotValue = snapshot
        model.apply(snapshot)
        let ziel = F.at(2026, 12, 11, 14)
        await settle()
        let callsBefore = world.totalCallCount

        model.requestMove(block.id, toStart: ziel)
        await settle()

        guard case .reschedule(let request)? = navigation.sheet else {
            Issue.record("Erwartet: Sheet .reschedule")
            return
        }
        #expect(request.moves.count == 1)
        let move = try #require(request.moves.first)
        #expect(move.item == block.id)
        #expect(move.newStart == ziel)
        #expect(move.newEnd == nil || move.newEnd == ziel.addingTimeInterval(120 * 60))
        #expect(world.writing.calls.isEmpty)
        #expect(world.rescheduling.calls.isEmpty)
        #expect(world.totalCallCount == callsBefore)
    }

    @Test("newEvent: mit Werten genau Beginn und Dauer; ohne Werte leer")
    func newEventSeeds() async {
        let world = F.world(at: F.at(2026, 12, 7, 8))
        let navigation = world.makeNavigation()
        let model = WeekModel(environment: world.environment, navigation: navigation)
        model.apply(F.snapshot([]))
        let beginn = F.at(2026, 12, 10, 16)

        model.newEvent(start: beginn, minutes: 45)
        if case .editor(.newEvent(let seed))? = navigation.sheet {
            #expect(seed.start == beginn)
            #expect(seed.end == beginn.addingTimeInterval(45 * 60))
        } else {
            Issue.record("Erwartet: Sheet .editor(.newEvent)")
        }

        navigation.dismissSheet()
        model.newEvent(start: nil, minutes: nil)
        if case .editor(.newEvent(let seed))? = navigation.sheet {
            #expect(seed.start == nil)
            #expect(seed.end == nil)
        } else {
            Issue.record("Erwartet: Sheet .editor(.newEvent)")
        }
        await settle()
        #expect(world.writing.calls.isEmpty)
    }

    // MARK: start

    @Test("start(): ein neuer Stand aktualisiert die Woche; Abbruch beendet die Schleife")
    func startFollowsUpdatesUntilCancelled() async {
        let world = F.world(at: F.at(2026, 12, 7, 8))
        let model = WeekModel(environment: world.environment, navigation: world.makeNavigation())
        let erster = F.snapshot([])
        world.reading.snapshotValue = erster

        let task = Task { await model.start() }
        #expect(await world.reading.snapshots.waitForSubscribers(1))
        world.reading.snapshots.yield(erster)
        #expect(await eventually { model.week.days.count == 7 })

        let termin = F.event("Lerngruppe", F.at(2026, 12, 10, 18), minutes: 90)
        let zweiter = F.snapshot([termin], around: F.at(2026, 12, 7, 8, 1))
        world.reading.snapshotValue = zweiter
        world.reading.snapshots.yield(zweiter)
        #expect(await eventually { model.week.days.count == 7 && model.week.days[3].timed.map(\.id) == [termin.id] })

        task.cancel()
        await task.value
        #expect(await eventually { world.reading.snapshots.activeSubscribers == 0 })
        let subscriptions = world.reading.count(.updates)
        await settle()
        #expect(world.reading.count(.updates) == subscriptions)
        #expect(world.writing.calls.isEmpty)
    }

    // MARK: ensureWindow

    @Test("ensureWindow ausserhalb des geladenen Fensters: setWindow für die gezeigte Woche, Ergebnis wird übernommen")
    func ensureWindowOutsideLoadedWindow() async throws {
        let world = F.world(at: F.at(2026, 12, 7, 8))
        let navigation = world.makeNavigation()
        let model = WeekModel(environment: world.environment, navigation: navigation)
        let geladen = DateInterval(start: F.at(2026, 11, 23), end: F.at(2027, 1, 19))
        let stand = F.snapshot([], window: geladen)
        world.reading.snapshotValue = stand

        navigation.shiftWeek(by: 10, calendar: world.clock.calendar)
        #expect(navigation.focusDay == F.day(2027, 2, 15))
        model.apply(stand)
        let gezeigt = F.weekInterval(startingMonday: F.day(2027, 2, 15))

        let fern = F.event("Semesterstart", F.at(2027, 2, 17, 9), minutes: 60)
        let erweitert = F.snapshot([fern], window: DateInterval(start: geladen.start, end: gezeigt.end))
        world.reading.setWindowValue = erweitert

        await model.ensureWindow()

        let requests = windowRequests(world)
        #expect(requests.count == 1)
        let request = try #require(requests.first)
        #expect(covers(request, gezeigt))
        #expect(await eventually { model.week.days.count == 7 && model.week.days[2].timed.map(\.id) == [fern.id] })
        #expect(model.errorMessage == nil)
        #expect(world.writing.calls.isEmpty)
    }

    @Test("ensureWindow: teilweise geladene Woche wird nachgeladen")
    func ensureWindowPartlyOutside() async throws {
        let world = F.world(at: F.at(2026, 12, 7, 8))
        let navigation = world.makeNavigation()
        let model = WeekModel(environment: world.environment, navigation: navigation)
        // Geladen bis Sonntag, 20. Dezember 00:00: Der Sonntag der Woche ab 14. Dezember fehlt.
        let geladen = DateInterval(start: F.at(2026, 11, 23), end: F.at(2026, 12, 20))
        let stand = F.snapshot([], window: geladen)
        world.reading.snapshotValue = stand

        navigation.shiftWeek(by: 1, calendar: world.clock.calendar)
        model.apply(stand)

        await model.ensureWindow()

        let requests = windowRequests(world)
        #expect(requests.count == 1)
        let request = try #require(requests.first)
        #expect(covers(request, F.weekInterval(startingMonday: F.day(2026, 12, 14))))
    }

    @Test("ensureWindow über die Zeitumstellung: der angefragte Zeitraum umfasst die ganze 169-Stunden-Woche")
    func ensureWindowDSTWeek() async throws {
        let world = F.world(at: F.at(2026, 12, 7, 8))
        let navigation = world.makeNavigation()
        let model = WeekModel(environment: world.environment, navigation: navigation)
        let stand = F.snapshot([], window: DateInterval(start: F.at(2026, 11, 23), end: F.at(2027, 1, 19)))
        world.reading.snapshotValue = stand

        navigation.focusDay = F.day(2026, 10, 25)
        model.apply(stand)

        await model.ensureWindow()

        let gezeigt = F.weekInterval(startingMonday: F.day(2026, 10, 19))
        #expect(gezeigt.duration == 169 * 3_600)
        let requests = windowRequests(world)
        #expect(requests.count == 1)
        let request = try #require(requests.first)
        #expect(covers(request, gezeigt))
    }

    @Test("ensureWindow: ein Fehler von setWindow erscheint als errorMessage, die Woche bleibt")
    func ensureWindowFailure() async {
        let world = F.world(at: F.at(2026, 12, 7, 8))
        let navigation = world.makeNavigation()
        let model = WeekModel(environment: world.environment, navigation: navigation)
        let stand = F.snapshot([], window: DateInterval(start: F.at(2026, 11, 23), end: F.at(2027, 1, 19)))
        world.reading.snapshotValue = stand
        world.reading.fail(.setWindow, with: MaatError.unavailable("Testgrund"))

        navigation.shiftWeek(by: 10, calendar: world.clock.calendar)
        model.apply(stand)
        let vorher = model.week

        await model.ensureWindow()

        #expect(world.reading.count(.setWindow) == 1)
        #expect(model.errorMessage?.isEmpty == false)
        #expect(model.week == vorher)
        #expect(model.week.days.first?.day == F.day(2027, 2, 15))
    }
}
