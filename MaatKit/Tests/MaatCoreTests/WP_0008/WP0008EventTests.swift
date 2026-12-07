import Foundation
import Testing
import MaatCore
import MaatFakes

/// v1/WP_0008 — `createEvent` (Ziel analog L34, Bereich, Arbeitsblock mit Checkliste), `setBlockTask`,
/// `setWorkBlock`.
@Suite("WP_0008 Termine und Arbeitsblöcke")
struct WP0008EventTests {
    private typealias T = WP0008Time
    private typealias C = WP0008Calendars

    // MARK: Ziel

    @Test("Termin ohne Bereich und ohne Kalender: Apple-Standardkalender")
    func eventDefaultCalendar() async throws {
        let world = await WP0008World.make()

        let id = try await world.ops.createEvent(EventPlanDraft(
            title: "WP8 Zahnarzt", start: T.dec(10, 15), end: T.dec(10, 16), isAllDay: false,
            location: "WP8 Praxis", notes: "WP8 Karte mitnehmen", isWorkBlock: false, tasks: []
        ))

        let events = await world.apple.storedEvents()
        #expect(events.count == 1)
        let event = try #require(events.first)
        #expect(event.key.calendarID == C.events.id)
        #expect(event.title == "WP8 Zahnarzt")
        #expect(event.start == T.dec(10, 15))
        #expect(event.end == T.dec(10, 16))
        #expect(event.location == "WP8 Praxis")
        #expect(event.notes == "WP8 Karte mitnehmen")
        let snapshot = try await world.refresh()
        let item = try #require(WP0008World.item(id, in: snapshot))
        #expect(item.entity == .event)
        #expect(item.isWorkBlock == false)
    }

    @Test("Termin im Bereich mit Zielkalender: landet dort und gehört zum Bereich")
    func eventAreaTargetCalendar() async throws {
        let world = await WP0008World.make()
        let area = try await world.seedArea("WP8 Uni", id: WP0008IDs.fixed(40), targetCalendar: C.areaEvents.id)

        let id = try await world.ops.createEvent(EventPlanDraft(
            title: "WP8 Sprechstunde", start: T.dec(10, 9), end: T.dec(10, 10), isAllDay: false,
            areaID: area.id, isWorkBlock: false, tasks: []
        ))

        #expect(await world.apple.storedEvents().first?.key.calendarID == C.areaEvents.id)
        let snapshot = try await world.refresh()
        let item = try #require(WP0008World.item(id, in: snapshot))
        #expect(item.calendarID == C.areaEvents.id)
        #expect(item.areaIDs.contains(area.id))
    }

    @Test("Termin im Bereich ohne Zielkalender: Standardkalender, gehört zum Bereich")
    func eventAreaWithoutTargetCalendar() async throws {
        let world = await WP0008World.make()
        let area = try await world.seedArea("WP8 Uni", id: WP0008IDs.fixed(41))

        let id = try await world.ops.createEvent(EventPlanDraft(
            title: "WP8 Gruppenarbeit", start: T.dec(10, 13), end: T.dec(10, 14), isAllDay: false,
            areaID: area.id, isWorkBlock: false, tasks: []
        ))

        #expect(await world.apple.storedEvents().first?.key.calendarID == C.events.id)
        let snapshot = try await world.refresh()
        let item = try #require(WP0008World.item(id, in: snapshot))
        #expect(item.areaIDs.contains(area.id))
    }

    @Test("Ausdrücklicher Kalender im Entwurf hat Vorrang vor dem Zielkalender des Bereichs")
    func eventExplicitCalendarWins() async throws {
        let world = await WP0008World.make()
        let area = try await world.seedArea("WP8 Uni", id: WP0008IDs.fixed(42), targetCalendar: C.areaEvents.id)

        _ = try await world.ops.createEvent(EventPlanDraft(
            title: "WP8 Exkursion", calendarID: C.otherEvents.id, start: T.dec(11, 8), end: T.dec(11, 17),
            isAllDay: false, areaID: area.id, isWorkBlock: false, tasks: []
        ))

        #expect(await world.apple.storedEvents().first?.key.calendarID == C.otherEvents.id)
    }

    // MARK: Fall 3 — Ende vor Beginn

    @Test("Ende vor Beginn: invalidInput, kein Termin, keine maat-Daten")
    func endBeforeStartIsRejected() async throws {
        let world = await WP0008World.make()
        let task = try await world.record(await world.seedReminder("WP8 Übung").key)
        try await world.refresh()
        let before = try await world.state()

        let error = await wp0008Error {
            _ = try await world.ops.createEvent(EventPlanDraft(
                title: "WP8 Verkehrter Block", start: T.dec(9, 12), end: T.dec(9, 10), isAllDay: false,
                isWorkBlock: true, tasks: [.record(task.id)]
            ))
        }

        #expect(error?.wp0008IsInvalidInput == true, "erhalten: \(String(describing: error))")
        #expect(try await world.state() == before)
        #expect(await world.writes().isEmpty)
    }

    // MARK: Fall 11 — Arbeitsblock mit zwei Aufgaben

    @Test("Arbeitsblock mit zwei Aufgaben: Termin im Kalender, Checkliste in gegebener Reihenfolge; zweiter Block mit derselben Aufgabe")
    func workBlockWithChecklist() async throws {
        let world = await WP0008World.make()
        let first = await world.seedReminder("WP8 SQL-Übung")
        let second = await world.seedReminder("WP8 Bericht")
        try await world.refresh()

        let blockOne = try await world.ops.createEvent(EventPlanDraft(
            title: "WP8 Block Mittwoch", start: T.dec(9, 13), end: T.dec(9, 15), isAllDay: false,
            isWorkBlock: true, tasks: [.apple(second.key), .apple(first.key)]
        ))
        let blockTwo = try await world.ops.createEvent(EventPlanDraft(
            title: "WP8 Block Freitag", start: T.dec(11, 9), end: T.dec(11, 10), isAllDay: false,
            isWorkBlock: true, tasks: [.apple(first.key)]
        ))

        let events = await world.apple.storedEvents()
        #expect(events.count == 2)
        #expect(Set(events.map(\.key.calendarID)) == [C.events.id])
        #expect(await world.apple.storedReminders().count == 2, "keine Erinnerung angelegt")
        #expect(await world.apple.writeCount() == 2)

        let snapshot = try await world.refresh()
        let firstItem = try #require(WP0008World.item(titled: "WP8 SQL-Übung", in: snapshot))
        let secondItem = try #require(WP0008World.item(titled: "WP8 Bericht", in: snapshot))
        let one = try #require(WP0008World.item(blockOne, in: snapshot))
        let two = try #require(WP0008World.item(blockTwo, in: snapshot))
        #expect(one.isWorkBlock)
        #expect(two.isWorkBlock)
        #expect(one.checklist == [secondItem.id, firstItem.id], "gegebene Reihenfolge")
        #expect(two.checklist == [firstItem.id])
        #expect(Set(firstItem.blocks) == [one.id, two.id])
        #expect(secondItem.blocks == [one.id])
        #expect(try await world.store.all(BlockTask.self).count == 3)
    }

    @Test("Arbeitsblock im Bereich mit vorhandenen Datensätzen: alle maat-Daten in einem apply")
    func workBlockSingleApply() async throws {
        let world = await WP0008World.make()
        let area = try await world.seedArea("WP8 Uni", id: WP0008IDs.fixed(43))
        let first = try await world.record(await world.seedReminder("WP8 Kapitel 1").key)
        let second = try await world.record(await world.seedReminder("WP8 Kapitel 2").key)
        try await world.refresh()
        let appliesBefore = await world.applyCount()

        let id = try await world.ops.createEvent(EventPlanDraft(
            title: "WP8 Leseblock", start: T.dec(8, 8), end: T.dec(8, 10), isAllDay: false,
            areaID: area.id, isWorkBlock: true, tasks: [.record(first.id), .record(second.id)]
        ))

        #expect(await world.applyCount() == appliesBefore + 1)
        let snapshot = try await world.refresh()
        let block = try #require(WP0008World.item(id, in: snapshot))
        #expect(block.checklist == [.record(first.id), .record(second.id)])
        #expect(block.areaIDs.contains(area.id))
        #expect(block.isWorkBlock)
    }

    // MARK: setBlockTask, setWorkBlock

    @Test("setBlockTask: erste Verknüpfung macht den Termin zum Arbeitsblock; wiederholt ohne Doppel; lösen")
    func setBlockTaskLinksAndUnlinks() async throws {
        let world = await WP0008World.make()
        let block = await world.seedEvent("WP8 Fokuszeit", T.dec(8, 14), T.dec(8, 16))
        let task = await world.seedReminder("WP8 Folien vorbereiten")
        try await world.refresh()

        try await world.ops.setBlockTask(block: .apple(block.key), task: .apple(task.key), linked: true)
        var snapshot = try await world.refresh()
        var blockItem = try #require(WP0008World.item(titled: "WP8 Fokuszeit", in: snapshot))
        let taskItem = try #require(WP0008World.item(titled: "WP8 Folien vorbereiten", in: snapshot))
        #expect(blockItem.isWorkBlock)
        #expect(blockItem.checklist == [taskItem.id])
        #expect(taskItem.blocks == [blockItem.id])

        try await world.ops.setBlockTask(block: .apple(block.key), task: .apple(task.key), linked: true)
        #expect(try await world.store.all(BlockTask.self).count == 1, "wiederholter Aufruf erzeugt kein Doppel")

        try await world.ops.setBlockTask(block: blockItem.id, task: taskItem.id, linked: false)
        snapshot = try await world.refresh()
        blockItem = try #require(WP0008World.item(blockItem.id, in: snapshot))
        #expect(blockItem.checklist.isEmpty)
        #expect(try await world.store.all(BlockTask.self).isEmpty)
        #expect(await world.apple.writeCount() == 0, "nur maat-Daten")
    }

    @Test("setBlockTask mit Erinnerung als Block oder Termin als Aufgabe: Fehler, nichts geändert")
    func setBlockTaskRejectsWrongEntities() async throws {
        let world = await WP0008World.make()
        let event = await world.seedEvent("WP8 Termin", T.dec(8, 14), T.dec(8, 15))
        let otherEvent = await world.seedEvent("WP8 Anderer Termin", T.dec(8, 16), T.dec(8, 17))
        let reminder = await world.seedReminder("WP8 Erinnerung")
        let otherReminder = await world.seedReminder("WP8 Andere Erinnerung")
        try await world.refresh()
        let before = try await world.state()

        let reminderAsBlock = await wp0008Error {
            try await world.ops.setBlockTask(block: .apple(reminder.key), task: .apple(otherReminder.key), linked: true)
        }
        let eventAsTask = await wp0008Error {
            try await world.ops.setBlockTask(block: .apple(event.key), task: .apple(otherEvent.key), linked: true)
        }

        #expect(reminderAsBlock != nil)
        #expect(reminderAsBlock?.wp0008IsNotImplemented != true)
        #expect(eventAsTask != nil)
        #expect(eventAsTask?.wp0008IsNotImplemented != true)
        #expect(try await world.state() == before)
    }

    @Test("setWorkBlock setzt und entfernt das Kennzeichen ohne Apple-Schreibung")
    func setWorkBlockFlag() async throws {
        let world = await WP0008World.make()
        let event = await world.seedEvent("WP8 Schreibzeit", T.dec(9, 8), T.dec(9, 10))
        try await world.refresh()

        try await world.ops.setWorkBlock(.apple(event.key), true)
        var snapshot = try await world.refresh()
        let item = try #require(WP0008World.item(titled: "WP8 Schreibzeit", in: snapshot))
        #expect(item.isWorkBlock)

        try await world.ops.setWorkBlock(item.id, false)
        snapshot = try await world.refresh()
        #expect(WP0008World.item(item.id, in: snapshot)?.isWorkBlock == false)
        #expect(await world.apple.writeCount() == 0)
    }
}
