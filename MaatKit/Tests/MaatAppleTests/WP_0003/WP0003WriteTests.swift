import Foundation
import Testing
import MaatCore
import MaatApple

/// v1/WP_0003, Verhalten 9–14, 17, 19: feldweises Schreiben, Reichweite, Anlegen,
/// Schreibschutz, Fehlerabbildung, Erledigen, Löschen.
@Suite("WP_0003 Schreiben")
struct WP0003WriteTests {
    private static let daily = RecurrenceRule(frequency: .daily, interval: 2, weekdays: nil, endDate: nil, occurrenceCount: 10)
    private static let newStart = wp0003Date("2026-05-04T10:00:00Z")
    private static let newEnd = wp0003Date("2026-05-04T11:15:00Z")

    struct EventPatchCase: Sendable, CustomTestStringConvertible {
        var label: String
        var patch: EventPatch
        var expected: WP0003EventChangesView
        var testDescription: String { label }
    }

    struct ReminderPatchCase: Sendable, CustomTestStringConvertible {
        var label: String
        var patch: ReminderPatch
        var expected: WP0003ReminderChangesView
        var testDescription: String { label }
    }

    static let eventPatchCases: [EventPatchCase] = {
        func make(_ label: String, _ expected: WP0003EventChangesView, _ edit: (inout EventPatch) -> Void) -> EventPatchCase {
            var patch = EventPatch()
            edit(&patch)
            return EventPatchCase(label: label, patch: patch, expected: expected)
        }
        let cleared: String?? = .some(nil)
        let noRule: RecurrenceRule?? = .some(nil)
        return [
            make("nur Titel", WP0003EventChangesView(title: "Neuer Titel")) { $0.title = .set("Neuer Titel") },
            make("nur Beginn", WP0003EventChangesView(start: newStart)) { $0.start = .set(newStart) },
            make("nur Ende", WP0003EventChangesView(end: newEnd)) { $0.end = .set(newEnd) },
            make("nur ganztägig", WP0003EventChangesView(isAllDay: true)) { $0.isAllDay = .set(true) },
            make("Ort setzen", WP0003EventChangesView(location: .some("Raum 2"))) { $0.location = .set("Raum 2") },
            make("Ort leeren", WP0003EventChangesView(location: cleared)) { $0.location = .set(nil) },
            make("Notiz setzen", WP0003EventChangesView(notes: .some("Neue Notiz"))) { $0.notes = .set("Neue Notiz") },
            make("Notiz leeren", WP0003EventChangesView(notes: cleared)) { $0.notes = .set(nil) },
            make("Kalender wechseln", WP0003EventChangesView(calendarID: "cal-w2")) { $0.calendarID = .set("cal-w2") },
            make("Wiederholung setzen", WP0003EventChangesView(recurrence: .some(daily))) { $0.recurrence = .set(daily) },
            make("Wiederholung entfernen", WP0003EventChangesView(recurrence: noRule)) { $0.recurrence = .set(nil) },
        ]
    }()

    static let reminderPatchCases: [ReminderPatchCase] = {
        func make(_ label: String, _ expected: WP0003ReminderChangesView, _ edit: (inout ReminderPatch) -> Void) -> ReminderPatchCase {
            var patch = ReminderPatch()
            edit(&patch)
            return ReminderPatchCase(label: label, patch: patch, expected: expected)
        }
        let cleared: String?? = .some(nil)
        let noRule: RecurrenceRule?? = .some(nil)
        let noDate: Date?? = .some(nil)
        let doneAt = wp0003Date("2026-11-20T16:45:00Z")
        let due = DueDate(date: wp0003Date("2026-11-19T23:00:00Z"), hasTime: false)
        return [
            make("nur Titel", WP0003ReminderChangesView(title: "Neue Aufgabe")) { $0.title = .set("Neue Aufgabe") },
            make("Fälligkeit setzen", WP0003ReminderChangesView(due: .set)) { $0.due = .set(due) },
            make("Fälligkeit leeren", WP0003ReminderChangesView(due: .cleared)) { $0.due = .set(nil) },
            make("nur Priorität", WP0003ReminderChangesView(priority: 5)) { $0.priority = .set(5) },
            make("Notiz setzen", WP0003ReminderChangesView(notes: .some("Notiz"))) { $0.notes = .set("Notiz") },
            make("Notiz leeren", WP0003ReminderChangesView(notes: cleared)) { $0.notes = .set(nil) },
            make("Liste wechseln", WP0003ReminderChangesView(calendarID: "list-w2")) { $0.calendarID = .set("list-w2") },
            make("Wiederholung setzen", WP0003ReminderChangesView(recurrence: .some(daily))) { $0.recurrence = .set(daily) },
            make("Wiederholung entfernen", WP0003ReminderChangesView(recurrence: noRule)) { $0.recurrence = .set(nil) },
            make("nur erledigt", WP0003ReminderChangesView(isCompleted: true)) { $0.isCompleted = .set(true) },
            make("wieder offen", WP0003ReminderChangesView(isCompleted: false)) { $0.isCompleted = .set(false) },
            make("Erledigungsdatum setzen", WP0003ReminderChangesView(completionDate: .some(doneAt))) { $0.completionDate = .set(doneAt) },
            make("Erledigungsdatum leeren", WP0003ReminderChangesView(completionDate: noDate)) { $0.completionDate = .set(nil) },
        ]
    }()

    private static func eventWorld() -> (WP0003Bridge, EventKitAppleData) {
        let bridge = WP0003World.bridge()
        bridge.addEvents([
            WP0003World.rawEvent(
                "evt-1", externalID: "ext-1", calendarID: "cal-w", sourceID: "src-1", title: "Termin",
                location: "Raum 1", notes: "Notiz", hasAlarms: true
            ),
        ])
        return (bridge, WP0003World.adapter(bridge))
    }

    private static func reminderWorld() -> (WP0003Bridge, EventKitAppleData) {
        let bridge = WP0003World.bridge()
        bridge.addReminders([
            WP0003World.rawReminder(
                "rem-1", externalID: "ext-r1", calendarID: "list-w", sourceID: "src-1", title: "Aufgabe",
                priority: 1, notes: "Notiz", hasAlarms: true
            ),
        ])
        return (bridge, WP0003World.adapter(bridge))
    }

    // MARK: 9, 10 und feldweise Patches

    @Test("updateEvent mit nur geändertem Beginn: die Brücke erhält ausschliesslich start")
    func updateEventStartOnly() async throws {
        let (bridge, adapter) = Self.eventWorld()
        var patch = EventPatch()
        patch.start = .set(Self.newStart)

        let updated = try await adapter.updateEvent(WP0003World.eventKey("evt-1", externalID: "ext-1"), patch: patch, span: .thisOccurrence)

        #expect(bridge.writeCalls.count == 1)
        let saved = try #require(bridge.savedEvents.first)
        #expect(saved.itemID == "evt-1")
        #expect(WP0003EventChangesView(saved.changes) == WP0003EventChangesView(start: Self.newStart))
        #expect(updated.start == Self.newStart)
        #expect(updated.key.localID == "evt-1")
        #expect(updated.title == "Termin")
        #expect(updated.location == "Raum 1")
    }

    @Test("updateEvent: jedes gesetzte Feld kommt allein an, .set(nil) als ausdrückliches Leeren", arguments: eventPatchCases)
    func updateEventSingleField(_ testCase: EventPatchCase) async throws {
        let (bridge, adapter) = Self.eventWorld()

        _ = try await adapter.updateEvent(WP0003World.eventKey("evt-1", externalID: "ext-1"), patch: testCase.patch, span: .thisOccurrence)

        #expect(bridge.writeCalls.count == 1)
        let saved = try #require(bridge.savedEvents.first)
        #expect(saved.itemID == "evt-1")
        #expect(WP0003EventChangesView(saved.changes) == testCase.expected)
    }

    @Test("updateReminder mit notes .set(nil) leert ausdrücklich, mit .keep bleibt nil")
    func updateReminderNotesClearVersusKeep() async throws {
        let (bridge, adapter) = Self.reminderWorld()
        let key = WP0003World.reminderKey("rem-1", externalID: "ext-r1")
        var clear = ReminderPatch()
        clear.notes = .set(nil)
        var keep = ReminderPatch()
        keep.title = .set("Umbenannt")

        let cleared = try await adapter.updateReminder(key, patch: clear)
        _ = try await adapter.updateReminder(key, patch: keep)

        let saved = bridge.savedReminders
        try #require(saved.count == 2)
        let clearedNotes: String?? = .some(nil)
        #expect(WP0003ReminderChangesView(saved[0].changes) == WP0003ReminderChangesView(notes: clearedNotes))
        #expect(wp0003Touch(saved[0].changes.notes) == .cleared)
        #expect(saved[1].changes.notes == nil)
        #expect(wp0003Touch(saved[1].changes.notes) == .untouched)
        #expect(WP0003ReminderChangesView(saved[1].changes) == WP0003ReminderChangesView(title: "Umbenannt"))
        #expect(cleared.notes == nil)
    }

    @Test("updateReminder: jedes gesetzte Feld kommt allein an, .set(nil) als ausdrückliches Leeren", arguments: reminderPatchCases)
    func updateReminderSingleField(_ testCase: ReminderPatchCase) async throws {
        let (bridge, adapter) = Self.reminderWorld()

        _ = try await adapter.updateReminder(WP0003World.reminderKey("rem-1", externalID: "ext-r1"), patch: testCase.patch)

        #expect(bridge.writeCalls.count == 1)
        let saved = try #require(bridge.savedReminders.first)
        #expect(saved.itemID == "rem-1")
        #expect(WP0003ReminderChangesView(saved.changes) == testCase.expected)
    }

    // MARK: 17

    @Test("Erledigen: isCompleted und ausdrücklich gesetztes completionDate kommen an")
    func completeReminder() async throws {
        let (bridge, adapter) = Self.reminderWorld()
        let doneAt = wp0003Date("2026-11-20T16:45:00Z")
        var patch = ReminderPatch()
        patch.isCompleted = .set(true)
        patch.completionDate = .set(doneAt)

        let updated = try await adapter.updateReminder(WP0003World.reminderKey("rem-1", externalID: "ext-r1"), patch: patch)

        let saved = try #require(bridge.savedReminders.first)
        #expect(bridge.writeCalls.count == 1)
        #expect(WP0003ReminderChangesView(saved.changes) == WP0003ReminderChangesView(isCompleted: true, completionDate: .some(doneAt)))
        #expect(updated.isCompleted == true)
        #expect(updated.completionDate == doneAt)
    }

    // MARK: 11

    @Test("Reichweite: thisOccurrence und thisAndFuture kommen als futureEvents an, occurrenceDate aus dem Schlüssel",
          arguments: [(SeriesSpan.thisOccurrence, false), (.thisAndFuture, true)])
    func updateEventSpan(_ span: SeriesSpan, _ future: Bool) async throws {
        let bridge = WP0003World.bridge()
        let occurrence = wp0003Date("2026-05-13T12:00:00Z")
        bridge.addEvents([
            WP0003World.rawEvent(
                "evt-series", externalID: "ext-series", calendarID: "cal-w", sourceID: "src-1", title: "Serie",
                start: occurrence, end: occurrence.addingTimeInterval(3_600), recurrence: Self.daily, occurrenceDate: occurrence
            ),
        ])
        let adapter = WP0003World.adapter(bridge)
        let key = WP0003World.eventKey("evt-series", externalID: "ext-series", occurrenceDate: occurrence)
        var patch = EventPatch()
        patch.title = .set("Serie neu")

        _ = try await adapter.updateEvent(key, patch: patch, span: span)

        let saved = try #require(bridge.savedEvents.first)
        #expect(bridge.writeCalls.count == 1)
        #expect(saved.itemID == "evt-series")
        #expect(saved.occurrenceDate == occurrence)
        #expect(saved.futureEvents == future)
        #expect(WP0003EventChangesView(saved.changes) == WP0003EventChangesView(title: "Serie neu"))
    }

    // MARK: 19

    @Test("Löschen eines Termins mit Reichweite wird durchgereicht", arguments: [(SeriesSpan.thisOccurrence, false), (.thisAndFuture, true)])
    func deleteEventPassesSpan(_ span: SeriesSpan, _ future: Bool) async throws {
        let bridge = WP0003World.bridge()
        let occurrence = wp0003Date("2026-05-13T12:00:00Z")
        bridge.addEvents([
            WP0003World.rawEvent(
                "evt-series", externalID: "ext-series", start: occurrence, end: occurrence.addingTimeInterval(3_600),
                recurrence: Self.daily, occurrenceDate: occurrence
            ),
        ])
        let adapter = WP0003World.adapter(bridge)

        try await adapter.deleteEvent(WP0003World.eventKey("evt-series", externalID: "ext-series", occurrenceDate: occurrence), span: span)

        #expect(bridge.removedEvents == [WP0003RemovedEvent(itemID: "evt-series", occurrenceDate: occurrence, futureEvents: future)])
        #expect(bridge.writeCalls.count == 1)
    }

    @Test("Löschen eines Einzeltermins übergibt kein occurrenceDate")
    func deleteSingleEvent() async throws {
        let (bridge, adapter) = Self.eventWorld()

        try await adapter.deleteEvent(WP0003World.eventKey("evt-1", externalID: "ext-1"), span: .thisOccurrence)

        #expect(bridge.removedEvents == [WP0003RemovedEvent(itemID: "evt-1", occurrenceDate: nil, futureEvents: false)])
    }

    @Test("Löschen einer Erinnerung wird durchgereicht")
    func deleteReminderPassesThrough() async throws {
        let (bridge, adapter) = Self.reminderWorld()

        try await adapter.deleteReminder(WP0003World.reminderKey("rem-1", externalID: "ext-r1"))

        #expect(bridge.removedReminderIDs == ["rem-1"])
        #expect(bridge.writeCalls.count == 1)
    }

    // MARK: 12

    @Test("Anlegen eines Termins ohne Kalender nutzt den Standard")
    func createEventUsesDefaultCalendar() async throws {
        let bridge = WP0003World.bridge()
        bridge.setDefaultCalendarID("cal-w2", for: .event)
        let adapter = WP0003World.adapter(bridge)
        let draft = EventDraft(
            calendarID: nil, title: "Neuer Termin", start: Self.newStart, end: Self.newEnd, isAllDay: false,
            location: "Ort", notes: nil, recurrence: Self.daily
        )

        let created = try await adapter.createEvent(draft)

        #expect(bridge.writeCalls.count == 1)
        let saved = try #require(bridge.savedEvents.first)
        #expect(saved.itemID == nil)
        #expect(saved.occurrenceDate == nil)
        #expect(saved.changes.calendarID == "cal-w2")
        #expect(saved.changes.title == "Neuer Termin")
        #expect(saved.changes.start == Self.newStart)
        #expect(saved.changes.end == Self.newEnd)
        #expect(saved.changes.isAllDay == false)
        #expect(wp0003Touch(saved.changes.location) == .set)
        #expect((saved.changes.location ?? nil) == "Ort")
        #expect(wp0003Touch(saved.changes.notes) != .set)
        #expect(wp0003Touch(saved.changes.recurrence) == .set)
        #expect((saved.changes.recurrence ?? nil) == Self.daily)
        #expect(created.key.entity == .event)
        #expect(created.key.calendarID == "cal-w2")
        #expect(created.key.sourceID == "src-2")
        #expect(created.title == "Neuer Termin")
        #expect(created.start == Self.newStart)
        #expect(created.end == Self.newEnd)
    }

    @Test("Anlegen eines Termins mit Kalender nutzt diesen")
    func createEventUsesGivenCalendar() async throws {
        let bridge = WP0003World.bridge()
        let adapter = WP0003World.adapter(bridge)
        let draft = EventDraft(calendarID: "cal-w2", title: "Neu", start: Self.newStart, end: Self.newEnd, isAllDay: true)

        _ = try await adapter.createEvent(draft)

        let saved = try #require(bridge.savedEvents.first)
        #expect(saved.itemID == nil)
        #expect(saved.changes.calendarID == "cal-w2")
        #expect(saved.changes.isAllDay == true)
    }

    @Test("Anlegen einer Erinnerung ohne Liste nutzt den Standard")
    func createReminderUsesDefaultList() async throws {
        let bridge = WP0003World.bridge()
        bridge.setDefaultCalendarID("list-w2", for: .reminder)
        let adapter = WP0003World.adapter(bridge)
        let draft = ReminderDraft(calendarID: nil, title: "Neue Aufgabe", due: nil, priority: 3, notes: "Notiz", recurrence: nil)

        let created = try await adapter.createReminder(draft)

        #expect(bridge.writeCalls.count == 1)
        let saved = try #require(bridge.savedReminders.first)
        #expect(saved.itemID == nil)
        #expect(saved.changes.calendarID == "list-w2")
        #expect(saved.changes.title == "Neue Aufgabe")
        #expect(saved.changes.priority == 3)
        #expect((saved.changes.notes ?? nil) == "Notiz")
        #expect(wp0003Touch(saved.changes.dueComponents) != .set)
        #expect(wp0003Touch(saved.changes.recurrence) != .set)
        #expect(created.key.entity == .reminder)
        #expect(created.key.calendarID == "list-w2")
        #expect(created.title == "Neue Aufgabe")
        #expect(created.priority == 3)
    }

    @Test("Anlegen ohne Kalender und ohne Standard ergibt invalidInput, kein Speichern")
    func createWithoutDefaultIsInvalidInput() async {
        let bridge = WP0003World.bridge()
        bridge.setDefaultCalendarID(nil, for: .event)
        bridge.setDefaultCalendarID(nil, for: .reminder)
        let adapter = WP0003World.adapter(bridge)

        let eventError = await #expect(throws: MaatError.self) {
            _ = try await adapter.createEvent(EventDraft(calendarID: nil, title: "Neu", start: Self.newStart, end: Self.newEnd, isAllDay: false))
        }
        let reminderError = await #expect(throws: MaatError.self) {
            _ = try await adapter.createReminder(ReminderDraft(calendarID: nil, title: "Neu", priority: 0))
        }

        #expect(wp0003Kind(eventError) == "invalidInput")
        #expect(wp0003Kind(reminderError) == "invalidInput")
        #expect(bridge.writeCalls.isEmpty)
    }

    // MARK: 13

    @Test("Schreibgeschützter Zielkalender: readOnly, kein Aufruf zum Speichern oder Löschen")
    func readOnlyTargetBlocksWrites() async {
        let bridge = WP0003World.bridge()
        bridge.addEvents([
            WP0003World.rawEvent("evt-ro", externalID: "ext-ro", calendarID: "cal-ro", sourceID: "src-2"),
            WP0003World.rawEvent("evt-w", externalID: "ext-w", calendarID: "cal-w", sourceID: "src-1"),
        ])
        bridge.addReminders([
            WP0003World.rawReminder("rem-ro", externalID: "ext-rro", calendarID: "list-ro", sourceID: "src-2"),
            WP0003World.rawReminder("rem-w", externalID: "ext-rw", calendarID: "list-w", sourceID: "src-1"),
        ])
        let adapter = WP0003World.adapter(bridge)
        let eventInReadOnly = WP0003World.eventKey("evt-ro", externalID: "ext-ro", calendarID: "cal-ro", sourceID: "src-2")
        let eventInWritable = WP0003World.eventKey("evt-w", externalID: "ext-w")
        let reminderInReadOnly = WP0003World.reminderKey("rem-ro", externalID: "ext-rro", calendarID: "list-ro", sourceID: "src-2")
        let reminderInWritable = WP0003World.reminderKey("rem-w", externalID: "ext-rw")
        var retitle = EventPatch()
        retitle.title = .set("Neu")
        var moveEvent = EventPatch()
        moveEvent.calendarID = .set("cal-ro")
        var complete = ReminderPatch()
        complete.isCompleted = .set(true)
        var moveReminder = ReminderPatch()
        moveReminder.calendarID = .set("list-ro")
        let eventDenied = MaatError.readOnly(calendarID: "cal-ro")
        let reminderDenied = MaatError.readOnly(calendarID: "list-ro")

        await #expect(throws: eventDenied) {
            _ = try await adapter.createEvent(EventDraft(calendarID: "cal-ro", title: "Neu", start: Self.newStart, end: Self.newEnd, isAllDay: false))
        }
        await #expect(throws: eventDenied) { _ = try await adapter.updateEvent(eventInReadOnly, patch: retitle, span: .thisOccurrence) }
        await #expect(throws: eventDenied) { _ = try await adapter.updateEvent(eventInWritable, patch: moveEvent, span: .thisOccurrence) }
        await #expect(throws: eventDenied) { try await adapter.deleteEvent(eventInReadOnly, span: .thisOccurrence) }
        await #expect(throws: reminderDenied) {
            _ = try await adapter.createReminder(ReminderDraft(calendarID: "list-ro", title: "Neu", priority: 0))
        }
        await #expect(throws: reminderDenied) { _ = try await adapter.updateReminder(reminderInReadOnly, patch: complete) }
        await #expect(throws: reminderDenied) { _ = try await adapter.updateReminder(reminderInWritable, patch: moveReminder) }
        await #expect(throws: reminderDenied) { try await adapter.deleteReminder(reminderInReadOnly) }

        #expect(bridge.writeCalls.isEmpty, "Schreibaufrufe trotz Schreibschutz: \(bridge.writeCalls.map(\.name))")
    }

    @Test("Schreibgeschützter Standardkalender beim Anlegen ohne Kalender: readOnly, kein Speichern")
    func readOnlyDefaultBlocksCreate() async {
        let bridge = WP0003World.bridge()
        bridge.setDefaultCalendarID("cal-ro", for: .event)
        bridge.setDefaultCalendarID("list-ro", for: .reminder)
        let adapter = WP0003World.adapter(bridge)

        await #expect(throws: MaatError.readOnly(calendarID: "cal-ro")) {
            _ = try await adapter.createEvent(EventDraft(calendarID: nil, title: "Neu", start: Self.newStart, end: Self.newEnd, isAllDay: false))
        }
        await #expect(throws: MaatError.readOnly(calendarID: "list-ro")) {
            _ = try await adapter.createReminder(ReminderDraft(calendarID: nil, title: "Neu", priority: 0))
        }

        #expect(bridge.writeCalls.isEmpty)
    }

    // MARK: 14

    @Test("Fehlerabbildung: notFound, readOnly, failed beim Schreiben und Löschen",
          arguments: [BridgeError.notFound, .readOnly, .failed("Speichern abgelehnt")])
    func bridgeErrorsAreMapped(_ failure: BridgeError) async {
        let bridge = WP0003World.bridge()
        bridge.addEvents([WP0003World.rawEvent("evt-1", externalID: "ext-1")])
        bridge.addReminders([WP0003World.rawReminder("rem-1", externalID: "ext-r1")])
        bridge.failWrites(with: failure)
        let adapter = WP0003World.adapter(bridge)
        let eventKey = WP0003World.eventKey("evt-1", externalID: "ext-1")
        let reminderKey = WP0003World.reminderKey("rem-1", externalID: "ext-r1")
        var eventPatch = EventPatch()
        eventPatch.title = .set("Neu")
        var reminderPatch = ReminderPatch()
        reminderPatch.title = .set("Neu")

        let createEventError = await #expect(throws: MaatError.self) {
            _ = try await adapter.createEvent(EventDraft(calendarID: "cal-w", title: "Neu", start: Self.newStart, end: Self.newEnd, isAllDay: false))
        }
        let updateEventError = await #expect(throws: MaatError.self) {
            _ = try await adapter.updateEvent(eventKey, patch: eventPatch, span: .thisOccurrence)
        }
        let deleteEventError = await #expect(throws: MaatError.self) {
            try await adapter.deleteEvent(eventKey, span: .thisOccurrence)
        }
        let createReminderError = await #expect(throws: MaatError.self) {
            _ = try await adapter.createReminder(ReminderDraft(calendarID: "list-w", title: "Neu", priority: 0))
        }
        let updateReminderError = await #expect(throws: MaatError.self) {
            _ = try await adapter.updateReminder(reminderKey, patch: reminderPatch)
        }
        let deleteReminderError = await #expect(throws: MaatError.self) {
            try await adapter.deleteReminder(reminderKey)
        }
        let errors: [(String, MaatError?)] = [
            ("createEvent", createEventError),
            ("updateEvent", updateEventError),
            ("deleteEvent", deleteEventError),
            ("createReminder", createReminderError),
            ("updateReminder", updateReminderError),
            ("deleteReminder", deleteReminderError),
        ]

        for (operation, error) in errors {
            switch failure {
            case .notFound:
                #expect(wp0003Kind(error) == "notFound", "\(operation)")
            case .readOnly:
                #expect(wp0003Kind(error) == "readOnly", "\(operation)")
            case .failed(let text):
                #expect(error == MaatError.saveFailed(text), "\(operation)")
            }
        }
    }
}
