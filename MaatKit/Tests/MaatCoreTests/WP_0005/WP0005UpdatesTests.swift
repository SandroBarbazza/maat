import Foundation
import Testing
import MaatCore
import MaatFakes

/// Zu testendes Verhalten 20 und 21 sowie Umfang 1 und 2: start(), updates(), keine Endlosschleife,
/// keine Schreibvorgänge ohne Änderung, Serienpflege vor dem Laden.
@Suite("WP_0005 Aktualisierung: start, updates, Schleifenfreiheit, Serienpflege", .timeLimit(.minutes(1)))
struct WP0005UpdatesTests {

    /// Startet die Engine und wartet, bis der erste Ladevorgang den Eintrag `title` zeigt.
    private static func startAndSettle(_ world: WP0005World, showing title: String) async -> Bool {
        await world.engine.start()
        let engine = world.engine
        return await wp0005Eventually {
            await !engine.snapshot().wp0005Items(titled: title).isEmpty
        }
    }

    /// Entfernt ein führendes Element, das dem Stand beim Abonnieren entspricht (ob `updates()` den aktuellen
    /// Stand sofort liefert, lässt der WP offen).
    private static func received(_ probe: WP0005StreamProbe<PlanningSnapshot>, base: PlanningSnapshot) async -> [PlanningSnapshot] {
        var items = await probe.items()
        if let first = items.first, first == base {
            items.removeFirst()
        }
        return items
    }

    private static func hasConsecutiveDuplicates(_ snapshots: [PlanningSnapshot]) -> Bool {
        zip(snapshots, snapshots.dropFirst()).contains { $0 == $1 }
    }

    // MARK: 20 updates()

    @Test("Nach Änderung von aussen und im Store kommt je ein neuer Snapshot an zwei Abonnenten")
    func updatesReachTwoSubscribers() async throws {
        let world = await WP0005World()
        await world.reminder("Lerngruppe vorbereiten")
        #expect(await Self.startAndSettle(world, showing: "Lerngruppe vorbereiten"))
        let base = await world.engine.snapshot()
        let first = WP0005StreamProbe(await world.engine.updates())
        let second = WP0005StreamProbe(await world.engine.updates())

        await world.reminder("Übung 3")
        #expect(await first.waitFor { !$0.wp0005Items(titled: "Übung 3").isEmpty })
        #expect(await second.waitFor { !$0.wp0005Items(titled: "Übung 3").isEmpty })

        let area = Area(id: world.ids.next(), name: "Databases", sortIndex: 0)
        try await world.put([area])
        #expect(await first.waitFor { $0.areas.contains(area) })
        #expect(await second.waitFor { $0.areas.contains(area) })

        for probe in [first, second] {
            let snapshots = await Self.received(probe, base: base)
            #expect(!Self.hasConsecutiveDuplicates(snapshots))
            #expect(!snapshots.contains(base))
        }
        #expect(await world.engine.snapshot().areas.contains(area))
    }

    @Test("Keine Meldung ohne Änderung: Signale ohne Wirkung und refresh ohne Änderung liefern nichts")
    func noUpdateWithoutChange() async throws {
        let world = await WP0005World()
        await world.reminder("Lerngruppe vorbereiten")
        #expect(await Self.startAndSettle(world, showing: "Lerngruppe vorbereiten"))
        let base = await world.engine.snapshot()
        let probe = WP0005StreamProbe(await world.engine.updates())

        // Signale ohne Wirkung auf den Snapshot.
        await world.apple.regenerateLocalIDs(calendarID: "kal-b")
        try await world.put([AppSetting(id: world.ids.next(), key: "wp0005.test", value: "1")])
        _ = try await world.engine.refresh()

        // Zäune: je eine echte Änderung.
        await world.reminder("Zaun 1")
        #expect(await probe.waitFor { !$0.wp0005Items(titled: "Zaun 1").isEmpty })
        await world.reminder("Zaun 2")
        #expect(await probe.waitFor { !$0.wp0005Items(titled: "Zaun 2").isEmpty })

        let snapshots = await Self.received(probe, base: base)
        #expect(snapshots.count == 2)
        #expect(snapshots.first?.wp0005Items(titled: "Zaun 1").count == 1)
        #expect(snapshots.first?.wp0005Items(titled: "Zaun 2").isEmpty == true)
        #expect(snapshots.last?.wp0005Items(titled: "Zaun 2").count == 1)
    }

    @Test("Eigene Schreibvorgänge des Abgleichs lösen keine Endlosschleife aus")
    func reconciliationWritesDoNotLoop() async throws {
        let world = await WP0005World()
        let reminder = await world.reminder("Übung 3", list: "liste-a")
        let record = try await world.link(reminder.key, title: "Übung 3")
        #expect(await Self.startAndSettle(world, showing: "Übung 3"))
        let engine = world.engine
        let probe = WP0005StreamProbe(await engine.updates())

        await world.move(reminder.key, to: "liste-b")
        let moved = await wp0005Eventually {
            await engine.snapshot().wp0005Item(.record(record.id))?.calendarID == "liste-b"
        }
        #expect(moved)
        await world.reminder("Zaun 1")
        #expect(await probe.waitFor { !$0.wp0005Items(titled: "Zaun 1").isEmpty })
        let journalAfterFirstFence = try await world.journalCount()

        await world.reminder("Zaun 2")
        #expect(await probe.waitFor { !$0.wp0005Items(titled: "Zaun 2").isEmpty })
        await world.reminder("Zaun 3")
        #expect(await probe.waitFor { !$0.wp0005Items(titled: "Zaun 3").isEmpty })

        #expect(try await world.journalCount() == journalAfterFirstFence)
        let stored = try #require(try await world.stored(record.id))
        #expect(stored.ref.calendarID == "liste-b")
        #expect(stored.state == .linked)
        let snapshots = await probe.items()
        #expect(!Self.hasConsecutiveDuplicates(snapshots))
        #expect(snapshots.count <= 12)
        #expect(await world.apple.writeCount() == 0)
    }

    @Test("Unzugängliche Liste bei laufender Engine: wiederholtes Feststellen schreibt nicht erneut")
    func unavailableDoesNotLoop() async throws {
        let world = await WP0005World()
        let reminder = await world.reminder("Übung 3", list: "liste-a")
        let record = try await world.link(reminder.key, title: "Übung 3")
        #expect(await Self.startAndSettle(world, showing: "Übung 3"))
        let probe = WP0005StreamProbe(await world.engine.updates())

        await world.apple.setCalendarAvailable("liste-a", false)
        await world.reminder("Zaun 1", list: "liste-b")
        #expect(await probe.waitFor { !$0.wp0005Items(titled: "Zaun 1").isEmpty })
        let journalAfterFirstFence = try await world.journalCount()

        world.clock.advance(600)
        await world.reminder("Zaun 2", list: "liste-b")
        #expect(await probe.waitFor { !$0.wp0005Items(titled: "Zaun 2").isEmpty })
        await world.reminder("Zaun 3", list: "liste-b")
        #expect(await probe.waitFor { !$0.wp0005Items(titled: "Zaun 3").isEmpty })

        #expect(try await world.journalCount() == journalAfterFirstFence)
        let stored = try #require(try await world.stored(record.id))
        if case .deleted = stored.state {
            Issue.record("Unzugängliche Liste darf keinen Datensatz als gelöscht markieren")
        }
    }

    // MARK: Gespeichert nur bei Änderung

    @Test("Stabiler Zustand: erneutes Laden schreibt nichts (verknüpft, mehrdeutig, unzugänglich, gelöscht)")
    func stableStateWritesNothing() async throws {
        let world = await WP0005World()
        let linked = await world.reminder("Übung 3", list: "liste-a")
        let ambiguous = await world.reminder("Skript lesen", list: "liste-a")
        let unavailable = await world.event("Lernblock", calendar: "kal-b")
        let deleted = await world.reminder("Altes Vorhaben", list: "liste-b")
        let linkedRecord = try await world.link(linked.key, title: "Übung 3")
        try await world.link(ambiguous.key, title: "Skript lesen")
        try await world.link(unavailable.key, title: "Lernblock")
        let deletedRecord = try await world.link(deleted.key, title: "Altes Vorhaben")
        _ = try await world.engine.refresh()

        await world.move(linked.key, to: "liste-b")
        await world.apple.duplicate(ambiguous.key, intoCalendar: "liste-a")
        await world.apple.regenerateLocalIDs(calendarID: "liste-a")
        await world.apple.setCalendarAvailable("kal-b", false)
        await world.apple.externalDelete(deleted.key)
        _ = try await world.engine.refresh()
        // Löschung erst nach Bestätigung durch ein späteres Laden (E15).
        world.clock.advance(60)
        _ = try await world.engine.refresh()
        #expect(try await world.stored(linkedRecord.id)?.ref.calendarID == "liste-b")
        if case .deleted = try #require(try await world.stored(deletedRecord.id)).state {
        } else {
            Issue.record("Nach Bestätigung muss der Datensatz gelöscht sein")
        }
        let journal = try await world.journalCount()

        _ = try await world.engine.refresh()
        #expect(try await world.journalCount() == journal)
        world.clock.advance(3_600)
        _ = try await world.engine.refresh()
        #expect(try await world.journalCount() == journal)
        #expect(await world.apple.writeCount() == 0)
    }

    // MARK: 21 Serienpflege

    @Test("maintain() läuft vor dem Laden: eine dabei angelegte Erinnerung steht schon im ersten Snapshot")
    func maintainRunsBeforeLoading() async throws {
        let holder = WP0005AppleHolder()
        let double = WP0005SeriesDouble(firstResult: false) {
            await holder.createFollowUp("Wäsche machen (Folge)")
        }
        let world = await WP0005World(series: double)
        await holder.set(world.apple)

        let snapshot = try await world.engine.refresh()

        #expect(await double.calls >= 1)
        #expect(snapshot.wp0005Items(titled: "Wäsche machen (Folge)").count == 1)
    }

    @Test("maintain() liefert true: der Apple-Bestand wird erneut gelesen und zeigt die Änderung")
    func maintainTrueRereads() async throws {
        let holder = WP0005AppleHolder()
        let double = WP0005SeriesDouble(firstResult: true) {
            await holder.createFollowUp("Abfall rausstellen (Folge)")
        }
        let world = await WP0005World(series: double)
        await holder.set(world.apple)
        await world.reminder("Übung 3")

        let snapshot = try await world.engine.refresh()

        #expect(await double.calls >= 1)
        #expect(snapshot.wp0005Items(titled: "Abfall rausstellen (Folge)").count == 1)
        #expect(snapshot.wp0005Items(titled: "Übung 3").count == 1)

        let callsBefore = await double.calls
        _ = try await world.engine.refresh()
        #expect(await double.calls > callsBefore)
    }
}

/// Reicht der Serien-Attrappe die In-Memory-Welt nach, die erst nach der Engine entsteht.
actor WP0005AppleHolder {
    private var apple: InMemoryAppleData?

    func set(_ apple: InMemoryAppleData) {
        self.apple = apple
    }

    func createFollowUp(_ title: String) async {
        guard let apple else { return }
        await apple.externalCreateReminder(ReminderDraft(calendarID: "liste-a", title: title, due: nil, priority: 0,
                                                         notes: nil, recurrence: nil))
    }
}
