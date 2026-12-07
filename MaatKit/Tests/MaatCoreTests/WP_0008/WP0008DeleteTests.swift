import Foundation
import Testing
import MaatCore
import MaatFakes

/// v1/WP_0008 — `delete` (L21): löscht in Apple, setzt danach einen vorhandenen Datensatz auf `deleted`;
/// Zeitbuchungen und Bereichszuordnung bleiben für den Verlauf.
@Suite("WP_0008 Löschen")
struct WP0008DeleteTests {
    private typealias T = WP0008Time
    private typealias C = WP0008Calendars

    @Test("Erinnerung mit Datensatz löschen: aus Apple entfernt, Datensatz deleted, im Verlauf mit Bereich, Zeitbuchung bleibt")
    func deleteRecordedReminder() async throws {
        let world = await WP0008World.make()
        let area = try await world.seedArea("WP8 Uni", id: WP0008IDs.fixed(50))
        let seeded = await world.seedReminder("WP8 Zusammenfassung", due: T.dueDay(9))
        let keep = await world.seedReminder("WP8 Andere Aufgabe")
        let record = try await world.record(seeded.key)
        let session = WorkSession(id: WP0008IDs.fixed(51), createdAt: T.dec(6, 14))
        let started = SessionEvent(
            id: WP0008IDs.fixed(52), sessionID: session.id, kind: .start, taskItemID: record.id,
            at: T.dec(6, 14), deviceID: "wp8-geraet"
        )
        let stopped = SessionEvent(
            id: WP0008IDs.fixed(53), sessionID: session.id, kind: .stop, taskItemID: record.id,
            at: T.dec(6, 14, 35), deviceID: "wp8-geraet"
        )
        try await world.put([
            AreaAssignment(id: WP0008IDs.fixed(54), areaID: area.id, itemID: record.id), session, started, stopped,
        ])
        try await world.refresh()
        let writesBefore = await world.apple.writeCount()

        try await world.ops.delete(.record(record.id), span: .thisOccurrence)

        #expect(await world.apple.writeCount() == writesBefore + 1)
        let reminders = await world.apple.storedReminders()
        #expect(reminders.map(\.key.localID) == [keep.key.localID])
        let stored = try #require(try await world.itemRecord(record.id))
        #expect(stored.state.wp0008IsDeleted)
        #expect(try await world.store.all(SessionEvent.self) == [started, stopped])
        #expect(try await world.store.all(WorkSession.self) == [session])
        #expect(try await world.store.all(AreaAssignment.self).count == 1)

        let snapshot = try await world.refresh()
        #expect(WP0008World.item(.record(record.id), in: snapshot) == nil)
        #expect(WP0008World.item(titled: "WP8 Zusammenfassung", in: snapshot) == nil)
        let history = try #require(WP0008World.historyItem(.record(record.id), in: snapshot))
        #expect(history.title == "WP8 Zusammenfassung")
        #expect(history.areaIDs.contains(area.id))
        #expect(WP0008World.item(.apple(keep.key), in: snapshot) != nil)
    }

    @Test("Erinnerung ohne Datensatz löschen: aus Apple entfernt, kein Datensatz angelegt")
    func deletePlainReminder() async throws {
        let world = await WP0008World.make()
        let seeded = await world.seedReminder("WP8 Einmalige Notiz")
        try await world.refresh()
        let storeBefore = try await world.dump()

        try await world.ops.delete(.apple(seeded.key), span: .thisOccurrence)

        #expect(await world.apple.storedReminders().isEmpty)
        #expect(try await world.dump() == storeBefore, "delete setzt nur einen vorhandenen Datensatz")
        let snapshot = try await world.refresh()
        #expect(snapshot.items.isEmpty)
    }

    @Test("Termin mit Datensatz löschen: aus Apple entfernt, Datensatz deleted, im Verlauf")
    func deleteRecordedEvent() async throws {
        let world = await WP0008World.make()
        let seeded = await world.seedEvent("WP8 Arbeitsblock", T.dec(9, 8), T.dec(9, 10))
        var record = try await world.record(seeded.key)
        record.isWorkBlock = true
        try await world.put([record])
        try await world.refresh()

        try await world.ops.delete(.record(record.id), span: .thisOccurrence)

        #expect(await world.apple.storedEvents().isEmpty)
        #expect(try await world.itemRecord(record.id)?.state.wp0008IsDeleted == true)
        let snapshot = try await world.refresh()
        #expect(WP0008World.item(.record(record.id), in: snapshot) == nil)
        #expect(WP0008World.historyItem(.record(record.id), in: snapshot) != nil)
    }

    @Test("Vorkommen eines Serientermins löschen («nur dieser»): andere Vorkommen bleiben")
    func deleteSeriesOccurrence() async throws {
        let world = await WP0008World.make()
        let rule = RecurrenceRule(frequency: .weekly, interval: 1)
        let seeded = await world.seedEvent("WP8 Wochenmeeting", T.dec(8, 9), T.dec(8, 10), recurrence: rule)
        try await world.refresh()

        try await world.ops.delete(.apple(WP0008World.occurrence(seeded.key, at: T.dec(15, 9))), span: .thisOccurrence)

        let starts = try await world.apple.events(in: T.december, calendarIDs: nil).map(\.start)
        #expect(starts.contains(T.dec(8, 9)))
        #expect(!starts.contains(T.dec(15, 9)))
        #expect(starts.contains(T.dec(22, 9)))
        #expect(starts.contains(T.dec(29, 9)))
        let writes = await world.writes()
        #expect(writes.count == 1)
        if case .deleteEvent(_, let span)? = writes.first {
            #expect(span == .thisOccurrence)
        } else {
            Issue.record("Erwartet war genau ein deleteEvent, erhalten: \(writes)")
        }
    }
}
