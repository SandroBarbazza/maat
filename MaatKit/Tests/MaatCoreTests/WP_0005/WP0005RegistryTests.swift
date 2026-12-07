import Foundation
import Testing
import MaatCore
import MaatFakes

/// Zu testendes Verhalten 22 und 23 sowie Umfang 4: ItemRegistry.
@Suite("WP_0005 ItemRegistry: ensureRecord, key(for:), record(for:)", .timeLimit(.minutes(1)))
struct WP0005RegistryTests {

    // MARK: 22 ensureRecord

    @Test("ensureRecord legt bei .apple(key) genau einen Datensatz an, auch bei zwei gleichzeitigen Aufrufen")
    func ensureRecordConcurrentPair() async throws {
        let world = await WP0005World()
        let reminder = await world.reminder("Übung 3")
        let before = try await world.engine.refresh()
        let id = try #require(before.wp0005Item(.apple(reminder.key))?.id)
        let registry = world.registry

        async let first = registry.ensureRecord(for: id)
        async let second = registry.ensureRecord(for: id)
        let (a, b) = try await (first, second)

        #expect(a.id == b.id)
        let records = try await world.store.all(ItemRecord.self)
        #expect(records.map(\.id) == [a.id])
        let record = try #require(records.first)
        #expect(record.ref == reminder.key)
        #expect(record.state == .linked)
        #expect(record.lastKnown.title == "Übung 3")
        #expect(record.lastKnown.calendarID == "liste-a")
        #expect(!record.isWorkBlock)
        #expect(!record.isDeadline)
        #expect(record.parentID == nil)
        #expect(record.seriesID == nil)
        #expect(record.startedAt == nil)
        #expect(record.createdAt == world.clock.now())

        let after = try await world.engine.refresh()
        let item = try #require(after.wp0005Item(.record(record.id)))
        #expect(item.reminder?.key == reminder.key)
        #expect(after.wp0005Item(.apple(reminder.key)) == nil)
        #expect(await world.apple.writeCount() == 0)
    }

    @Test("ensureRecord: acht gleichzeitige Aufrufe ergeben genau einen Datensatz")
    func ensureRecordConcurrentMany() async throws {
        let world = await WP0005World()
        let event = await world.event("Lernblock")
        let registry = world.registry
        let id = PlanItemID.apple(event.key)

        let results = try await withThrowingTaskGroup(of: MaatID.self) { group in
            for _ in 0..<8 {
                group.addTask { try await registry.ensureRecord(for: id).id }
            }
            var ids: [MaatID] = []
            for try await value in group {
                ids.append(value)
            }
            return ids
        }

        #expect(results.count == 8)
        #expect(Set(results).count == 1)
        #expect(try await world.store.all(ItemRecord.self).count == 1)
    }

    @Test("ensureRecord liefert bei .record den vorhandenen und legt bei bekanntem Apple-Eintrag keinen zweiten an")
    func ensureRecordReturnsExisting() async throws {
        let world = await WP0005World()
        let reminder = await world.reminder("Übung 3")
        let existing = try await world.link(reminder.key, title: "Übung 3")
        let registry = world.registry

        let byRecord = try await registry.ensureRecord(for: .record(existing.id))
        let byKey = try await registry.ensureRecord(for: .apple(reminder.key))
        let again = try await registry.ensureRecord(for: .apple(reminder.key))

        #expect(byRecord.id == existing.id)
        #expect(byRecord.ref == existing.ref)
        #expect(byKey.id == existing.id)
        #expect(again.id == existing.id)
        #expect(try await world.store.all(ItemRecord.self).count == 1)
    }

    @Test("ensureRecord für zwei Instanzen einer Serie: zwei Datensätze mit eigenem occurrenceDate")
    func ensureRecordSeriesInstances() async throws {
        let world = await WP0005World()
        _ = await world.event("Vorlesung", start: WP0005Time.date(2026, 12, 7, 10),
                              recurrence: WP0005Fixture.daily(count: 3))
        let window = DateInterval(start: WP0005Time.startOfDay(2026, 12, 7), end: WP0005Time.startOfDay(2026, 12, 10))
        let occurrences = try await world.apple.events(in: window, calendarIDs: nil)
        try #require(occurrences.count == 3)

        let monday = try await world.registry.ensureRecord(for: .apple(occurrences[0].key))
        let tuesday = try await world.registry.ensureRecord(for: .apple(occurrences[1].key))

        #expect(monday.id != tuesday.id)
        #expect(monday.ref.occurrenceDate == occurrences[0].key.occurrenceDate)
        #expect(tuesday.ref.occurrenceDate == occurrences[1].key.occurrenceDate)
        #expect(try await world.store.all(ItemRecord.self).count == 2)
        let snapshot = try await world.engine.refresh()
        #expect(snapshot.wp0005Item(.record(monday.id))?.event?.start == occurrences[0].start)
        #expect(snapshot.wp0005Item(.record(tuesday.id))?.event?.start == occurrences[1].start)
    }

    // MARK: 23 key(for:)

    @Test("key(for:) liefert nach Listenwechsel den neuen Schlüssel")
    func keyAfterListChange() async throws {
        let world = await WP0005World()
        let reminder = await world.reminder("Übung 3", list: "liste-a")
        let record = try await world.link(reminder.key, title: "Übung 3")
        #expect(try await world.registry.key(for: .record(record.id)) == reminder.key)

        await world.move(reminder.key, to: "liste-b")
        let newKey = try #require(await world.currentReminderKey(externalID: reminder.key.externalID, list: "liste-b"))

        #expect(try await world.registry.key(for: .record(record.id)) == newKey)
        _ = try await world.engine.refresh()
        #expect(try await world.registry.key(for: .record(record.id)) == newKey)
    }

    @Test("key(for:) für einen Apple-Eintrag ohne Datensatz liefert dessen Schlüssel")
    func keyForAppleItem() async throws {
        let world = await WP0005World()
        let event = await world.event("Vorlesung")
        #expect(try await world.registry.key(for: .apple(event.key)) == event.key)
    }

    @Test("key(for:) wirft ambiguous bei Mehrdeutigkeit")
    func keyAmbiguous() async throws {
        let world = await WP0005World()
        let reminder = await world.reminder("Übung 3", list: "liste-a")
        let record = try await world.link(reminder.key, title: "Übung 3")
        await world.apple.duplicate(reminder.key, intoCalendar: "liste-a")
        await world.apple.regenerateLocalIDs(calendarID: "liste-a")

        #expect(await wp0005ErrorCase { try await world.registry.key(for: .record(record.id)) } == "ambiguous")
        _ = try await world.engine.refresh()
        #expect(await wp0005ErrorCase { try await world.registry.key(for: .record(record.id)) } == "ambiguous")
    }

    @Test("key(for:) wirft unavailable bei unzugänglicher Quelle und bei fehlendem Zugriff")
    func keyUnavailable() async throws {
        let world = await WP0005World()
        let reminder = await world.reminder("Übung 3", list: "liste-a")
        let event = await world.event("Lernblock", calendar: "kal-b")
        let reminderRecord = try await world.link(reminder.key, title: "Übung 3")
        let eventRecord = try await world.link(event.key, title: "Lernblock")

        await world.apple.setCalendarAvailable("liste-a", false)
        #expect(await wp0005ErrorCase { try await world.registry.key(for: .record(reminderRecord.id)) } == "unavailable")
        _ = try await world.engine.refresh()
        #expect(await wp0005ErrorCase { try await world.registry.key(for: .record(reminderRecord.id)) } == "unavailable")

        await world.apple.setAccess(.denied, for: .event)
        #expect(await wp0005ErrorCase { try await world.registry.key(for: .record(eventRecord.id)) } == "unavailable")

        await world.apple.setCalendarAvailable("liste-a", true)
        #expect(try await world.registry.key(for: .record(reminderRecord.id)) == reminder.key)
    }

    @Test("key(for:) nach Löschung (E15): unavailable bis zur Bestätigung, danach notFound; unbekannt notFound")
    func keyNotFound() async throws {
        let world = await WP0005World()
        let reminder = await world.reminder("Übung 3", list: "liste-a")
        let record = try await world.link(reminder.key, title: "Übung 3")
        await world.apple.externalDelete(reminder.key)

        // Ohne bestätigendes Laden gilt der Eintrag nicht als gelöscht; key(for:) schreibt nichts.
        #expect(await wp0005ErrorCase { try await world.registry.key(for: .record(record.id)) } == "unavailable")
        let firstFinding = world.clock.now()
        _ = try await world.engine.refresh()
        #expect(await wp0005ErrorCase { try await world.registry.key(for: .record(record.id)) } == "unavailable")
        world.clock.advance(70)
        let journal = try await world.journalCount()
        #expect(await wp0005ErrorCase { try await world.registry.key(for: .record(record.id)) } == "unavailable")
        #expect(try await world.journalCount() == journal)
        #expect(try await world.stored(record.id)?.state == .unavailable(since: firstFinding))

        _ = try await world.engine.refresh()
        #expect(await wp0005ErrorCase { try await world.registry.key(for: .record(record.id)) } == "notFound")
        let unknown = world.ids.next()
        #expect(await wp0005ErrorCase { try await world.registry.key(for: .record(unknown)) } == "notFound")
    }

    // MARK: record(for:)

    @Test("record(for:) sucht nach lokaler, dann externer Kennung in derselben Quelle")
    func recordForKey() async throws {
        let world = await WP0005World()
        let reminder = await world.reminder("Übung 3", list: "liste-a")
        let other = await world.reminder("Einkaufen", list: "liste-a")
        let record = try await world.link(reminder.key, title: "Übung 3")

        #expect(try await world.registry.record(for: reminder.key)?.id == record.id)
        #expect(try await world.registry.record(for: other.key) == nil)

        await world.move(reminder.key, to: "liste-b")
        let newKey = try #require(await world.currentReminderKey(externalID: reminder.key.externalID, list: "liste-b"))
        #expect(try await world.registry.record(for: newKey)?.id == record.id)

        var foreign = newKey
        foreign.localID = "wp0005-fremd"
        foreign.calendarID = "liste-c"
        foreign.sourceID = WP0005Fixture.sourceB
        #expect(try await world.registry.record(for: foreign) == nil)
    }

    @Test("record(for:) unterscheidet Instanzen einer Serie über occurrenceDate")
    func recordForSeriesInstance() async throws {
        let world = await WP0005World()
        _ = await world.event("Vorlesung", start: WP0005Time.date(2026, 12, 7, 10),
                              recurrence: WP0005Fixture.daily(count: 3))
        let window = DateInterval(start: WP0005Time.startOfDay(2026, 12, 7), end: WP0005Time.startOfDay(2026, 12, 10))
        let occurrences = try await world.apple.events(in: window, calendarIDs: nil)
        try #require(occurrences.count == 3)
        let monday = try await world.link(occurrences[0].key, title: "Vorlesung")
        let tuesday = try await world.link(occurrences[1].key, title: "Vorlesung")

        #expect(try await world.registry.record(for: occurrences[0].key)?.id == monday.id)
        #expect(try await world.registry.record(for: occurrences[1].key)?.id == tuesday.id)
        #expect(try await world.registry.record(for: occurrences[2].key) == nil)
    }
}
