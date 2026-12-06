import Foundation
import Testing
import MaatCore
import MaatFakes

/// Zu testendes Verhalten 1, 2 und 11: Zugriff, Kalender und Standard, unzugängliche Kalender.
@Suite("WP_0002 InMemoryAppleData: Zugriff und Kalender", .timeLimit(.minutes(1)))
struct WP0002AppleAccessTests {

    // MARK: 1 Zugriff

    @Test("Vorgabe ist Vollzugriff für Termine und Erinnerungen")
    func defaultFullAccess() async {
        let apple = InMemoryAppleData(clock: TestClock(WP0002Time.monday))
        #expect(await apple.accessState(for: .event) == .fullAccess)
        #expect(await apple.accessState(for: .reminder) == .fullAccess)
    }

    @Test("Ohne Vollzugriff auf Termine werfen Lesen und Schreiben accessDenied(.event)",
          arguments: [AccessState.denied, .notDetermined, .writeOnly])
    func eventAccessDenied(_ state: AccessState) async throws {
        let (apple, _) = await WP0002Fixture.world()
        let created = try await apple.createEvent(WP0002Fixture.eventDraft())
        let externalID = try #require(created.key.externalID)
        await apple.setAccess(state, for: .event)
        #expect(await apple.accessState(for: .event) == state)

        let window = WP0002Fixture.wideWindow
        let expected = MaatError.accessDenied(.event)
        #expect(await wp0002Error { try await apple.calendars(for: .event) } == expected)
        #expect(await wp0002Error { try await apple.events(in: window, calendarIDs: nil) } == expected)
        #expect(await wp0002Error { try await apple.event(for: created.key) } == expected)
        #expect(await wp0002Error { try await apple.keys(withExternalID: externalID, entity: .event) } == expected)
        #expect(await wp0002Error { try await apple.createEvent(WP0002Fixture.eventDraft("Neu")) } == expected)
        var patch = EventPatch()
        patch.title = .set("Geändert")
        #expect(await wp0002Error { try await apple.updateEvent(created.key, patch: patch, span: .thisOccurrence) } == expected)
        #expect(await wp0002Error { try await apple.deleteEvent(created.key, span: .thisOccurrence) } == expected)

        // Erinnerungen bleiben zugänglich.
        #expect(await apple.accessState(for: .reminder) == .fullAccess)
        _ = try await apple.reminders(WP0002Fixture.allReminders)

        // Nach Rückkehr des Zugriffs ist nichts verändert.
        await apple.setAccess(.fullAccess, for: .event)
        let after = try await apple.events(in: window, calendarIDs: nil)
        #expect(after.count == 1)
        #expect(after.first?.title == created.title)
        #expect(await apple.writeCount() == 1)
    }

    @Test("Ohne Vollzugriff auf Erinnerungen werfen Lesen und Schreiben accessDenied(.reminder)",
          arguments: [AccessState.denied, .notDetermined, .writeOnly])
    func reminderAccessDenied(_ state: AccessState) async throws {
        let (apple, _) = await WP0002Fixture.world()
        let created = try await apple.createReminder(WP0002Fixture.reminderDraft())
        let externalID = try #require(created.key.externalID)
        await apple.setAccess(state, for: .reminder)
        #expect(await apple.accessState(for: .reminder) == state)

        let expected = MaatError.accessDenied(.reminder)
        #expect(await wp0002Error { try await apple.calendars(for: .reminder) } == expected)
        #expect(await wp0002Error { try await apple.reminders(WP0002Fixture.allReminders) } == expected)
        #expect(await wp0002Error { try await apple.reminder(for: created.key) } == expected)
        #expect(await wp0002Error { try await apple.keys(withExternalID: externalID, entity: .reminder) } == expected)
        #expect(await wp0002Error { try await apple.createReminder(WP0002Fixture.reminderDraft("Neu")) } == expected)
        var patch = ReminderPatch()
        patch.title = .set("Geändert")
        #expect(await wp0002Error { try await apple.updateReminder(created.key, patch: patch) } == expected)
        #expect(await wp0002Error { try await apple.deleteReminder(created.key) } == expected)

        // Termine bleiben zugänglich.
        #expect(await apple.accessState(for: .event) == .fullAccess)
        _ = try await apple.events(in: WP0002Fixture.wideWindow, calendarIDs: nil)

        await apple.setAccess(.fullAccess, for: .reminder)
        let after = try await apple.reminders(WP0002Fixture.allReminders)
        #expect(after.count == 1)
        #expect(after.first?.title == created.title)
        #expect(await apple.writeCount() == 1)
    }

    @Test("requestAccess liefert und setzt den hinterlegten Stand, je Art getrennt")
    func requestAccessUsesConfiguredState() async throws {
        let apple = InMemoryAppleData(clock: TestClock(WP0002Time.monday))
        await apple.setAccess(.notDetermined, for: .event)
        await apple.setAccess(.notDetermined, for: .reminder)
        await apple.setAccessAfterRequest(.denied, for: .event)
        await apple.setAccessAfterRequest(.writeOnly, for: .reminder)

        #expect(try await apple.requestAccess(for: .event) == .denied)
        #expect(await apple.accessState(for: .event) == .denied)
        #expect(await apple.accessState(for: .reminder) == .notDetermined)

        #expect(try await apple.requestAccess(for: .reminder) == .writeOnly)
        #expect(await apple.accessState(for: .reminder) == .writeOnly)
        #expect(await apple.accessState(for: .event) == .denied)
    }

    @Test("requestAccess ohne hinterlegten Stand liefert und setzt Vollzugriff")
    func requestAccessDefaultsToFullAccess() async throws {
        let apple = InMemoryAppleData(clock: TestClock(WP0002Time.monday))
        await apple.setAccess(.notDetermined, for: .event)
        #expect(try await apple.requestAccess(for: .event) == .fullAccess)
        #expect(await apple.accessState(for: .event) == .fullAccess)
        _ = try await apple.events(in: WP0002Fixture.wideWindow, calendarIDs: nil)
    }

    // MARK: 2 Kalender und Standard

    @Test("Registrierte Kalender erscheinen nach Art getrennt und unverändert")
    func calendarsSeparatedByEntity() async throws {
        let apple = InMemoryAppleData(clock: TestClock(WP0002Time.monday))
        let eventA = WP0002Fixture.calendar("kal-a", .event)
        let eventB = WP0002Fixture.calendar("kal-b", .event, source: WP0002Fixture.sourceB, writable: false)
        let list = WP0002Fixture.calendar("liste-a", .reminder, source: WP0002Fixture.sourceB)
        await apple.addCalendar(eventA)
        await apple.addCalendar(list)
        await apple.addCalendar(eventB)

        let events = try await apple.calendars(for: .event)
        let reminders = try await apple.calendars(for: .reminder)
        #expect(Set(events) == [eventA, eventB])
        #expect(events.count == 2)
        #expect(reminders == [list])
    }

    @Test("defaultCalendarID folgt setDefaultCalendar, je Art getrennt")
    func defaultCalendarFollowsSetting() async throws {
        let (apple, _) = await WP0002Fixture.world()
        await apple.setDefaultCalendar("kal-b", for: .event)
        await apple.setDefaultCalendar("liste-a", for: .reminder)
        #expect(try await apple.defaultCalendarID(for: .event) == "kal-b")
        #expect(try await apple.defaultCalendarID(for: .reminder) == "liste-a")

        await apple.setDefaultCalendar("kal-a", for: .event)
        #expect(try await apple.defaultCalendarID(for: .event) == "kal-a")
        #expect(try await apple.defaultCalendarID(for: .reminder) == "liste-a")

        await apple.setDefaultCalendar(nil, for: .reminder)
        #expect(try await apple.defaultCalendarID(for: .reminder) == nil)
        #expect(try await apple.defaultCalendarID(for: .event) == "kal-a")
    }

    @Test("Filter calendarIDs bei Terminen und Erinnerungen")
    func calendarFilter() async throws {
        let (apple, _) = await WP0002Fixture.world()
        let inA = try await apple.createEvent(WP0002Fixture.eventDraft("Vorlesung", calendarID: "kal-a"))
        let inB = try await apple.createEvent(WP0002Fixture.eventDraft("Sport", calendarID: "kal-b"))
        let listA = try await apple.createReminder(WP0002Fixture.reminderDraft("Übung 1", calendarID: "liste-a"))
        let listB = try await apple.createReminder(WP0002Fixture.reminderDraft("Übung 2", calendarID: "liste-b"))

        let window = WP0002Fixture.wideWindow
        #expect(try await apple.events(in: window, calendarIDs: ["kal-a"]).map(\.key) == [inA.key])
        #expect(try await apple.events(in: window, calendarIDs: ["kal-b"]).map(\.key) == [inB.key])
        #expect(Set(try await apple.events(in: window, calendarIDs: nil).map(\.key)) == [inA.key, inB.key])

        let query = ReminderQuery(calendarIDs: ["liste-b"], includeIncomplete: true, completedSince: nil)
        #expect(try await apple.reminders(query).map(\.key) == [listB.key])
        #expect(Set(try await apple.reminders(WP0002Fixture.openReminders).map(\.key)) == [listA.key, listB.key])
    }

    // MARK: 11 Unzugänglicher Kalender

    @Test("Unzugänglicher Terminkalender fehlt in allen Lesezugriffen; nach Rückkehr gleiche Kennungen")
    func unavailableEventCalendar() async throws {
        let (apple, _) = await WP0002Fixture.world()
        let hidden = try await apple.createEvent(WP0002Fixture.eventDraft("Seminar", calendarID: "kal-a"))
        let visible = try await apple.createEvent(WP0002Fixture.eventDraft("Training", calendarID: "kal-b"))
        let hiddenExternal = try #require(hidden.key.externalID)
        let window = WP0002Fixture.wideWindow

        await apple.setCalendarAvailable("kal-a", false)
        #expect(try await apple.calendars(for: .event).map(\.id).contains("kal-a") == false)
        #expect(try await apple.events(in: window, calendarIDs: nil).map(\.key) == [visible.key])
        #expect(try await apple.events(in: window, calendarIDs: ["kal-a"]).isEmpty)
        #expect(try await apple.event(for: hidden.key) == nil)
        #expect(try await apple.keys(withExternalID: hiddenExternal, entity: .event).isEmpty)
        #expect(try await apple.event(for: visible.key) != nil)

        await apple.setCalendarAvailable("kal-a", true)
        #expect(try await apple.calendars(for: .event).map(\.id).contains("kal-a"))
        let back = try await apple.event(for: hidden.key)
        #expect(back?.key == hidden.key)
        #expect(back?.title == "Seminar")
        #expect(Set(try await apple.events(in: window, calendarIDs: nil).map(\.key)) == [hidden.key, visible.key])
        #expect(try await apple.keys(withExternalID: hiddenExternal, entity: .event).map(\.localID) == [hidden.key.localID])
    }

    @Test("Unzugängliche Liste fehlt in allen Lesezugriffen; nach Rückkehr gleiche Kennungen")
    func unavailableReminderList() async throws {
        let (apple, _) = await WP0002Fixture.world()
        let hidden = try await apple.createReminder(WP0002Fixture.reminderDraft("Übung 4", calendarID: "liste-a"))
        let visible = try await apple.createReminder(WP0002Fixture.reminderDraft("Übung 5", calendarID: "liste-b"))
        let hiddenExternal = try #require(hidden.key.externalID)

        await apple.setCalendarAvailable("liste-a", false)
        #expect(try await apple.calendars(for: .reminder).map(\.id).contains("liste-a") == false)
        #expect(try await apple.reminders(WP0002Fixture.allReminders).map(\.key) == [visible.key])
        #expect(try await apple.reminder(for: hidden.key) == nil)
        #expect(try await apple.keys(withExternalID: hiddenExternal, entity: .reminder).isEmpty)

        await apple.setCalendarAvailable("liste-a", true)
        #expect(try await apple.reminder(for: hidden.key)?.key == hidden.key)
        #expect(Set(try await apple.reminders(WP0002Fixture.allReminders).map(\.key)) == [hidden.key, visible.key])
        #expect(try await apple.keys(withExternalID: hiddenExternal, entity: .reminder) == [hidden.key])
    }

    @Test("Schreiben auf einen unzugänglichen Kalender wirft notFound, nichts ändert sich")
    func writingToUnavailableCalendarFails() async throws {
        let (apple, _) = await WP0002Fixture.world()
        let event = try await apple.createEvent(WP0002Fixture.eventDraft("Seminar", calendarID: "kal-a"))
        let reminder = try await apple.createReminder(WP0002Fixture.reminderDraft("Übung 6", calendarID: "liste-a"))
        await apple.setCalendarAvailable("kal-a", false)
        await apple.setCalendarAvailable("liste-a", false)

        var eventPatch = EventPatch()
        eventPatch.title = .set("Geändert")
        var reminderPatch = ReminderPatch()
        reminderPatch.title = .set("Geändert")
        #expect(wp0002Case(await wp0002Error { try await apple.createEvent(WP0002Fixture.eventDraft(calendarID: "kal-a")) }) == "notFound")
        #expect(wp0002Case(await wp0002Error { try await apple.updateEvent(event.key, patch: eventPatch, span: .thisOccurrence) }) == "notFound")
        #expect(wp0002Case(await wp0002Error { try await apple.deleteEvent(event.key, span: .thisOccurrence) }) == "notFound")
        #expect(wp0002Case(await wp0002Error { try await apple.createReminder(WP0002Fixture.reminderDraft(calendarID: "liste-a")) }) == "notFound")
        #expect(wp0002Case(await wp0002Error { try await apple.updateReminder(reminder.key, patch: reminderPatch) }) == "notFound")
        #expect(wp0002Case(await wp0002Error { try await apple.deleteReminder(reminder.key) }) == "notFound")
        // Verschieben in einen unzugänglichen Kalender.
        let other = try await apple.createEvent(WP0002Fixture.eventDraft("Training", calendarID: "kal-b"))
        var move = EventPatch()
        move.calendarID = .set("kal-a")
        #expect(wp0002Case(await wp0002Error { try await apple.updateEvent(other.key, patch: move, span: .thisOccurrence) }) == "notFound")

        #expect(await apple.writeCount() == 3)
        await apple.setCalendarAvailable("kal-a", true)
        await apple.setCalendarAvailable("liste-a", true)
        #expect(try await apple.event(for: event.key)?.title == "Seminar")
        #expect(try await apple.reminder(for: reminder.key)?.title == "Übung 6")
        #expect(try await apple.event(for: other.key)?.key.calendarID == "kal-b")
        #expect(try await apple.events(in: WP0002Fixture.wideWindow, calendarIDs: nil).count == 2)
        #expect(try await apple.reminders(WP0002Fixture.allReminders).count == 1)
    }
}
