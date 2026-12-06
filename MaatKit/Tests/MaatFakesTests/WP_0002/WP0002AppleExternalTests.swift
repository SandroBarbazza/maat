import Foundation
import Testing
import MaatCore
import MaatFakes

/// Zu testendes Verhalten 12, 13 und 17 sowie «Von aussen», «Auffinden» und «Signal» aus dem Umfang.
@Suite("WP_0002 InMemoryAppleData: Änderungen von aussen, Auffinden und Signal", .timeLimit(.minutes(1)))
struct WP0002AppleExternalTests {

    // MARK: Von aussen

    @Test("Änderungen von aussen prüfen weder Zugriff noch Schreibschutz und sind danach lesbar")
    func externalChangesBypassChecks() async throws {
        let (apple, _) = await WP0002Fixture.world()
        await apple.setAccess(.denied, for: .event)
        await apple.setAccess(.denied, for: .reminder)
        let event = await apple.externalCreateEvent(WP0002Fixture.eventDraft("Feiertag", calendarID: "kal-ro"))
        let reminder = await apple.externalCreateReminder(WP0002Fixture.reminderDraft("Geteilt", calendarID: "liste-ro"))
        var eventPatch = EventPatch()
        eventPatch.location = .set("Aula")
        await apple.externalUpdateEvent(event.key, eventPatch, span: .thisOccurrence)
        var reminderPatch = ReminderPatch()
        reminderPatch.priority = .set(1)
        await apple.externalUpdateReminder(reminder.key, reminderPatch)

        await apple.setAccess(.fullAccess, for: .event)
        await apple.setAccess(.fullAccess, for: .reminder)
        let storedEvent = try await apple.event(for: event.key)
        #expect(storedEvent?.title == "Feiertag")
        #expect(storedEvent?.location == "Aula")
        #expect(storedEvent?.key.calendarID == "kal-ro")
        let storedReminder = try await apple.reminder(for: reminder.key)
        #expect(storedReminder?.title == "Geteilt")
        #expect(storedReminder?.priority == 1)
        #expect(storedReminder?.key.calendarID == "liste-ro")
        #expect(event.key.externalID != nil)
        #expect(reminder.key.externalID != nil)
        #expect(await apple.writeCount() == 0)
    }

    @Test("externalDelete entfernt Termine und Erinnerungen")
    func externalDelete() async throws {
        let (apple, _) = await WP0002Fixture.world()
        let event = try await apple.createEvent(WP0002Fixture.eventDraft("Lerngruppe"))
        let reminder = try await apple.createReminder(WP0002Fixture.reminderDraft("Übung 3"))
        await apple.externalDelete(event.key)
        await apple.externalDelete(reminder.key)
        #expect(try await apple.event(for: event.key) == nil)
        #expect(try await apple.reminder(for: reminder.key) == nil)
        #expect(await apple.storedEvents().isEmpty)
        #expect(await apple.storedReminders().isEmpty)
        #expect(await apple.writeCount() == 2)
    }

    @Test("externalUpdateEvent mit Reichweite «nur dieses» löst ein Vorkommen ab")
    func externalUpdateOccurrence() async throws {
        let (apple, _) = await WP0002Fixture.world()
        let start = WP0002Time.monday
        let rule = RecurrenceRule(frequency: .daily, interval: 1, weekdays: nil, endDate: nil, occurrenceCount: nil)
        _ = await apple.externalCreateEvent(WP0002Fixture.eventDraft("Vorlesung", start: start, recurrence: rule))
        let window = WP0002Time.days(from: start, count: 3)
        let before = try await apple.events(in: window, calendarIDs: nil).sorted { $0.start < $1.start }
        let tuesday = try #require(before.count == 3 ? before[1] : nil)

        var patch = EventPatch()
        patch.title = .set("Vorlesung fällt aus")
        await apple.externalUpdateEvent(tuesday.key, patch, span: .thisOccurrence)
        let after = try await apple.events(in: window, calendarIDs: nil).sorted { $0.start < $1.start }
        #expect(after.map(\.title) == ["Vorlesung", "Vorlesung fällt aus", "Vorlesung"])
        #expect(after.map(\.isDetached) == [false, true, false])
        #expect(after.map(\.key.occurrenceDate) == before.map(\.key.occurrenceDate))
    }

    // MARK: 12 regenerateLocalIDs

    @Test("regenerateLocalIDs: lokale Kennungen neu, externe gleich, alte Schlüssel nicht mehr auffindbar, andere Kalender unberührt")
    func regenerateLocalIDs() async throws {
        let (apple, _) = await WP0002Fixture.world()
        let first = try await apple.createEvent(WP0002Fixture.eventDraft("Vorlesung", calendarID: "kal-a"))
        let second = try await apple.createEvent(WP0002Fixture.eventDraft("Übungsstunde", calendarID: "kal-a",
                                                                          start: WP0002Time.date(2026, 12, 8, 10)))
        let untouched = try await apple.createEvent(WP0002Fixture.eventDraft("Training", calendarID: "kal-b"))
        let reminder = try await apple.createReminder(WP0002Fixture.reminderDraft("Übung 3", calendarID: "liste-a"))
        let probe = WP0002StreamProbe(await apple.changes())

        await apple.regenerateLocalIDs(calendarID: "kal-a")
        await apple.regenerateLocalIDs(calendarID: "liste-a")
        #expect(await probe.waitFor(count: 2))

        #expect(try await apple.event(for: first.key) == nil)
        #expect(try await apple.event(for: second.key) == nil)
        #expect(try await apple.reminder(for: reminder.key) == nil)
        #expect(try await apple.event(for: untouched.key)?.key == untouched.key)

        let inA = try await apple.events(in: WP0002Fixture.wideWindow, calendarIDs: ["kal-a"])
        #expect(inA.count == 2)
        #expect(Set(inA.compactMap(\.key.externalID)) == Set([first.key.externalID, second.key.externalID].compactMap { $0 }))
        let oldLocal: Set<String> = [first.key.localID, second.key.localID, untouched.key.localID, reminder.key.localID]
        for item in inA {
            #expect(oldLocal.contains(item.key.localID) == false)
            #expect(try await apple.event(for: item.key)?.key == item.key)
        }
        #expect(Set(inA.map(\.key.localID)).count == 2)

        let firstExternal = try #require(first.key.externalID)
        let byExternal = try await apple.keys(withExternalID: firstExternal, entity: .event)
        #expect(byExternal.count == 1)
        #expect(byExternal.first?.localID != first.key.localID)
        #expect(byExternal.first?.calendarID == "kal-a")

        let reminders = try await apple.reminders(WP0002Fixture.allReminders)
        #expect(reminders.count == 1)
        #expect(reminders.first?.key.externalID == reminder.key.externalID)
        #expect(reminders.first.map { oldLocal.contains($0.key.localID) } == false)
        #expect(await apple.writeCount() == 4)
        probe.cancel()
    }

    // MARK: 13 duplicate

    @Test("duplicate: Kopie mit gleicher externer Kennung im anderen Kalender; keys liefert beide Termine")
    func duplicateEvent() async throws {
        let (apple, _) = await WP0002Fixture.world()
        let event = try await apple.createEvent(WP0002Fixture.eventDraft("Lerngruppe", calendarID: "kal-a"))
        let copy = await apple.duplicate(event.key, intoCalendar: "kal-b")
        #expect(copy.calendarID == "kal-b")
        #expect(copy.externalID == event.key.externalID)
        #expect(copy.localID != event.key.localID)
        #expect(try await apple.event(for: copy)?.title == "Lerngruppe")
        #expect(try await apple.event(for: event.key)?.key.calendarID == "kal-a")

        let externalID = try #require(event.key.externalID)
        let keys = try await apple.keys(withExternalID: externalID, entity: .event)
        #expect(keys.count == 2)
        #expect(Set(keys.map(\.localID)) == [event.key.localID, copy.localID])
        #expect(Set(keys.map(\.calendarID)) == ["kal-a", "kal-b"])
        #expect(try await apple.events(in: WP0002Fixture.wideWindow, calendarIDs: nil).count == 2)
    }

    @Test("duplicate: keys liefert bei Erinnerungen alle Treffer")
    func duplicateReminder() async throws {
        let (apple, _) = await WP0002Fixture.world()
        let reminder = try await apple.createReminder(WP0002Fixture.reminderDraft("Übung 3", calendarID: "liste-a"))
        let copyB = await apple.duplicate(reminder.key, intoCalendar: "liste-b")
        let copyRO = await apple.duplicate(reminder.key, intoCalendar: "liste-ro")
        let externalID = try #require(reminder.key.externalID)
        let keys = try await apple.keys(withExternalID: externalID, entity: .reminder)
        #expect(keys.count == 3)
        #expect(Set(keys) == [reminder.key, copyB, copyRO])
        #expect(Set(keys.map(\.calendarID)) == ["liste-a", "liste-b", "liste-ro"])
    }

    @Test("keys bei Terminserien: je Kopie das erste Vorkommen")
    func keysForDuplicatedSeries() async throws {
        let (apple, _) = await WP0002Fixture.world()
        let start = WP0002Time.monday
        let rule = RecurrenceRule(frequency: .weekly, interval: 1, weekdays: nil, endDate: nil, occurrenceCount: nil)
        let series = try await apple.createEvent(WP0002Fixture.eventDraft("Kolloquium", start: start, recurrence: rule))
        let copy = await apple.duplicate(series.key, intoCalendar: "kal-b")
        let externalID = try #require(series.key.externalID)
        let keys = try await apple.keys(withExternalID: externalID, entity: .event)
        #expect(keys.count == 2)
        #expect(Set(keys.map(\.calendarID)) == ["kal-a", "kal-b"])
        #expect(keys.allSatisfy { $0.occurrenceDate == start })
        #expect(Set(keys.map(\.localID)) == [series.key.localID, copy.localID])
    }

    // MARK: Auffinden

    @Test("event(for:) und reminder(for:) liefern nil für unbekannte Kennungen und falsche Art")
    func lookupUnknown() async throws {
        let (apple, _) = await WP0002Fixture.world()
        let event = try await apple.createEvent(WP0002Fixture.eventDraft())
        let reminder = try await apple.createReminder(WP0002Fixture.reminderDraft())
        let unknown = AppleItemKey(entity: .event, localID: "L404", externalID: "X404", calendarID: "kal-a",
                                   sourceID: WP0002Fixture.sourceA)
        #expect(try await apple.event(for: unknown) == nil)
        #expect(try await apple.keys(withExternalID: "X404", entity: .event).isEmpty)
        #expect(try await apple.event(for: event.key)?.key == event.key)
        #expect(try await apple.reminder(for: reminder.key)?.key == reminder.key)
        let reminderExternal = try #require(reminder.key.externalID)
        #expect(try await apple.keys(withExternalID: reminderExternal, entity: .reminder) == [reminder.key])
        #expect(try await apple.keys(withExternalID: reminderExternal, entity: .event).isEmpty)
    }

    // MARK: Signal und 17 mehrere Abonnenten

    @Test("changes() meldet Änderungen von aussen, regenerateLocalIDs und Verfügbarkeitswechsel")
    func signalSources() async throws {
        let (apple, _) = await WP0002Fixture.world()
        let event = try await apple.createEvent(WP0002Fixture.eventDraft())
        let reminder = try await apple.createReminder(WP0002Fixture.reminderDraft())
        let eventPatch: EventPatch = {
            var patch = EventPatch()
            patch.title = .set("Neu")
            return patch
        }()
        let reminderPatch: ReminderPatch = {
            var patch = ReminderPatch()
            patch.title = .set("Neu")
            return patch
        }()

        // Je Auslöser ein frisches Abonnement: es sieht nur Signale nach seinem Abschluss.
        let triggers: [(String, @Sendable () async throws -> Void)] = [
            ("externalCreateEvent", { _ = await apple.externalCreateEvent(WP0002Fixture.eventDraft("Extern")) }),
            ("externalCreateReminder", { _ = await apple.externalCreateReminder(WP0002Fixture.reminderDraft("Extern")) }),
            ("externalUpdateEvent", { await apple.externalUpdateEvent(event.key, eventPatch, span: .thisOccurrence) }),
            ("externalUpdateReminder", { await apple.externalUpdateReminder(reminder.key, reminderPatch) }),
            ("duplicate", { _ = await apple.duplicate(reminder.key, intoCalendar: "liste-b") }),
            ("setCalendarAvailable false", { await apple.setCalendarAvailable("kal-b", false) }),
            ("setCalendarAvailable true", { await apple.setCalendarAvailable("kal-b", true) }),
            ("regenerateLocalIDs", { await apple.regenerateLocalIDs(calendarID: "kal-a") }),
            ("updateReminder", { _ = try await apple.updateReminder(reminder.key, patch: reminderPatch) }),
            ("externalDelete", { await apple.externalDelete(reminder.key) }),
        ]
        for (label, trigger) in triggers {
            let probe = WP0002StreamProbe(await apple.changes())
            try await trigger()
            let delivered = await probe.waitFor(count: 1)
            #expect(delivered, "kein Signal nach \(label)")
            probe.cancel()
        }
    }

    @Test("Mehrere Abonnenten von changes() erhalten jedes Signal")
    func multipleSubscribers() async throws {
        let (apple, _) = await WP0002Fixture.world()
        let first = WP0002StreamProbe(await apple.changes())
        let second = WP0002StreamProbe(await apple.changes())
        let third = WP0002StreamProbe(await apple.changes())

        let event = try await apple.createEvent(WP0002Fixture.eventDraft())
        await apple.externalDelete(event.key)
        _ = try await apple.createReminder(WP0002Fixture.reminderDraft())

        #expect(await first.waitFor(count: 3))
        #expect(await second.waitFor(count: 3))
        #expect(await third.waitFor(count: 3))
        first.cancel()
        second.cancel()
        third.cancel()
    }
}
