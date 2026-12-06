import Foundation
import Testing
import MaatCore
import MaatApple

/// v1/WP_0003, Verhalten 4–7, 15, 16, 20: Lesen und Abbildung.
@Suite("WP_0003 Lesen")
struct WP0003ReadTests {
    private static let weekly = RecurrenceRule(frequency: .weekly, interval: 1, weekdays: [2, 4], endDate: wp0003Date("2026-12-31T00:00:00Z"), occurrenceCount: nil)

    // MARK: 4

    @Test("Kalender und Standardkalender werden unverändert durchgereicht")
    func calendarsPassThrough() async throws {
        let bridge = WP0003World.bridge()
        let adapter = WP0003World.adapter(bridge)

        #expect(try await adapter.calendars(for: .event) == WP0003World.eventCalendars)
        #expect(try await adapter.calendars(for: .reminder) == WP0003World.reminderLists)
        #expect(try await adapter.defaultCalendarID(for: .event) == "cal-w")
        #expect(try await adapter.defaultCalendarID(for: .reminder) == "list-w")

        bridge.setDefaultCalendarID(nil, for: .event)
        #expect(try await adapter.defaultCalendarID(for: .event) == nil)
    }

    // MARK: 5

    @Test("Termine: alle Felder abgebildet, occurrenceDate nur bei Serie oder abgelöster Instanz, fehlender Titel leer")
    func eventMapping() async throws {
        let bridge = WP0003World.bridge()
        let single = WP0003World.rawEvent(
            "evt-single", externalID: "ext-single", calendarID: "cal-w", sourceID: "src-1", title: "Einzeln",
            start: wp0003Date("2026-05-04T08:00:00Z"), end: wp0003Date("2026-05-04T09:30:00Z"), isAllDay: false,
            location: "Raum 1", notes: "Notiz 1", recurrence: nil, occurrenceDate: wp0003Date("2026-05-04T08:00:00Z"),
            isDetached: false, hasAlarms: true, lastModified: wp0003Date("2026-05-01T10:00:00Z")
        )
        let series = WP0003World.rawEvent(
            "evt-series", externalID: "ext-series", calendarID: "cal-w2", sourceID: "src-2", title: "Serie",
            start: wp0003Date("2026-05-06T12:00:00Z"), end: wp0003Date("2026-05-06T13:00:00Z"), isAllDay: false,
            location: nil, notes: nil, recurrence: Self.weekly, occurrenceDate: wp0003Date("2026-05-06T12:00:00Z"),
            isDetached: false, hasAlarms: false, lastModified: nil
        )
        let detached = WP0003World.rawEvent(
            "evt-detached", externalID: "ext-detached", calendarID: "cal-w", sourceID: "src-1", title: nil,
            start: wp0003Date("2026-05-07T15:00:00Z"), end: wp0003Date("2026-05-07T16:00:00Z"), isAllDay: false,
            location: nil, notes: "Verschoben", recurrence: nil, occurrenceDate: wp0003Date("2026-05-07T12:00:00Z"),
            isDetached: true, hasAlarms: false, lastModified: nil
        )
        let allDay = WP0003World.rawEvent(
            "evt-allday", externalID: nil, calendarID: "cal-ro", sourceID: "src-2", title: nil,
            start: wp0003Date("2026-05-08T22:00:00Z"), end: wp0003Date("2026-05-09T22:00:00Z"), isAllDay: true,
            location: nil, notes: nil, recurrence: nil, occurrenceDate: nil,
            isDetached: false, hasAlarms: false, lastModified: nil
        )
        bridge.addEvents([single, series, detached, allDay])
        let adapter = WP0003World.adapter(bridge)
        let week = DateInterval(start: wp0003Date("2026-05-03T22:00:00Z"), end: wp0003Date("2026-05-10T22:00:00Z"))

        let result = try await adapter.events(in: week, calendarIDs: nil)

        let expected: [MaatCore.AppleEvent] = [
            MaatCore.AppleEvent(
                key: AppleItemKey(entity: .event, localID: "evt-single", externalID: "ext-single", calendarID: "cal-w", sourceID: "src-1", occurrenceDate: nil),
                title: "Einzeln", start: single.start, end: single.end, isAllDay: false, location: "Raum 1", notes: "Notiz 1",
                recurrence: nil, isDetached: false, hasAlarms: true, lastModified: wp0003Date("2026-05-01T10:00:00Z")
            ),
            MaatCore.AppleEvent(
                key: AppleItemKey(entity: .event, localID: "evt-series", externalID: "ext-series", calendarID: "cal-w2", sourceID: "src-2", occurrenceDate: wp0003Date("2026-05-06T12:00:00Z")),
                title: "Serie", start: series.start, end: series.end, isAllDay: false, location: nil, notes: nil,
                recurrence: Self.weekly, isDetached: false, hasAlarms: false, lastModified: nil
            ),
            MaatCore.AppleEvent(
                key: AppleItemKey(entity: .event, localID: "evt-detached", externalID: "ext-detached", calendarID: "cal-w", sourceID: "src-1", occurrenceDate: wp0003Date("2026-05-07T12:00:00Z")),
                title: "", start: detached.start, end: detached.end, isAllDay: false, location: nil, notes: "Verschoben",
                recurrence: nil, isDetached: true, hasAlarms: false, lastModified: nil
            ),
            MaatCore.AppleEvent(
                key: AppleItemKey(entity: .event, localID: "evt-allday", externalID: nil, calendarID: "cal-ro", sourceID: "src-2", occurrenceDate: nil),
                title: "", start: allDay.start, end: allDay.end, isAllDay: true, location: nil, notes: nil,
                recurrence: nil, isDetached: false, hasAlarms: false, lastModified: nil
            ),
        ]
        #expect(result.count == expected.count)
        #expect(Set(result) == Set(expected))
    }

    @Test("Termine: Kalenderfilter und Zeitraum bis vier Jahre gehen in einer Abfrage an die Brücke")
    func eventQueryWithinFourYears() async throws {
        let bridge = WP0003World.bridge()
        let adapter = WP0003World.adapter(bridge)
        let week = DateInterval(start: wp0003Date("2026-05-03T22:00:00Z"), end: wp0003Date("2026-05-10T22:00:00Z"))

        _ = try await adapter.events(in: week, calendarIDs: ["cal-w", "cal-w2"])
        _ = try await adapter.events(in: week, calendarIDs: nil)

        let queries = bridge.eventQueries
        try #require(queries.count == 2)
        #expect(queries[0].from == week.start)
        #expect(queries[0].to == week.end)
        #expect(queries[0].calendarIDs.map { Set($0) } == Set(["cal-w", "cal-w2"]))
        #expect(queries[1].from == week.start)
        #expect(queries[1].to == week.end)
        #expect(queries[1].calendarIDs == nil)
    }

    // MARK: 6

    @Test("Zeitraum von fünf Jahren: mehrere Abfragen von höchstens vier Jahren, lückenlos, ohne Doppel")
    func fiveYearRangeIsSplit() async throws {
        let bridge = WP0003World.bridge()
        let calendar = wp0003Calendar("Europe/Zurich")
        let interval = DateInterval(start: wp0003Date("2023-12-31T23:00:00Z"), end: wp0003Date("2028-12-31T23:00:00Z"))
        let spanning = WP0003World.rawEvent(
            "evt-long", title: "Langer Block", start: interval.start, end: interval.end, isAllDay: true
        )
        let early = WP0003World.rawEvent(
            "evt-early", start: wp0003Date("2024-01-02T08:00:00Z"), end: wp0003Date("2024-01-02T09:00:00Z")
        )
        let late = WP0003World.rawEvent(
            "evt-late", start: wp0003Date("2028-12-30T08:00:00Z"), end: wp0003Date("2028-12-30T09:00:00Z")
        )
        let rule = RecurrenceRule(frequency: .yearly, interval: 1)
        let occurrenceA = WP0003World.rawEvent(
            "evt-yearly", start: wp0003Date("2025-03-03T08:00:00Z"), end: wp0003Date("2025-03-03T09:00:00Z"),
            recurrence: rule, occurrenceDate: wp0003Date("2025-03-03T08:00:00Z")
        )
        let occurrenceB = WP0003World.rawEvent(
            "evt-yearly", start: wp0003Date("2027-03-03T08:00:00Z"), end: wp0003Date("2027-03-03T09:00:00Z"),
            recurrence: rule, occurrenceDate: wp0003Date("2027-03-03T08:00:00Z")
        )
        bridge.addEvents([spanning, early, late, occurrenceA, occurrenceB])
        let adapter = WP0003World.adapter(bridge, calendar: calendar)

        let result = try await adapter.events(in: interval, calendarIDs: ["cal-w"])

        let queries = bridge.eventQueries.sorted { $0.from < $1.from }
        #expect(queries.count >= 2)
        for query in queries {
            let calendarLimit = calendar.date(byAdding: .year, value: 4, to: query.from) ?? query.from
            let limit = max(calendarLimit, query.from.addingTimeInterval(1_461 * 86_400))
            #expect(query.to <= limit, "Abschnitt länger als vier Jahre: \(query.from) – \(query.to)")
            #expect(query.calendarIDs.map { Set($0) } == Set(["cal-w"]))
        }
        if let first = queries.first, let last = queries.last {
            #expect(first.from <= interval.start)
            #expect(last.to >= interval.end)
        }
        for (previous, next) in zip(queries, queries.dropFirst()) {
            #expect(next.from <= previous.to, "Lücke zwischen \(previous.to) und \(next.from)")
        }

        #expect(result.count == 5, "Ergebnis enthält Doppel oder Lücken: \(result.map(\.key.localID))")
        #expect(result.filter { $0.key.localID == "evt-long" }.count == 1)
        let yearly = result.filter { $0.key.localID == "evt-yearly" }.compactMap(\.key.occurrenceDate)
        #expect(Set(yearly) == Set([wp0003Date("2025-03-03T08:00:00Z"), wp0003Date("2027-03-03T08:00:00Z")]))
        #expect(Set(result.map(\.key.localID)) == Set(["evt-long", "evt-early", "evt-late", "evt-yearly"]))
    }

    // MARK: 7

    @Test("Erinnerungen: Listen, offen und erledigt ab Datum werden übersetzt")
    func reminderQueryTranslation() async throws {
        let bridge = WP0003World.bridge()
        let adapter = WP0003World.adapter(bridge)
        let since = wp0003Date("2026-11-01T00:00:00Z")

        _ = try await adapter.reminders(ReminderQuery(calendarIDs: ["list-w", "list-w2"], includeIncomplete: true, completedSince: since))
        _ = try await adapter.reminders(ReminderQuery(calendarIDs: nil, includeIncomplete: true, completedSince: nil))
        _ = try await adapter.reminders(ReminderQuery(calendarIDs: ["list-w2"], includeIncomplete: false, completedSince: since))

        let fetches = bridge.reminderFetches
        try #require(fetches.count == 3)
        #expect(fetches[0].calendarIDs.map { Set($0) } == Set(["list-w", "list-w2"]))
        #expect(fetches[0].includeIncomplete == true)
        #expect(fetches[0].completedFrom == since)
        #expect(fetches[1].calendarIDs == nil)
        #expect(fetches[1].includeIncomplete == true)
        #expect(fetches[1].completedFrom == nil)
        #expect(fetches[2].calendarIDs.map { Set($0) } == Set(["list-w2"]))
        #expect(fetches[2].includeIncomplete == false)
        #expect(fetches[2].completedFrom == since)
    }

    @Test("Erinnerungen: alle Felder abgebildet, fehlender Titel leer, kein occurrenceDate")
    func reminderMapping() async throws {
        let bridge = WP0003World.bridge()
        let rule = RecurrenceRule(frequency: .monthly, interval: 2, weekdays: nil, endDate: nil, occurrenceCount: 6)
        let open = WP0003World.rawReminder(
            "rem-open", externalID: "ext-open", calendarID: "list-w", sourceID: "src-1", title: "Offen",
            dueComponents: DateComponents(year: 2026, month: 11, day: 20), priority: 5,
            isCompleted: false, completionDate: nil, notes: "Notiz", recurrence: rule,
            hasAlarms: true, creationDate: wp0003Date("2026-10-01T07:00:00Z"), lastModified: wp0003Date("2026-10-02T07:00:00Z")
        )
        let done = WP0003World.rawReminder(
            "rem-done", externalID: nil, calendarID: "list-w2", sourceID: "src-2", title: nil,
            dueComponents: nil, priority: 0, isCompleted: true, completionDate: wp0003Date("2026-11-15T09:00:00Z"),
            notes: nil, recurrence: nil, hasAlarms: false, creationDate: nil, lastModified: nil
        )
        bridge.addReminders([open, done])
        let adapter = WP0003World.adapter(bridge, calendar: wp0003Calendar("Europe/Zurich"))

        let result = try await adapter.reminders(
            ReminderQuery(calendarIDs: nil, includeIncomplete: true, completedSince: wp0003Date("2026-11-01T00:00:00Z"))
        )

        let expected: [AppleReminder] = [
            AppleReminder(
                key: AppleItemKey(entity: .reminder, localID: "rem-open", externalID: "ext-open", calendarID: "list-w", sourceID: "src-1", occurrenceDate: nil),
                title: "Offen", due: DueDate(date: wp0003Date("2026-11-19T23:00:00Z"), hasTime: false), priority: 5,
                isCompleted: false, completionDate: nil, notes: "Notiz", recurrence: rule, hasAlarms: true,
                creationDate: wp0003Date("2026-10-01T07:00:00Z"), lastModified: wp0003Date("2026-10-02T07:00:00Z")
            ),
            AppleReminder(
                key: AppleItemKey(entity: .reminder, localID: "rem-done", externalID: nil, calendarID: "list-w2", sourceID: "src-2", occurrenceDate: nil),
                title: "", due: nil, priority: 0, isCompleted: true, completionDate: wp0003Date("2026-11-15T09:00:00Z"),
                notes: nil, recurrence: nil, hasAlarms: false, creationDate: nil, lastModified: nil
            ),
        ]
        #expect(result.count == expected.count)
        #expect(Set(result) == Set(expected))
    }

    // MARK: 15

    @Test("event(for:): gefunden ergibt den Wert, nicht gefunden nil")
    func eventLookup() async throws {
        let bridge = WP0003World.bridge()
        let occurrence = wp0003Date("2026-05-13T12:00:00Z")
        let raw = WP0003World.rawEvent(
            "evt-series", externalID: "ext-series", calendarID: "cal-w2", sourceID: "src-2", title: "Serie",
            start: occurrence, end: occurrence.addingTimeInterval(3_600),
            recurrence: Self.weekly, occurrenceDate: occurrence
        )
        bridge.addEvents([raw])
        let adapter = WP0003World.adapter(bridge)
        let key = WP0003World.eventKey("evt-series", externalID: "ext-series", calendarID: "cal-w2", sourceID: "src-2", occurrenceDate: occurrence)

        let found = try await adapter.event(for: key)

        #expect(found == MaatCore.AppleEvent(
            key: key, title: "Serie", start: occurrence, end: occurrence.addingTimeInterval(3_600), isAllDay: false,
            location: nil, notes: nil, recurrence: Self.weekly, isDetached: false, hasAlarms: false, lastModified: nil
        ))
        let lookup = try #require(bridge.eventLookups.first)
        #expect(lookup.itemID == "evt-series")
        #expect(lookup.occurrenceDate == occurrence)

        let missing = try await adapter.event(for: WP0003World.eventKey("evt-missing"))
        #expect(missing == nil)
    }

    @Test("reminder(for:): gefunden ergibt den Wert, nicht gefunden nil")
    func reminderLookup() async throws {
        let bridge = WP0003World.bridge()
        bridge.addReminders([WP0003World.rawReminder("rem-1", externalID: "ext-r1", title: "Aufgabe", priority: 1)])
        let adapter = WP0003World.adapter(bridge)
        let key = WP0003World.reminderKey("rem-1", externalID: "ext-r1")

        let found = try await adapter.reminder(for: key)

        #expect(found == AppleReminder(
            key: key, title: "Aufgabe", due: nil, priority: 1, isCompleted: false, completionDate: nil,
            notes: nil, recurrence: nil, hasAlarms: false, creationDate: nil, lastModified: nil
        ))
        #expect(bridge.reminderLookups.first == "rem-1")

        let missing = try await adapter.reminder(for: WP0003World.reminderKey("rem-missing"))
        #expect(missing == nil)
    }

    // MARK: 16

    @Test("keys(withExternalID:): zwei Termin-Treffer in verschiedenen Kalendern ergeben zwei Schlüssel")
    func eventKeysForExternalID() async throws {
        let bridge = WP0003World.bridge()
        bridge.addEvents([
            WP0003World.rawEvent("evt-a", externalID: "ext-shared", calendarID: "cal-w", sourceID: "src-1"),
            WP0003World.rawEvent("evt-b", externalID: "ext-shared", calendarID: "cal-w2", sourceID: "src-2"),
        ])
        bridge.setItemIDs(["evt-a", "evt-b"], externalID: "ext-shared", entity: .event)
        let adapter = WP0003World.adapter(bridge)

        let keys = try await adapter.keys(withExternalID: "ext-shared", entity: .event)

        #expect(keys.count == 2)
        #expect(Set(keys) == Set([
            AppleItemKey(entity: .event, localID: "evt-a", externalID: "ext-shared", calendarID: "cal-w", sourceID: "src-1", occurrenceDate: nil),
            AppleItemKey(entity: .event, localID: "evt-b", externalID: "ext-shared", calendarID: "cal-w2", sourceID: "src-2", occurrenceDate: nil),
        ]))
        let asked = bridge.calls.compactMap { call -> String? in
            if case let .itemIDs(externalID, entity) = call, entity == .event { return externalID }
            return nil
        }
        #expect(asked == ["ext-shared"])
    }

    @Test("keys(withExternalID:): zwei Erinnerungs-Treffer in verschiedenen Listen ergeben zwei Schlüssel")
    func reminderKeysForExternalID() async throws {
        let bridge = WP0003World.bridge()
        bridge.addReminders([
            WP0003World.rawReminder("rem-a", externalID: "ext-shared", calendarID: "list-w", sourceID: "src-1"),
            WP0003World.rawReminder("rem-b", externalID: "ext-shared", calendarID: "list-w2", sourceID: "src-2"),
        ])
        bridge.setItemIDs(["rem-a", "rem-b"], externalID: "ext-shared", entity: .reminder)
        let adapter = WP0003World.adapter(bridge)

        let keys = try await adapter.keys(withExternalID: "ext-shared", entity: .reminder)

        #expect(keys.count == 2)
        #expect(Set(keys) == Set([
            AppleItemKey(entity: .reminder, localID: "rem-a", externalID: "ext-shared", calendarID: "list-w", sourceID: "src-1", occurrenceDate: nil),
            AppleItemKey(entity: .reminder, localID: "rem-b", externalID: "ext-shared", calendarID: "list-w2", sourceID: "src-2", occurrenceDate: nil),
        ]))
        let asked = bridge.calls.compactMap { call -> String? in
            if case let .itemIDs(externalID, entity) = call, entity == .reminder { return externalID }
            return nil
        }
        #expect(asked == ["ext-shared"])
    }

    // MARK: 20

    @Test("Priorität ausserhalb 0…9 wird begrenzt", arguments: [(-3, 0), (0, 0), (5, 5), (9, 9), (12, 9)])
    func priorityIsClamped(_ raw: Int, _ expected: Int) async throws {
        let bridge = WP0003World.bridge()
        bridge.addReminders([WP0003World.rawReminder("rem-p", priority: raw)])
        let adapter = WP0003World.adapter(bridge)

        let reminder = try await adapter.reminder(for: WP0003World.reminderKey("rem-p"))

        #expect(reminder?.priority == expected)
    }
}
