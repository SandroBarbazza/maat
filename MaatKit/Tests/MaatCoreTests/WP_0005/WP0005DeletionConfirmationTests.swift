import Foundation
import Testing
import MaatCore
import MaatFakes

/// Nutzerentscheid E15 (Umfang 2.3, Verhalten 9): «gelöscht» erst, wenn ein späteres Laden derselben Engine
/// frühestens 60 Sekunden nach dem ersten Feststellen das Fehlen erneut belegt. Zeit nur über die Testuhr.
@Suite("WP_0005 Löschung mit Bestätigung (E15)", .timeLimit(.minutes(1)))
struct WP0005DeletionConfirmationTests {

    /// Vorläufig: Zustand `unavailable(since:)` gespeichert, weder in `items` noch in `history`,
    /// kein `.sourceUnavailable` für den erreichbaren Kalender.
    private static func expectProvisional(
        _ world: WP0005World, _ snapshot: PlanningSnapshot, _ id: MaatID, calendarID: String, since: Date,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async throws {
        #expect(snapshot.wp0005Item(.record(id)) == nil, sourceLocation: sourceLocation)
        #expect(snapshot.wp0005History(.record(id)) == nil, sourceLocation: sourceLocation)
        #expect(!snapshot.issues.contains(.sourceUnavailable(calendarID: calendarID)), sourceLocation: sourceLocation)
        let stored = try #require(try await world.stored(id), sourceLocation: sourceLocation)
        #expect(stored.state == .unavailable(since: since), sourceLocation: sourceLocation)
    }

    /// Bestätigt gelöscht: gespeichert `deleted`, in `history` mit demselben Zustand, nicht in `items`.
    private static func expectDeleted(
        _ world: WP0005World, _ snapshot: PlanningSnapshot, _ id: MaatID,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async throws {
        let stored = try #require(try await world.stored(id), sourceLocation: sourceLocation)
        guard case .deleted = stored.state else {
            Issue.record("Erwartet: gelöscht", sourceLocation: sourceLocation)
            return
        }
        #expect(snapshot.wp0005Item(.record(id)) == nil, sourceLocation: sourceLocation)
        #expect(snapshot.wp0005History(.record(id))?.linkState == stored.state, sourceLocation: sourceLocation)
    }

    /// Nicht gelöscht: gespeichert nicht `deleted` und kein Verlaufseintrag.
    private static func expectNotDeleted(
        _ world: WP0005World, _ snapshot: PlanningSnapshot, _ id: MaatID,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async throws {
        let stored = try #require(try await world.stored(id), sourceLocation: sourceLocation)
        if case .deleted = stored.state {
            Issue.record("Darf noch nicht gelöscht sein", sourceLocation: sourceLocation)
        }
        #expect(snapshot.wp0005History(.record(id)) == nil, sourceLocation: sourceLocation)
    }

    @Test("Vor Ablauf von 60 s ändert ein weiteres Laden nichts und schreibt nichts; ab 60 s gelöscht (Termin)")
    func confirmationNeedsSixtySeconds() async throws {
        let world = await WP0005World()
        let event = await world.event("Lernblock", calendar: "kal-a")
        let record = try await world.link(event.key, title: "Lernblock", isWorkBlock: true)
        _ = try await world.engine.refresh()
        let firstFinding = world.clock.now()

        await world.apple.externalDelete(event.key)
        let first = try await world.engine.refresh()
        try await Self.expectProvisional(world, first, record.id, calendarID: "kal-a", since: firstFinding)
        let journal = try await world.journalCount()

        world.clock.advance(59)
        let early = try await world.engine.refresh()
        try await Self.expectProvisional(world, early, record.id, calendarID: "kal-a", since: firstFinding)
        #expect(try await world.journalCount() == journal)

        world.clock.advance(1)
        let confirmed = try await world.engine.refresh()
        try await Self.expectDeleted(world, confirmed, record.id)
    }

    @Test("Kehrt der Eintrag vor der Bestätigung zurück: wieder linked, nichts verloren, Bestätigung vergessen")
    func returnBeforeConfirmationRelinks() async throws {
        let world = await WP0005World()
        let reminder = await world.reminder("Übung 3", list: "liste-a")
        let record = try await world.link(reminder.key, title: "Übung 3")
        let area = try await world.area("Databases")
        try await world.assign(record, to: area)
        try await world.put([Estimate(id: world.ids.next(), itemID: record.id, totalMinutes: 90)])
        _ = try await world.engine.refresh()
        let firstFinding = world.clock.now()

        // In eine andere Quelle verschoben: kein Treffer in derselben Quelle, die Liste bleibt erreichbar.
        await world.move(reminder.key, to: "liste-c")
        let away = try await world.engine.refresh()
        try await Self.expectProvisional(world, away, record.id, calendarID: "liste-a", since: firstFinding)

        world.clock.advance(30)
        let foreignKey = try #require(await world.currentReminderKey(externalID: reminder.key.externalID, list: "liste-c"))
        await world.move(foreignKey, to: "liste-a")
        let back = try await world.engine.refresh()
        let item = try #require(back.wp0005Item(.record(record.id)))
        #expect(item.linkState == .linked)
        #expect(item.areaIDs == [area.id])
        #expect(item.estimateMinutes == 90)
        #expect(back.history.isEmpty)
        #expect(try await world.stored(record.id)?.state == .linked)

        world.clock.advance(90)
        let later = try await world.engine.refresh()
        #expect(later.wp0005Item(.record(record.id))?.linkState == .linked)

        // Ein neues Fehlen beginnt die Bestätigung neu, auch wenn das erste Feststellen lange zurückliegt.
        let secondFinding = world.clock.now()
        let currentKey = try #require(await world.currentReminderKey(externalID: reminder.key.externalID, list: "liste-a"))
        await world.move(currentKey, to: "liste-c")
        let awayAgain = try await world.engine.refresh()
        try await Self.expectProvisional(world, awayAgain, record.id, calendarID: "liste-a", since: secondFinding)
        world.clock.advance(59)
        let stillPending = try await world.engine.refresh()
        try await Self.expectNotDeleted(world, stillPending, record.id)
        world.clock.advance(1)
        let confirmed = try await world.engine.refresh()
        try await Self.expectDeleted(world, confirmed, record.id)
    }

    @Test("Wird der Kalender dazwischen unerreichbar: keine Löschung, die Bestätigung beginnt neu")
    func calendarUnavailableRestartsConfirmation() async throws {
        let world = await WP0005World()
        let reminder = await world.reminder("Übung 3", list: "liste-a")
        let record = try await world.link(reminder.key, title: "Übung 3")
        _ = try await world.engine.refresh()

        await world.apple.externalDelete(reminder.key)
        _ = try await world.engine.refresh()

        world.clock.advance(30)
        await world.apple.setCalendarAvailable("liste-a", false)
        let hidden = try await world.engine.refresh()
        try await Self.expectNotDeleted(world, hidden, record.id)
        #expect(hidden.issues.contains(.sourceUnavailable(calendarID: "liste-a")))

        world.clock.advance(60)
        await world.apple.setCalendarAvailable("liste-a", true)
        let restarted = try await world.engine.refresh()
        try await Self.expectNotDeleted(world, restarted, record.id)
        #expect(restarted.wp0005Item(.record(record.id)) == nil)

        world.clock.advance(59)
        let early = try await world.engine.refresh()
        try await Self.expectNotDeleted(world, early, record.id)

        world.clock.advance(1)
        let confirmed = try await world.engine.refresh()
        try await Self.expectDeleted(world, confirmed, record.id)
    }

    @Test("Fehlt dazwischen der Zugriff: keine Löschung, die Bestätigung beginnt neu")
    func accessLossRestartsConfirmation() async throws {
        let world = await WP0005World()
        let reminder = await world.reminder("Übung 3", list: "liste-a")
        let record = try await world.link(reminder.key, title: "Übung 3")
        _ = try await world.engine.refresh()

        await world.apple.externalDelete(reminder.key)
        _ = try await world.engine.refresh()

        world.clock.advance(30)
        await world.apple.setAccess(.denied, for: .reminder)
        let denied = try await world.engine.refresh()
        try await Self.expectNotDeleted(world, denied, record.id)

        world.clock.advance(60)
        await world.apple.setAccess(.fullAccess, for: .reminder)
        let restarted = try await world.engine.refresh()
        try await Self.expectNotDeleted(world, restarted, record.id)

        world.clock.advance(59)
        let early = try await world.engine.refresh()
        try await Self.expectNotDeleted(world, early, record.id)

        world.clock.advance(1)
        let confirmed = try await world.engine.refresh()
        try await Self.expectDeleted(world, confirmed, record.id)
    }

    @Test("Scheitert dazwischen das Lesen der Art: keine Löschung, die Bestätigung beginnt neu")
    func readFailureRestartsConfirmation() async throws {
        let world = await WP0005World(wrapApple: { WP0005FlakyApple($0) })
        let flaky = try #require(world.port as? WP0005FlakyApple)
        let reminder = await world.reminder("Übung 3", list: "liste-a")
        let record = try await world.link(reminder.key, title: "Übung 3")
        _ = try await world.engine.refresh()

        await world.apple.externalDelete(reminder.key)
        _ = try await world.engine.refresh()

        world.clock.advance(70)
        await flaky.setFailures(events: false, reminders: true)
        let failed = try await world.engine.refresh()
        #expect(failed.wp0005LoadFailed)
        try await Self.expectNotDeleted(world, failed, record.id)

        world.clock.advance(10)
        await flaky.setFailures(events: false, reminders: false)
        let restarted = try await world.engine.refresh()
        try await Self.expectNotDeleted(world, restarted, record.id)

        world.clock.advance(59)
        let early = try await world.engine.refresh()
        try await Self.expectNotDeleted(world, early, record.id)

        world.clock.advance(1)
        let confirmed = try await world.engine.refresh()
        try await Self.expectDeleted(world, confirmed, record.id)
    }

    @Test("Eine neue Engine beginnt die Bestätigung neu, auch wenn der gespeicherte Zustand schon unavailable ist")
    func newEngineRestartsConfirmation() async throws {
        let world = await WP0005World()
        let reminder = await world.reminder("Übung 3", list: "liste-a")
        let record = try await world.link(reminder.key, title: "Übung 3")
        _ = try await world.engine.refresh()
        let firstFinding = world.clock.now()

        await world.apple.externalDelete(reminder.key)
        let first = try await world.engine.refresh()
        try await Self.expectProvisional(world, first, record.id, calendarID: "liste-a", since: firstFinding)

        // Wie nach einem Neustart: Das erste Feststellen lag nur im Arbeitsspeicher der ersten Engine.
        world.clock.advance(120)
        let restartedEngine = world.freshEngine()
        let journal = try await world.journalCount()
        let afterRestart = try await restartedEngine.refresh()
        try await Self.expectProvisional(world, afterRestart, record.id, calendarID: "liste-a", since: firstFinding)
        #expect(try await world.journalCount() == journal)

        world.clock.advance(59)
        let early = try await restartedEngine.refresh()
        try await Self.expectProvisional(world, early, record.id, calendarID: "liste-a", since: firstFinding)

        world.clock.advance(1)
        let confirmed = try await restartedEngine.refresh()
        try await Self.expectDeleted(world, confirmed, record.id)
    }

    @Test("Gelöschtes einzelnes Serienvorkommen: vorläufig, dann gelöscht; nie mit einem anderen Vorkommen verknüpft")
    func deletedSeriesOccurrenceNotRelinked() async throws {
        let world = await WP0005World()
        let start = WP0005Time.date(2026, 12, 7, 10)
        let master = await world.event("Vorlesung", start: start, recurrence: WP0005Fixture.daily(count: 3))
        let window = DateInterval(start: WP0005Time.startOfDay(2026, 12, 7), end: WP0005Time.startOfDay(2026, 12, 10))
        let occurrences = try await world.apple.events(in: window, calendarIDs: nil)
        try #require(occurrences.count == 3)
        let mondayRecord = try await world.link(occurrences[0].key, title: "Vorlesung")
        let tuesdayRecord = try await world.link(occurrences[1].key, title: "Vorlesung")
        _ = try await world.engine.refresh()
        let firstFinding = world.clock.now()

        try await world.apple.deleteEvent(occurrences[1].key, span: .thisOccurrence)
        let first = try await world.engine.refresh()
        try await Self.expectProvisional(world, first, tuesdayRecord.id, calendarID: "kal-a", since: firstFinding)
        #expect(first.wp0005Item(.record(mondayRecord.id))?.event?.start == start)
        #expect(try await world.stored(tuesdayRecord.id)?.ref.occurrenceDate == occurrences[1].key.occurrenceDate)
        #expect(first.wp0005Items(localID: master.key.localID).count == 2)

        world.clock.advance(60)
        let confirmed = try await world.engine.refresh()
        try await Self.expectDeleted(world, confirmed, tuesdayRecord.id)
        #expect(try await world.stored(tuesdayRecord.id)?.ref.occurrenceDate == occurrences[1].key.occurrenceDate)
        #expect(confirmed.wp0005Item(.record(mondayRecord.id))?.linkState == .linked)
        #expect(confirmed.wp0005Item(.record(mondayRecord.id))?.event?.start == start)
        #expect(confirmed.wp0005Item(.apple(occurrences[2].key)) != nil)
        #expect(try await world.stored(mondayRecord.id)?.state == .linked)
    }
}
