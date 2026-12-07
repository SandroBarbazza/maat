import Foundation
import Testing
import MaatCore
import MaatFakes

/// Zu testendes Verhalten 3, 4, 5, 6, 14, 15 und 16: Anlegen, Ändern, Kalenderwechsel, Speicherfehler, Löschen, Zähler.
@Suite("WP_0002 InMemoryAppleData: Schreiben", .timeLimit(.minutes(1)))
struct WP0002AppleWriteTests {

    // MARK: 3 Anlegen

    @Test("Termin anlegen: Kennungen L1/X1, dann L2/X2; Werte entsprechen dem Entwurf; changes() meldet einmal")
    func createEvent() async throws {
        let (apple, _) = await WP0002Fixture.world()
        let probe = WP0002StreamProbe(await apple.changes())
        let start = WP0002Time.date(2026, 12, 8, 14, 15)
        let draft = EventDraft(calendarID: "kal-a", title: "Lerngruppe", start: start, end: start.addingTimeInterval(5_400),
                               isAllDay: false, location: "Raum 12", notes: "Kapitel 4 mitnehmen", recurrence: nil)
        let created = try await apple.createEvent(draft)

        #expect(created.key.entity == .event)
        #expect(created.key.localID == "L1")
        #expect(created.key.externalID == "X1")
        #expect(created.key.calendarID == "kal-a")
        #expect(created.key.sourceID == WP0002Fixture.sourceA)
        #expect(created.key.occurrenceDate == nil)
        #expect(created.title == draft.title)
        #expect(created.start == draft.start)
        #expect(created.end == draft.end)
        #expect(created.isAllDay == draft.isAllDay)
        #expect(created.location == draft.location)
        #expect(created.notes == draft.notes)
        #expect(created.recurrence == nil)
        #expect(created.isDetached == false)

        #expect(await probe.waitFor(count: 1))
        try await Task.sleep(for: .milliseconds(100))
        #expect(await probe.items().count == 1)

        let stored = try await apple.event(for: created.key)
        #expect(stored?.title == draft.title)
        #expect(stored?.start == draft.start)

        let second = try await apple.createEvent(WP0002Fixture.eventDraft("Sport", calendarID: "kal-b"))
        #expect(second.key.localID == "L2")
        #expect(second.key.externalID == "X2")
        probe.cancel()
    }

    @Test("Ganztägiger Termin behält isAllDay")
    func createAllDayEvent() async throws {
        let (apple, _) = await WP0002Fixture.world()
        let day = WP0002Time.startOfDay(2026, 12, 9)
        let draft = EventDraft(calendarID: "kal-a", title: "Exkursion", start: day,
                               end: WP0002Time.adding(days: 1, to: day), isAllDay: true)
        let created = try await apple.createEvent(draft)
        #expect(created.isAllDay)
        #expect(try await apple.event(for: created.key)?.isAllDay == true)
    }

    @Test("Erinnerung anlegen: Kennungen L1/X1; Werte entsprechen dem Entwurf; offen; changes() meldet einmal")
    func createReminder() async throws {
        let (apple, _) = await WP0002Fixture.world()
        let probe = WP0002StreamProbe(await apple.changes())
        let due = DueDate(date: WP0002Time.startOfDay(2026, 12, 10), hasTime: false)
        let draft = ReminderDraft(calendarID: "liste-b", title: "Übung 3", due: due, priority: 5, notes: "Aufgaben 1–4",
                                  recurrence: nil)
        let created = try await apple.createReminder(draft)

        #expect(created.key.entity == .reminder)
        #expect(created.key.localID == "L1")
        #expect(created.key.externalID == "X1")
        #expect(created.key.calendarID == "liste-b")
        #expect(created.key.sourceID == WP0002Fixture.sourceA)
        #expect(created.key.occurrenceDate == nil)
        #expect(created.title == draft.title)
        #expect(created.due == draft.due)
        #expect(created.priority == draft.priority)
        #expect(created.notes == draft.notes)
        #expect(created.recurrence == nil)
        #expect(created.isCompleted == false)
        #expect(created.completionDate == nil)

        #expect(await probe.waitFor(count: 1))
        try await Task.sleep(for: .milliseconds(100))
        #expect(await probe.items().count == 1)

        #expect(try await apple.reminder(for: created.key)?.title == draft.title)
        #expect(try await apple.reminders(WP0002Fixture.openReminders).map(\.key) == [created.key])
        probe.cancel()
    }

    // MARK: 4 Standard, unbekannt, schreibgeschützt

    @Test("Anlegen ohne Kalender nutzt den Standard der Art")
    func createUsesDefaultCalendar() async throws {
        let (apple, _) = await WP0002Fixture.world()
        await apple.setDefaultCalendar("kal-b", for: .event)
        await apple.setDefaultCalendar("liste-b", for: .reminder)
        let event = try await apple.createEvent(WP0002Fixture.eventDraft(calendarID: nil))
        let reminder = try await apple.createReminder(WP0002Fixture.reminderDraft(calendarID: nil))
        #expect(event.key.calendarID == "kal-b")
        #expect(reminder.key.calendarID == "liste-b")
    }

    @Test("Anlegen ohne Kalender und ohne Standard wirft invalidInput, Bestand unverändert")
    func createWithoutDefaultFails() async throws {
        let (apple, _) = await WP0002Fixture.world()
        #expect(wp0002Case(await wp0002Error { try await apple.createEvent(WP0002Fixture.eventDraft(calendarID: nil)) }) == "invalidInput")
        #expect(wp0002Case(await wp0002Error { try await apple.createReminder(WP0002Fixture.reminderDraft(calendarID: nil)) }) == "invalidInput")
        #expect(await apple.storedEvents().isEmpty)
        #expect(await apple.storedReminders().isEmpty)
        #expect(await apple.writeCount() == 0)
        // Ein gültiger Aufruf danach gelingt.
        _ = try await apple.createEvent(WP0002Fixture.eventDraft(calendarID: "kal-a"))
        #expect(await apple.storedEvents().count == 1)
    }

    @Test("Unbekannter Kalender wirft notFound, Bestand unverändert")
    func createInUnknownCalendarFails() async throws {
        let (apple, _) = await WP0002Fixture.world()
        #expect(wp0002Case(await wp0002Error { try await apple.createEvent(WP0002Fixture.eventDraft(calendarID: "kal-fehlt")) }) == "notFound")
        #expect(wp0002Case(await wp0002Error { try await apple.createReminder(WP0002Fixture.reminderDraft(calendarID: "liste-fehlt")) }) == "notFound")
        #expect(await apple.storedEvents().isEmpty)
        #expect(await apple.storedReminders().isEmpty)
        #expect(await apple.writeCount() == 0)
        _ = try await apple.createReminder(WP0002Fixture.reminderDraft(calendarID: "liste-a"))
        #expect(await apple.storedReminders().count == 1)
    }

    @Test("Schreibgeschützter Kalender: Anlegen wirft readOnly mit Kalenderkennung, Bestand unverändert")
    func createInReadOnlyCalendarFails() async throws {
        let (apple, _) = await WP0002Fixture.world()
        #expect(await wp0002Error { try await apple.createEvent(WP0002Fixture.eventDraft(calendarID: "kal-ro")) } == .readOnly(calendarID: "kal-ro"))
        #expect(await wp0002Error { try await apple.createReminder(WP0002Fixture.reminderDraft(calendarID: "liste-ro")) } == .readOnly(calendarID: "liste-ro"))
        #expect(await apple.storedEvents().isEmpty)
        #expect(await apple.storedReminders().isEmpty)
        #expect(await apple.writeCount() == 0)
        _ = try await apple.createEvent(WP0002Fixture.eventDraft(calendarID: "kal-a"))
        #expect(await apple.writeCount() == 1)
    }

    @Test("Schreibgeschützter Kalender: Ändern, Löschen und Verschieben dorthin werfen readOnly")
    func modifyingReadOnlyCalendarFails() async throws {
        let (apple, _) = await WP0002Fixture.world()
        // Von aussen angelegt: von aussen gilt kein Schreibschutz.
        let foreign = await apple.externalCreateEvent(WP0002Fixture.eventDraft("Feiertag", calendarID: "kal-ro"))
        let foreignReminder = await apple.externalCreateReminder(WP0002Fixture.reminderDraft("Geteilt", calendarID: "liste-ro"))
        let own = try await apple.createEvent(WP0002Fixture.eventDraft("Lerngruppe", calendarID: "kal-a"))
        let ownReminder = try await apple.createReminder(WP0002Fixture.reminderDraft("Übung 7", calendarID: "liste-a"))

        var eventPatch = EventPatch()
        eventPatch.title = .set("Geändert")
        var reminderPatch = ReminderPatch()
        reminderPatch.title = .set("Geändert")
        var moveEvent = EventPatch()
        moveEvent.calendarID = .set("kal-ro")
        var moveReminder = ReminderPatch()
        moveReminder.calendarID = .set("liste-ro")

        #expect(await wp0002Error { try await apple.updateEvent(foreign.key, patch: eventPatch, span: .thisOccurrence) } == .readOnly(calendarID: "kal-ro"))
        #expect(await wp0002Error { try await apple.deleteEvent(foreign.key, span: .thisOccurrence) } == .readOnly(calendarID: "kal-ro"))
        #expect(await wp0002Error { try await apple.updateReminder(foreignReminder.key, patch: reminderPatch) } == .readOnly(calendarID: "liste-ro"))
        #expect(await wp0002Error { try await apple.deleteReminder(foreignReminder.key) } == .readOnly(calendarID: "liste-ro"))
        #expect(await wp0002Error { try await apple.updateEvent(own.key, patch: moveEvent, span: .thisOccurrence) } == .readOnly(calendarID: "kal-ro"))
        #expect(await wp0002Error { try await apple.updateReminder(ownReminder.key, patch: moveReminder) } == .readOnly(calendarID: "liste-ro"))

        #expect(await apple.writeCount() == 2)
        #expect(try await apple.event(for: foreign.key)?.title == "Feiertag")
        #expect(try await apple.reminder(for: foreignReminder.key)?.title == "Geteilt")
        #expect(try await apple.event(for: own.key)?.key.calendarID == "kal-a")
        #expect(try await apple.reminder(for: ownReminder.key)?.key.calendarID == "liste-a")
    }

    // MARK: 5 Feldweises Ändern

    @Test("Termin ändern: nur gesetzte Felder ändern sich; .set(nil) leert ein optionales Feld")
    func updateEventFieldwise() async throws {
        let (apple, _) = await WP0002Fixture.world()
        let created = try await apple.createEvent(WP0002Fixture.eventDraft("Lerngruppe", location: "Raum 12", notes: "Skript"))

        var patch = EventPatch()
        patch.title = .set("Lerngruppe B")
        let updated = try await apple.updateEvent(created.key, patch: patch, span: .thisOccurrence)
        #expect(updated.key == created.key)
        #expect(updated.title == "Lerngruppe B")
        #expect(updated.start == created.start)
        #expect(updated.end == created.end)
        #expect(updated.isAllDay == created.isAllDay)
        #expect(updated.location == "Raum 12")
        #expect(updated.notes == "Skript")
        #expect(updated.hasAlarms == created.hasAlarms)
        #expect(updated.recurrence == nil)

        var clear = EventPatch()
        clear.location = .set(nil)
        let newStart = WP0002Time.date(2026, 12, 7, 10)
        clear.start = .set(newStart)
        clear.end = .set(newStart.addingTimeInterval(1_800))
        let cleared = try await apple.updateEvent(created.key, patch: clear, span: .thisOccurrence)
        #expect(cleared.location == nil)
        #expect(cleared.notes == "Skript")
        #expect(cleared.title == "Lerngruppe B")
        #expect(cleared.start == newStart)
        #expect(cleared.end == newStart.addingTimeInterval(1_800))
        #expect(cleared.hasAlarms == created.hasAlarms)

        let reread = try await apple.event(for: created.key)
        #expect(reread?.title == "Lerngruppe B")
        #expect(reread?.location == nil)
        #expect(reread?.notes == "Skript")
        #expect(reread?.start == newStart)
        #expect(await apple.writeCount() == 3)
    }

    @Test("Erinnerung ändern: nur gesetzte Felder ändern sich; .set(nil) leert ein optionales Feld")
    func updateReminderFieldwise() async throws {
        let (apple, _) = await WP0002Fixture.world()
        let due = DueDate(date: WP0002Time.date(2026, 12, 9, 17), hasTime: true)
        let created = try await apple.createReminder(WP0002Fixture.reminderDraft("Übung 3", due: due, priority: 1, notes: "Blatt 3"))

        var patch = ReminderPatch()
        patch.priority = .set(9)
        let updated = try await apple.updateReminder(created.key, patch: patch)
        #expect(updated.key == created.key)
        #expect(updated.priority == 9)
        #expect(updated.title == "Übung 3")
        #expect(updated.due == due)
        #expect(updated.notes == "Blatt 3")
        #expect(updated.isCompleted == false)
        #expect(updated.completionDate == nil)
        #expect(updated.hasAlarms == created.hasAlarms)

        var clear = ReminderPatch()
        clear.due = .set(nil)
        clear.title = .set("Übung 3b")
        let cleared = try await apple.updateReminder(created.key, patch: clear)
        #expect(cleared.due == nil)
        #expect(cleared.title == "Übung 3b")
        #expect(cleared.priority == 9)
        #expect(cleared.notes == "Blatt 3")

        var clearNotes = ReminderPatch()
        clearNotes.notes = .set(nil)
        let noNotes = try await apple.updateReminder(created.key, patch: clearNotes)
        #expect(noNotes.notes == nil)
        #expect(noNotes.title == "Übung 3b")

        let reread = try await apple.reminder(for: created.key)
        #expect(reread?.due == nil)
        #expect(reread?.notes == nil)
        #expect(reread?.priority == 9)
    }

    // MARK: 6 Kalenderwechsel

    @Test("Kalenderwechsel eines Termins: externe Kennung bleibt, lokale wechselt (Vorgabe)")
    func moveEventRegeneratesLocalID() async throws {
        let (apple, _) = await WP0002Fixture.world()
        let created = try await apple.createEvent(WP0002Fixture.eventDraft("Lerngruppe", calendarID: "kal-a"))
        var move = EventPatch()
        move.calendarID = .set("kal-b")
        let moved = try await apple.updateEvent(created.key, patch: move, span: .thisOccurrence)

        #expect(moved.key.calendarID == "kal-b")
        #expect(moved.key.externalID == created.key.externalID)
        #expect(moved.key.localID != created.key.localID)
        #expect(moved.title == "Lerngruppe")
        #expect(try await apple.event(for: moved.key)?.key.calendarID == "kal-b")
        #expect(try await apple.event(for: created.key) == nil)
        #expect(try await apple.events(in: WP0002Fixture.wideWindow, calendarIDs: ["kal-a"]).isEmpty)
    }

    @Test("Kalenderwechsel einer Erinnerung: externe Kennung bleibt, lokale wechselt (Vorgabe)")
    func moveReminderRegeneratesLocalID() async throws {
        let (apple, _) = await WP0002Fixture.world()
        let created = try await apple.createReminder(WP0002Fixture.reminderDraft("Übung 3", calendarID: "liste-a"))
        var move = ReminderPatch()
        move.calendarID = .set("liste-b")
        let moved = try await apple.updateReminder(created.key, patch: move)

        #expect(moved.key.calendarID == "liste-b")
        #expect(moved.key.externalID == created.key.externalID)
        #expect(moved.key.localID != created.key.localID)
        #expect(try await apple.reminder(for: moved.key)?.key.calendarID == "liste-b")
        #expect(try await apple.reminder(for: created.key) == nil)
    }

    @Test("Kalenderwechsel mit setMoveRegeneratesLocalID(false): beide Kennungen bleiben")
    func moveKeepsLocalIDWhenDisabled() async throws {
        let (apple, _) = await WP0002Fixture.world()
        await apple.setMoveRegeneratesLocalID(false)
        let event = try await apple.createEvent(WP0002Fixture.eventDraft("Lerngruppe", calendarID: "kal-a"))
        let reminder = try await apple.createReminder(WP0002Fixture.reminderDraft("Übung 3", calendarID: "liste-a"))
        var moveEvent = EventPatch()
        moveEvent.calendarID = .set("kal-b")
        var moveReminder = ReminderPatch()
        moveReminder.calendarID = .set("liste-b")

        let movedEvent = try await apple.updateEvent(event.key, patch: moveEvent, span: .thisOccurrence)
        let movedReminder = try await apple.updateReminder(reminder.key, patch: moveReminder)
        #expect(movedEvent.key.localID == event.key.localID)
        #expect(movedEvent.key.externalID == event.key.externalID)
        #expect(movedEvent.key.calendarID == "kal-b")
        #expect(movedReminder.key.localID == reminder.key.localID)
        #expect(movedReminder.key.externalID == reminder.key.externalID)
        #expect(movedReminder.key.calendarID == "liste-b")
        #expect(try await apple.event(for: movedEvent.key)?.key.calendarID == "kal-b")
        #expect(try await apple.reminder(for: movedReminder.key)?.key.calendarID == "liste-b")

        // Wieder eingeschaltet: der nächste Wechsel vergibt eine neue lokale Kennung.
        await apple.setMoveRegeneratesLocalID(true)
        var back = EventPatch()
        back.calendarID = .set("kal-a")
        let movedBack = try await apple.updateEvent(movedEvent.key, patch: back, span: .thisOccurrence)
        #expect(movedBack.key.localID != event.key.localID)
        #expect(movedBack.key.externalID == event.key.externalID)
    }

    // MARK: 14 Speicherfehler

    @Test("setNextSaveError: nächster Schreibaufruf wirft saveFailed, nichts ändert sich; der übernächste gelingt")
    func nextSaveErrorOnCreate() async throws {
        let (apple, _) = await WP0002Fixture.world()
        await apple.setNextSaveError("Speicher voll")
        #expect(wp0002Case(await wp0002Error { try await apple.createEvent(WP0002Fixture.eventDraft()) }) == "saveFailed")
        #expect(await apple.storedEvents().isEmpty)
        #expect(try await apple.events(in: WP0002Fixture.wideWindow, calendarIDs: nil).isEmpty)
        #expect(await apple.writeCount() == 0)

        let created = try await apple.createEvent(WP0002Fixture.eventDraft("Lerngruppe"))
        #expect(await apple.writeCount() == 1)
        #expect(try await apple.event(for: created.key)?.title == "Lerngruppe")
    }

    @Test("setNextSaveError bei Ändern und Löschen: Eintrag unverändert, Zähler bleibt")
    func nextSaveErrorOnUpdateAndDelete() async throws {
        let (apple, _) = await WP0002Fixture.world()
        let event = try await apple.createEvent(WP0002Fixture.eventDraft("Lerngruppe", notes: "Skript"))
        let reminder = try await apple.createReminder(WP0002Fixture.reminderDraft("Übung 3", priority: 1))
        #expect(await apple.writeCount() == 2)
        let eventsBefore = Set(await apple.storedEvents())
        let remindersBefore = Set(await apple.storedReminders())

        var eventPatch = EventPatch()
        eventPatch.title = .set("Geändert")
        eventPatch.notes = .set(nil)
        await apple.setNextSaveError("Konflikt")
        #expect(wp0002Case(await wp0002Error { try await apple.updateEvent(event.key, patch: eventPatch, span: .thisOccurrence) }) == "saveFailed")

        var complete = ReminderPatch()
        complete.isCompleted = .set(true)
        await apple.setNextSaveError("Konflikt")
        #expect(wp0002Case(await wp0002Error { try await apple.updateReminder(reminder.key, patch: complete) }) == "saveFailed")

        await apple.setNextSaveError("Konflikt")
        #expect(wp0002Case(await wp0002Error { try await apple.deleteEvent(event.key, span: .thisOccurrence) }) == "saveFailed")

        await apple.setNextSaveError("Konflikt")
        #expect(wp0002Case(await wp0002Error { try await apple.deleteReminder(reminder.key) }) == "saveFailed")

        #expect(Set(await apple.storedEvents()) == eventsBefore)
        #expect(Set(await apple.storedReminders()) == remindersBefore)
        #expect(await apple.writeCount() == 2)
        let reminderNow = try await apple.reminder(for: reminder.key)
        #expect(reminderNow?.isCompleted == false)
        #expect(reminderNow?.completionDate == nil)
        #expect(try await apple.event(for: event.key)?.title == "Lerngruppe")

        // Genau ein Aufruf scheitert: der nächste Schreibaufruf gelingt.
        await apple.setNextSaveError("Konflikt")
        #expect(wp0002Case(await wp0002Error { try await apple.updateEvent(event.key, patch: eventPatch, span: .thisOccurrence) }) == "saveFailed")
        let updated = try await apple.updateEvent(event.key, patch: eventPatch, span: .thisOccurrence)
        #expect(updated.title == "Geändert")
        #expect(updated.notes == nil)
        #expect(await apple.writeCount() == 3)
    }

    // MARK: 15 Löschen

    @Test("Termin löschen: Eintrag weg, changes() meldet; erneutes Löschen wirft notFound")
    func deleteEvent() async throws {
        let (apple, _) = await WP0002Fixture.world()
        let keep = try await apple.createEvent(WP0002Fixture.eventDraft("Training", calendarID: "kal-b"))
        let event = try await apple.createEvent(WP0002Fixture.eventDraft("Lerngruppe"))
        let probe = WP0002StreamProbe(await apple.changes())
        try await apple.deleteEvent(event.key, span: .thisOccurrence)
        #expect(await probe.waitFor(count: 1))
        #expect(try await apple.event(for: event.key) == nil)
        #expect(try await apple.events(in: WP0002Fixture.wideWindow, calendarIDs: nil).map(\.key) == [keep.key])
        #expect(await apple.storedEvents().map(\.key) == [keep.key])
        #expect(wp0002Case(await wp0002Error { try await apple.deleteEvent(event.key, span: .thisOccurrence) }) == "notFound")
        probe.cancel()
    }

    @Test("Erinnerung löschen: Eintrag weg, changes() meldet; fehlender Eintrag wirft notFound")
    func deleteReminder() async throws {
        let (apple, _) = await WP0002Fixture.world()
        let reminder = try await apple.createReminder(WP0002Fixture.reminderDraft("Übung 3"))
        let probe = WP0002StreamProbe(await apple.changes())
        try await apple.deleteReminder(reminder.key)
        #expect(await probe.waitFor(count: 1))
        #expect(try await apple.reminder(for: reminder.key) == nil)
        #expect(try await apple.reminders(WP0002Fixture.allReminders).isEmpty)
        #expect(await apple.storedReminders().isEmpty)
        #expect(wp0002Case(await wp0002Error { try await apple.deleteReminder(reminder.key) }) == "notFound")

        let unknown = AppleItemKey(entity: .reminder, localID: "L999", externalID: "X999", calendarID: "liste-a",
                                   sourceID: WP0002Fixture.sourceA)
        #expect(wp0002Case(await wp0002Error { try await apple.deleteReminder(unknown) }) == "notFound")
        probe.cancel()
    }

    @Test("Ändern eines fehlenden Eintrags wirft notFound")
    func updateMissingFails() async throws {
        let (apple, _) = await WP0002Fixture.world()
        let unknownEvent = AppleItemKey(entity: .event, localID: "L999", externalID: "X999", calendarID: "kal-a",
                                        sourceID: WP0002Fixture.sourceA)
        let unknownReminder = AppleItemKey(entity: .reminder, localID: "L998", externalID: "X998", calendarID: "liste-a",
                                           sourceID: WP0002Fixture.sourceA)
        var eventPatch = EventPatch()
        eventPatch.title = .set("Neu")
        var reminderPatch = ReminderPatch()
        reminderPatch.title = .set("Neu")
        #expect(wp0002Case(await wp0002Error { try await apple.updateEvent(unknownEvent, patch: eventPatch, span: .thisOccurrence) }) == "notFound")
        #expect(wp0002Case(await wp0002Error { try await apple.deleteEvent(unknownEvent, span: .thisAndFuture) }) == "notFound")
        #expect(wp0002Case(await wp0002Error { try await apple.updateReminder(unknownReminder, patch: reminderPatch) }) == "notFound")
        #expect(await apple.writeCount() == 0)
    }

    // MARK: 16 writeCount

    @Test("writeCount zählt nur erfolgreiche Portaufrufe, keine Lesezugriffe, Fehler oder Änderungen von aussen")
    func writeCountCountsSuccessfulPortCallsOnly() async throws {
        let (apple, _) = await WP0002Fixture.world()
        #expect(await apple.writeCount() == 0)
        let event = try await apple.createEvent(WP0002Fixture.eventDraft())
        let reminder = try await apple.createReminder(WP0002Fixture.reminderDraft())
        var eventPatch = EventPatch()
        eventPatch.title = .set("Neu")
        _ = try await apple.updateEvent(event.key, patch: eventPatch, span: .thisOccurrence)
        var reminderPatch = ReminderPatch()
        reminderPatch.priority = .set(3)
        _ = try await apple.updateReminder(reminder.key, patch: reminderPatch)
        #expect(await apple.writeCount() == 4)

        // Lesen zählt nicht.
        _ = try await apple.events(in: WP0002Fixture.wideWindow, calendarIDs: nil)
        _ = try await apple.reminders(WP0002Fixture.allReminders)
        _ = try await apple.calendars(for: .event)
        // Gescheiterte Aufrufe zählen nicht.
        _ = await wp0002Error { try await apple.createEvent(WP0002Fixture.eventDraft(calendarID: "kal-ro")) }
        _ = await wp0002Error { try await apple.createEvent(WP0002Fixture.eventDraft(calendarID: "kal-fehlt")) }
        await apple.setAccess(.denied, for: .reminder)
        _ = await wp0002Error { try await apple.createReminder(WP0002Fixture.reminderDraft()) }
        await apple.setAccess(.fullAccess, for: .reminder)
        await apple.setNextSaveError("Fehler")
        _ = await wp0002Error { try await apple.deleteEvent(event.key, span: .thisOccurrence) }
        #expect(await apple.writeCount() == 4)

        // Änderungen von aussen zählen nicht.
        let foreign = await apple.externalCreateEvent(WP0002Fixture.eventDraft("Extern"))
        await apple.externalUpdateEvent(foreign.key, eventPatch, span: .thisOccurrence)
        await apple.externalUpdateReminder(reminder.key, reminderPatch)
        await apple.externalDelete(foreign.key)
        _ = await apple.duplicate(reminder.key, intoCalendar: "liste-b")
        await apple.regenerateLocalIDs(calendarID: "kal-a")
        #expect(await apple.writeCount() == 4)

        try await apple.deleteReminder(reminder.key)
        #expect(await apple.writeCount() == 5)
    }
}
