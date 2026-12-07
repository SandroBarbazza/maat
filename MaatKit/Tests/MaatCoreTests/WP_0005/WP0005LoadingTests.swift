import Foundation
import Testing
import MaatCore
import MaatFakes

/// Zu testendes Verhalten 1, 2, 10 (Laden), 19, 24, 25: Bestand, Zugriff, Fenster, Schreibschutz, Lesefehler.
@Suite("WP_0005 Laden: Bestand, Zugriff, Fenster und Lesefehler", .timeLimit(.minutes(1)))
struct WP0005LoadingTests {

    // MARK: 1 Bestand ohne Übernahme (P1)

    @Test("Vorhandene Termine und Erinnerungen erscheinen als .apple(key), ohne dass ein Datensatz entsteht")
    func inventoryWithoutAdoption() async throws {
        let world = await WP0005World()
        let event = await world.event("Lerngruppe")
        let reminder = await world.reminder("Übung 3", due: DueDate(date: WP0005Time.date(2026, 12, 9), hasTime: false))

        let snapshot = try await world.engine.refresh()

        let eventItem = try #require(snapshot.wp0005Item(.apple(event.key)))
        #expect(eventItem.entity == .event)
        #expect(eventItem.title == "Lerngruppe")
        #expect(eventItem.event == event)
        #expect(eventItem.reminder == nil)
        #expect(eventItem.record == nil)
        #expect(eventItem.linkState == .linked)
        #expect(eventItem.calendarID == "kal-a")
        #expect(eventItem.kanban == nil)

        let reminderItem = try #require(snapshot.wp0005Item(.apple(reminder.key)))
        #expect(reminderItem.entity == .reminder)
        #expect(reminderItem.title == "Übung 3")
        #expect(reminderItem.reminder == reminder)
        #expect(reminderItem.event == nil)
        #expect(reminderItem.record == nil)
        #expect(reminderItem.calendarID == "liste-a")
        #expect(reminderItem.kanban == .open)

        #expect(snapshot.items.count == 2)
        #expect(snapshot.history.isEmpty)
        #expect(snapshot.issues.isEmpty)
        #expect(snapshot.access == [.event: .fullAccess, .reminder: .fullAccess])
        #expect(Set(snapshot.calendars.map(\.id)) == Set(WP0005Fixture.calendars.map(\.id)))

        #expect(try await world.store.all(ItemRecord.self).isEmpty)
        #expect(try await world.journalCount() == 0)
        #expect(await world.apple.writeCount() == 0)

        let current = await world.engine.snapshot()
        #expect(current.items.map(\.id) == snapshot.items.map(\.id))
    }

    @Test("Bereiche, Bereichsquellen und fixe Kalender stehen im Snapshot")
    func areasAndFixedCalendars() async throws {
        let world = await WP0005World()
        let area = try await world.area("Databases")
        try await world.source(area, calendarID: "liste-a", entity: .reminder)
        try await world.put([
            CalendarSetting(id: world.ids.next(), calendarID: "kal-a", isFixed: true),
            CalendarSetting(id: world.ids.next(), calendarID: "kal-b", isFixed: false),
        ])

        let snapshot = try await world.engine.refresh()

        #expect(snapshot.areas == [area])
        #expect(snapshot.areaSources.map(\.calendarID) == ["liste-a"])
        #expect(snapshot.areaSources.map(\.areaID) == [area.id])
        #expect(snapshot.fixedCalendarIDs == ["kal-a"])
    }

    // MARK: 24 Schreibschutz und fixe Kalender

    @Test("Schreibgeschützter Kalender ergibt isReadOnly; fixer Kalender steht in fixedCalendarIDs")
    func readOnlyAndFixed() async throws {
        let world = await WP0005World()
        let lecture = await world.event("Vorlesung", calendar: "kal-ro")
        let own = await world.event("Lerngruppe", calendar: "kal-a")
        let shared = await world.reminder("Geteilte Aufgabe", list: "liste-ro")
        let task = await world.reminder("Übung 3", list: "liste-a")
        try await world.put([CalendarSetting(id: world.ids.next(), calendarID: "kal-ro", isFixed: true)])

        let snapshot = try await world.engine.refresh()

        #expect(snapshot.wp0005Item(.apple(lecture.key))?.isReadOnly == true)
        #expect(snapshot.wp0005Item(.apple(own.key))?.isReadOnly == false)
        #expect(snapshot.wp0005Item(.apple(shared.key))?.isReadOnly == true)
        #expect(snapshot.wp0005Item(.apple(task.key))?.isReadOnly == false)
        #expect(snapshot.fixedCalendarIDs == ["kal-ro"])
    }

    // MARK: 2 Fehlender Zugriff

    @Test("Fehlender Zugriff auf Erinnerungen: kein Fehler, access und issues nennen es, Termine bleiben sichtbar")
    func missingReminderAccess() async throws {
        let world = await WP0005World()
        let event = await world.event("Lerngruppe")
        _ = await world.reminder("Übung 3")
        await world.apple.setAccess(.denied, for: .reminder)

        let snapshot = try await world.engine.refresh()

        #expect(snapshot.access[.reminder] == .denied)
        #expect(snapshot.access[.event] == .fullAccess)
        #expect(snapshot.wp0005HasIssue(.accessMissing(.reminder)))
        #expect(!snapshot.wp0005HasIssue(.accessMissing(.event)))
        #expect(snapshot.items.allSatisfy { $0.entity == .event })
        #expect(snapshot.wp0005Item(.apple(event.key)) != nil)
        #expect(!snapshot.wp0005LoadFailed)
    }

    @Test("Ohne jeden Zugriff: leerer Bestand, beide Arten in issues, kein Fehler")
    func missingAllAccess() async throws {
        let world = await WP0005World()
        _ = await world.event("Lerngruppe")
        _ = await world.reminder("Übung 3")
        await world.apple.setAccess(.notDetermined, for: .event)
        await world.apple.setAccess(.writeOnly, for: .reminder)

        let snapshot = try await world.engine.refresh()

        #expect(snapshot.items.isEmpty)
        #expect(snapshot.access[.event] == .notDetermined)
        #expect(snapshot.access[.reminder] == .writeOnly)
        #expect(snapshot.wp0005HasIssue(.accessMissing(.event)))
        #expect(snapshot.wp0005HasIssue(.accessMissing(.reminder)))
    }

    @Test("requestAccess reicht an den Port durch und lädt neu: nach Gewährung sind die Einträge da")
    func requestAccessReloads() async throws {
        let world = await WP0005World()
        let reminder = await world.reminder("Übung 3")
        await world.apple.setAccess(.notDetermined, for: .reminder)
        await world.apple.setAccessAfterRequest(.fullAccess, for: .reminder)
        let before = try await world.engine.refresh()
        #expect(before.wp0005Item(.apple(reminder.key)) == nil)

        let state = try await world.engine.requestAccess(.reminder)

        #expect(state == .fullAccess)
        let after = await world.engine.snapshot()
        #expect(after.access[.reminder] == .fullAccess)
        #expect(after.wp0005Item(.apple(reminder.key)) != nil)
        #expect(!after.wp0005HasIssue(.accessMissing(.reminder)))
    }

    @Test("requestAccess ohne Gewährung: Zustand des Ports, Einträge fehlen weiterhin")
    func requestAccessDenied() async throws {
        let world = await WP0005World()
        _ = await world.event("Lerngruppe")
        await world.apple.setAccess(.notDetermined, for: .event)
        await world.apple.setAccessAfterRequest(.denied, for: .event)

        let state = try await world.engine.requestAccess(.event)

        #expect(state == .denied)
        let snapshot = await world.engine.snapshot()
        #expect(snapshot.access[.event] == .denied)
        #expect(snapshot.items.isEmpty)
        #expect(snapshot.wp0005HasIssue(.accessMissing(.event)))
    }

    @Test("Fehlender Zugriff bei vorhandenem Datensatz: unavailable statt gelöscht, kein Verlauf, Daten bleiben")
    func missingAccessKeepsRecords() async throws {
        let world = await WP0005World()
        let reminder = await world.reminder("Übung 3")
        let record = try await world.link(reminder.key, title: "Übung 3")
        let area = try await world.area("Studium")
        try await world.assign(record, to: area)
        _ = try await world.engine.refresh()
        let dataBefore = try await world.maatData()
        let detectedAt = world.clock.now()

        await world.apple.setAccess(.denied, for: .reminder)
        let snapshot = try await world.engine.refresh()

        #expect(snapshot.wp0005History(.record(record.id)) == nil)
        #expect(try await world.maatData() == dataBefore)
        let stored = try #require(try await world.stored(record.id))
        if case .deleted = stored.state {
            Issue.record("Fehlender Zugriff darf keinen Datensatz als gelöscht markieren")
        }
        let storedUnavailable = stored.state == .unavailable(since: detectedAt)
        let observedUnavailable = snapshot.wp0005Item(.record(record.id))?.linkState == .unavailable(since: detectedAt)
        #expect(storedUnavailable || observedUnavailable)
        #expect(stored.state == .linked || storedUnavailable)

        await world.apple.setAccess(.fullAccess, for: .reminder)
        let restored = try await world.engine.refresh()
        let item = try #require(restored.wp0005Item(.record(record.id)))
        #expect(item.linkState == .linked)
        #expect(item.areaIDs == [area.id])
        #expect(try await world.stored(record.id)?.state == .linked)
    }

    // MARK: 19 Fenster

    @Test("Vorgabefenster: 14 Tage zurück bis 42 Tage voraus")
    func defaultWindow() async throws {
        let world = await WP0005World()
        let now = WP0005Time.now
        let inPast = await world.event("Rückblick", start: WP0005Time.adding(days: -13, to: now))
        let inFuture = await world.event("Ausblick", start: WP0005Time.adding(days: 41, to: now))
        let tooOld = await world.event("Zu alt", start: WP0005Time.adding(days: -16, to: now))
        let tooFar = await world.event("Zu weit", start: WP0005Time.adding(days: 44, to: now))

        let snapshot = try await world.engine.refresh()

        #expect(snapshot.wp0005Item(.apple(inPast.key)) != nil)
        #expect(snapshot.wp0005Item(.apple(inFuture.key)) != nil)
        #expect(snapshot.wp0005Item(.apple(tooOld.key)) == nil)
        #expect(snapshot.wp0005Item(.apple(tooFar.key)) == nil)
        #expect(snapshot.window.start <= WP0005Time.adding(days: -13, to: now))
        #expect(snapshot.window.end >= WP0005Time.adding(days: 41, to: now))
        #expect(snapshot.window.start > WP0005Time.adding(days: -16, to: now))
        #expect(snapshot.window.end < WP0005Time.adding(days: 44, to: now))
    }

    @Test("setWindow nach vorn erweitert auf die umfassende Spanne; heute bleibt geladen")
    func setWindowForward() async throws {
        let world = await WP0005World()
        let now = WP0005Time.now
        let today = await world.event("Heute", start: WP0005Time.adding(days: 0, to: now))
        let between = await world.event("Dazwischen", start: WP0005Time.adding(days: 50, to: now))
        let requested = await world.event("Angefragt", start: WP0005Time.adding(days: 63, to: now))
        let beyond = await world.event("Dahinter", start: WP0005Time.adding(days: 71, to: now))
        let interval = DateInterval(start: WP0005Time.adding(days: 60, to: now), end: WP0005Time.adding(days: 67, to: now))

        let snapshot = try await world.engine.setWindow(interval)

        #expect(snapshot.wp0005Item(.apple(today.key)) != nil)
        #expect(snapshot.wp0005Item(.apple(between.key)) != nil)
        #expect(snapshot.wp0005Item(.apple(requested.key)) != nil)
        #expect(snapshot.wp0005Item(.apple(beyond.key)) == nil)
        #expect(snapshot.window.start <= WP0005Time.adding(days: -13, to: now))
        #expect(snapshot.window.end >= interval.end)
    }

    @Test("setWindow nach hinten erweitert auf die umfassende Spanne; die Vorgabe bleibt geladen")
    func setWindowBackward() async throws {
        let world = await WP0005World()
        let now = WP0005Time.now
        let past = await world.event("Früher", start: WP0005Time.adding(days: -57, to: now))
        let between = await world.event("Dazwischen", start: WP0005Time.adding(days: -30, to: now))
        let future = await world.event("Ausblick", start: WP0005Time.adding(days: 41, to: now))
        let interval = DateInterval(start: WP0005Time.adding(days: -60, to: now), end: WP0005Time.adding(days: -53, to: now))

        let snapshot = try await world.engine.setWindow(interval)

        #expect(snapshot.wp0005Item(.apple(past.key)) != nil)
        #expect(snapshot.wp0005Item(.apple(between.key)) != nil)
        #expect(snapshot.wp0005Item(.apple(future.key)) != nil)
        #expect(snapshot.window.start <= interval.start)
        #expect(snapshot.window.end >= WP0005Time.adding(days: 41, to: now))
    }

    @Test("Erinnerungen: alle offenen und die in den letzten 30 Tagen erledigten; ältere erledigte ohne Datensatz fehlen")
    func reminderScope() async throws {
        let world = await WP0005World()
        let now = WP0005Time.now
        let undated = await world.reminder("Ohne Datum")
        let farAhead = await world.reminder("Weit voraus",
                                            due: DueDate(date: WP0005Time.startOfDay(2027, 6, 25), hasTime: false))
        let recent = await world.reminder("Kürzlich erledigt")
        await world.complete(recent.key, at: WP0005Time.adding(days: -10, to: now))
        let old = await world.reminder("Lange erledigt")
        await world.complete(old.key, at: WP0005Time.adding(days: -40, to: now))

        let snapshot = try await world.engine.refresh()

        #expect(snapshot.wp0005Item(.apple(undated.key)) != nil)
        #expect(snapshot.wp0005Item(.apple(farAhead.key)) != nil)
        let recentItem = try #require(snapshot.wp0005Item(.apple(recent.key)))
        #expect(recentItem.reminder?.isCompleted == true)
        #expect(recentItem.kanban == .done)
        #expect(snapshot.wp0005Item(.apple(old.key)) == nil)
    }

    // MARK: 25 Lesefehler

    @Test("Lesefehler bei Erinnerungen: .loadFailed, zuletzt bekannte Einträge bleiben, nichts gilt als gelöscht")
    func reminderReadFailureKeepsLastKnown() async throws {
        let world = await WP0005World(wrapApple: { WP0005FlakyApple($0) })
        let flaky = try #require(world.port as? WP0005FlakyApple)
        let linked = await world.reminder("Übung 3")
        let plain = await world.reminder("Lerngruppe vorbereiten")
        let event = await world.event("Vorlesung")
        let record = try await world.link(linked.key, title: "Übung 3")
        let before = try await world.engine.refresh()
        #expect(!before.wp0005LoadFailed)
        let reminderIDsBefore = Set(before.items.filter { $0.entity == .reminder }.map(\.id))
        #expect(reminderIDsBefore == [.record(record.id), .apple(plain.key)])
        let dataBefore = try await world.maatData()

        await flaky.setFailures(events: false, reminders: true)
        world.clock.advance(60)
        let snapshot = try await world.engine.refresh()

        #expect(snapshot.wp0005LoadFailed)
        #expect(Set(snapshot.items.filter { $0.entity == .reminder }.map(\.id)) == reminderIDsBefore)
        #expect(snapshot.wp0005Item(.apple(plain.key))?.title == "Lerngruppe vorbereiten")
        #expect(snapshot.wp0005Item(.apple(event.key)) != nil)
        #expect(snapshot.history.isEmpty)
        #expect(try await world.maatData() == dataBefore)
        let stored = try #require(try await world.stored(record.id))
        if case .deleted = stored.state {
            Issue.record("Ein Lesefehler darf keinen Datensatz als gelöscht markieren")
        }

        await flaky.setFailures(events: false, reminders: false)
        let recovered = try await world.engine.refresh()
        #expect(!recovered.wp0005LoadFailed)
        #expect(recovered.wp0005Item(.record(record.id))?.linkState == .linked)
    }

    @Test("Lesefehler bei Terminen: .loadFailed, zuletzt bekannte Termine bleiben, refresh wirft nicht")
    func eventReadFailureKeepsLastKnown() async throws {
        let world = await WP0005World(wrapApple: { WP0005FlakyApple($0) })
        let flaky = try #require(world.port as? WP0005FlakyApple)
        let event = await world.event("Vorlesung")
        let block = await world.event("Lernblock", start: WP0005Time.date(2026, 12, 8, 14))
        let record = try await world.link(block.key, title: "Lernblock", isWorkBlock: true)
        let reminder = await world.reminder("Übung 3")
        _ = try await world.engine.refresh()

        await flaky.setFailures(events: true, reminders: false)
        let snapshot = try await world.engine.refresh()

        #expect(snapshot.wp0005LoadFailed)
        #expect(snapshot.wp0005Item(.apple(event.key))?.title == "Vorlesung")
        #expect(snapshot.wp0005Item(.record(record.id)) != nil)
        #expect(snapshot.wp0005Item(.apple(reminder.key)) != nil)
        #expect(snapshot.history.isEmpty)
        let stored = try #require(try await world.stored(record.id))
        if case .deleted = stored.state {
            Issue.record("Ein Lesefehler darf keinen Datensatz als gelöscht markieren")
        }
    }

    @Test("refresh wirft bei Fehlern des Speichers")
    func storeFailureThrows() async throws {
        let world = await WP0005World(wrapStore: { WP0005FlakyStore($0) })
        let flaky = try #require(world.storePort as? WP0005FlakyStore)
        _ = await world.reminder("Übung 3")
        _ = try await world.engine.refresh()

        await flaky.setFailReads(true)
        await #expect(throws: (any Error).self) {
            _ = try await world.engine.refresh()
        }

        await flaky.setFailReads(false)
        let snapshot = try await world.engine.refresh()
        #expect(snapshot.items.count == 1)
    }
}
