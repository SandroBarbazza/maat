import Foundation
import Testing
import MaatCore
import MaatFakes

/// v1/WP_0008 — Bereiche: `saveArea`, `setAssignment`, `setSource`, `removeArea`, dazu `setCalendarFixed` (L20).
/// Wiederholte Aufrufe erzeugen keine Doppel; nur maat-Daten, keine Apple-Schreibung.
@Suite("WP_0008 Bereiche")
struct WP0008AreaTests {
    private typealias T = WP0008Time
    private typealias C = WP0008Calendars

    @Test("saveArea legt an und ändert denselben Bereich ohne Doppel")
    func saveAreaCreatesAndUpdates() async throws {
        let world = await WP0008World.make()
        let area = Area(id: WP0008IDs.fixed(70), name: "WP8 Datenbanken", targetListID: C.areaList.id, sortIndex: 0)

        try await world.ops.saveArea(area)
        var renamed = area
        renamed.name = "WP8 Datenbanksysteme"
        renamed.targetCalendarID = C.areaEvents.id
        try await world.ops.saveArea(renamed)

        let stored = try await world.store.all(Area.self)
        #expect(stored == [renamed])
        let snapshot = try await world.refresh()
        #expect(snapshot.areas.map(\.id) == [area.id])
        #expect(snapshot.areas.first?.name == "WP8 Datenbanksysteme")
        #expect(await world.apple.writeCount() == 0)
    }

    @Test("saveArea mit leerem Namen: invalidInput, nichts gespeichert")
    func saveAreaEmptyName() async throws {
        let world = await WP0008World.make()
        try await world.refresh()
        let before = try await world.state()

        let error = await wp0008Error {
            try await world.ops.saveArea(Area(id: WP0008IDs.fixed(71), name: "", sortIndex: 0))
        }

        #expect(error?.wp0008IsInvalidInput == true, "erhalten: \(String(describing: error))")
        #expect(try await world.state() == before)
    }

    // MARK: Fall 18 — Mehrfachzuordnung

    @Test("setAssignment: zwei Bereiche; wiederholt ohne Doppel; Entfernen wirkt nur auf den genannten Bereich")
    func multipleAssignments() async throws {
        let world = await WP0008World.make()
        let areaOne = try await world.seedArea("WP8 Datenbanken", id: WP0008IDs.fixed(72))
        let areaTwo = try await world.seedArea("WP8 Uni", id: WP0008IDs.fixed(73))
        let seeded = await world.seedReminder("WP8 ER-Diagramm zeichnen")
        try await world.refresh()

        try await world.ops.setAssignment(.apple(seeded.key), areaID: areaOne.id, assigned: true)
        var snapshot = try await world.refresh()
        let id = try #require(WP0008World.item(titled: "WP8 ER-Diagramm zeichnen", in: snapshot)?.id)
        try await world.ops.setAssignment(id, areaID: areaTwo.id, assigned: true)
        try await world.ops.setAssignment(id, areaID: areaOne.id, assigned: true)

        var assignments = try await world.store.all(AreaAssignment.self)
        #expect(assignments.count == 2)
        #expect(Set(assignments.map(\.areaID)) == [areaOne.id, areaTwo.id])
        snapshot = try await world.refresh()
        #expect(WP0008World.item(id, in: snapshot)?.areaIDs == [areaOne.id, areaTwo.id])

        try await world.ops.setAssignment(id, areaID: areaOne.id, assigned: false)
        assignments = try await world.store.all(AreaAssignment.self)
        #expect(assignments.map(\.areaID) == [areaTwo.id])
        snapshot = try await world.refresh()
        #expect(WP0008World.item(id, in: snapshot)?.areaIDs == [areaTwo.id])
        #expect(await world.apple.writeCount() == 0)
    }

    // MARK: Fall 19 — Quelle verknüpfen

    @Test("setSource: Liste verknüpfen (Einträge gehören zum Bereich), wiederholt ohne Doppel, lösen")
    func linkAndUnlinkSource() async throws {
        let world = await WP0008World.make()
        let area = try await world.seedArea("WP8 Haushalt", id: WP0008IDs.fixed(74))
        let inList = await world.seedReminder("WP8 Staubsaugen", list: C.areaList)
        let elsewhere = await world.seedReminder("WP8 Anderes")
        try await world.refresh()

        try await world.ops.setSource(calendarID: C.areaList.id, entity: .reminder, areaID: area.id, linked: true)
        try await world.ops.setSource(calendarID: C.areaList.id, entity: .reminder, areaID: area.id, linked: true)

        let sources = try await world.store.all(AreaSource.self)
        #expect(sources.count == 1)
        #expect(sources.first?.areaID == area.id)
        #expect(sources.first?.calendarID == C.areaList.id)
        #expect(sources.first?.entity == .reminder)
        var snapshot = try await world.refresh()
        #expect(snapshot.areaSources.count == 1)
        #expect(WP0008World.item(.apple(inList.key), in: snapshot)?.areaIDs == [area.id])
        #expect(WP0008World.item(.apple(elsewhere.key), in: snapshot)?.areaIDs.isEmpty == true)
        #expect(try await world.store.all(ItemRecord.self).isEmpty, "Quellenzugehörigkeit braucht keinen Datensatz")

        try await world.ops.setSource(calendarID: C.areaList.id, entity: .reminder, areaID: area.id, linked: false)
        #expect(try await world.store.all(AreaSource.self).isEmpty)
        snapshot = try await world.refresh()
        #expect(WP0008World.item(.apple(inList.key), in: snapshot)?.areaIDs.isEmpty == true)
        #expect(await world.apple.writeCount() == 0)
    }

    // MARK: Fall 20 — Bereich entfernen

    @Test("removeArea: Bereich, Quellen und Zuordnungen weg; Einträge, Datensätze, Sitzungsereignisse und andere Bereiche bleiben; ein apply")
    func removeAreaKeepsItemsAndTime() async throws {
        let world = await WP0008World.make()
        let area = try await world.seedArea("WP8 Alt", id: WP0008IDs.fixed(75))
        let other = try await world.seedArea("WP8 Bleibt", id: WP0008IDs.fixed(76))
        let seeded = await world.seedReminder("WP8 Zugeordnete Aufgabe")
        let inSource = await world.seedReminder("WP8 Aufgabe aus Quelle", list: C.areaList)
        let record = try await world.record(seeded.key)
        let session = WorkSession(id: WP0008IDs.fixed(77), createdAt: T.dec(6, 9))
        let event = SessionEvent(
            id: WP0008IDs.fixed(78), sessionID: session.id, kind: .start, taskItemID: record.id,
            at: T.dec(6, 9), deviceID: "wp8-geraet"
        )
        let keptAssignment = AreaAssignment(id: WP0008IDs.fixed(79), areaID: other.id, itemID: record.id)
        try await world.put([
            AreaSource(id: WP0008IDs.fixed(80), areaID: area.id, calendarID: C.areaList.id, entity: .reminder),
            AreaSource(id: WP0008IDs.fixed(81), areaID: area.id, calendarID: C.areaEvents.id, entity: .event),
            AreaAssignment(id: WP0008IDs.fixed(82), areaID: area.id, itemID: record.id),
            keptAssignment, session, event,
        ])
        try await world.refresh()
        let remindersBefore = await world.apple.storedReminders()
        let recordsBefore = try await world.store.all(ItemRecord.self)
        let appliesBefore = await world.applyCount()

        try await world.ops.removeArea(area.id)

        #expect(await world.applyCount() == appliesBefore + 1, "alle Änderungen in einem apply")
        #expect(try await world.store.all(Area.self) == [other])
        #expect(try await world.store.all(AreaSource.self).isEmpty)
        #expect(try await world.store.all(AreaAssignment.self) == [keptAssignment])
        #expect(try await world.store.all(ItemRecord.self) == recordsBefore)
        #expect(try await world.store.all(WorkSession.self) == [session])
        #expect(try await world.store.all(SessionEvent.self) == [event])
        #expect(await world.apple.storedReminders() == remindersBefore)
        #expect(await world.apple.writeCount() == 0)

        let snapshot = try await world.refresh()
        #expect(snapshot.areas.map(\.id) == [other.id])
        #expect(WP0008World.item(.record(record.id), in: snapshot)?.areaIDs == [other.id])
        #expect(WP0008World.item(.apple(inSource.key), in: snapshot)?.areaIDs.isEmpty == true)
    }

    // MARK: Fall 23 — fixer Kalender

    @Test("setCalendarFixed: Kalender in fixedCalendarIDs, wiederholt ohne Doppel, wieder lösbar")
    func calendarFixed() async throws {
        let world = await WP0008World.make()
        try await world.refresh()

        try await world.ops.setCalendarFixed(calendarID: C.otherEvents.id, true)
        try await world.ops.setCalendarFixed(calendarID: C.otherEvents.id, true)

        var snapshot = try await world.refresh()
        #expect(snapshot.fixedCalendarIDs == [C.otherEvents.id])
        let settings = try await world.store.all(CalendarSetting.self).filter { $0.calendarID == C.otherEvents.id }
        #expect(settings.count == 1)

        try await world.ops.setCalendarFixed(calendarID: C.otherEvents.id, false)
        snapshot = try await world.refresh()
        #expect(snapshot.fixedCalendarIDs.isEmpty)
        #expect(try await world.store.all(CalendarSetting.self).count <= 1)
        #expect(await world.apple.writeCount() == 0)
    }
}
