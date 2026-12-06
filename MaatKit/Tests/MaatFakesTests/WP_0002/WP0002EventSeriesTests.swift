import Foundation
import Testing
import MaatCore
import MaatFakes

/// Zu testendes Verhalten 7 und 8: Terminserien, einzelne Instanz, «diese und folgende», Löschen mit Reichweite.
@Suite("WP_0002 InMemoryAppleData: Terminserien", .timeLimit(.minutes(1)))
struct WP0002EventSeriesTests {

    private static func rule(
        _ frequency: RecurrenceRule.Frequency, interval: Int = 1, weekdays: [Int]? = nil,
        endDate: Date? = nil, count: Int? = nil
    ) -> RecurrenceRule {
        RecurrenceRule(frequency: frequency, interval: interval, weekdays: weekdays, endDate: endDate, occurrenceCount: count)
    }

    /// Legt eine Serie an und liefert die Vorkommen im Zeitraum, nach Beginn sortiert.
    private static func occurrences(
        of rule: RecurrenceRule, start: Date, window: DateInterval, minutes: Int = 60
    ) async throws -> (master: MaatCore.AppleEvent, items: [MaatCore.AppleEvent]) {
        let (apple, _) = await WP0002Fixture.world()
        let master = try await apple.createEvent(
            WP0002Fixture.eventDraft("Vorlesung", start: start, minutes: minutes, recurrence: rule))
        let items = try await apple.events(in: window, calendarIDs: nil).sorted { $0.start < $1.start }
        return (master, items)
    }

    /// Jedes Vorkommen trägt die Kennungen des Stamms und `occurrenceDate` = ursprünglicher Beginn.
    private static func expectOccurrences(
        _ items: [MaatCore.AppleEvent], of master: MaatCore.AppleEvent, at starts: [Date], minutes: Int = 60,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        #expect(items.map(\.start) == starts, sourceLocation: sourceLocation)
        #expect(items.map(\.key.occurrenceDate) == starts.map { Optional($0) }, sourceLocation: sourceLocation)
        for item in items {
            #expect(item.key.localID == master.key.localID, sourceLocation: sourceLocation)
            #expect(item.key.externalID == master.key.externalID, sourceLocation: sourceLocation)
            #expect(item.key.calendarID == master.key.calendarID, sourceLocation: sourceLocation)
            #expect(item.end == item.start.addingTimeInterval(Double(minutes) * 60), sourceLocation: sourceLocation)
            #expect(item.title == master.title, sourceLocation: sourceLocation)
            #expect(item.isDetached == false, sourceLocation: sourceLocation)
        }
    }

    // MARK: 7 Vorkommen im Zeitraum

    @Test("Täglich: ein Eintrag je Tag im Zeitraum")
    func daily() async throws {
        let start = WP0002Time.monday
        let (master, items) = try await Self.occurrences(of: Self.rule(.daily), start: start,
                                                         window: WP0002Time.days(from: start, count: 5))
        Self.expectOccurrences(items, of: master, at: (0..<5).map { WP0002Time.adding(days: $0, to: start) })
    }

    @Test("Täglich, Zeitraum mitten in der Serie: nur die Vorkommen im Zeitraum")
    func dailyWindowInsideSeries() async throws {
        let start = WP0002Time.monday
        let window = WP0002Time.days(from: WP0002Time.adding(days: 3, to: start), count: 3)
        let (master, items) = try await Self.occurrences(of: Self.rule(.daily), start: start, window: window)
        Self.expectOccurrences(items, of: master, at: (3..<6).map { WP0002Time.adding(days: $0, to: start) })
    }

    @Test("Wöchentlich mit Wochentagen Montag und Mittwoch")
    func weeklyWithWeekdays() async throws {
        let start = WP0002Time.monday   // 7. Dezember 2026
        let (master, items) = try await Self.occurrences(of: Self.rule(.weekly, weekdays: [2, 4]), start: start,
                                                         window: WP0002Time.days(from: start, count: 14))
        Self.expectOccurrences(items, of: master, at: [0, 2, 7, 9].map { WP0002Time.adding(days: $0, to: start) })
    }

    @Test("Wöchentlich ohne Wochentage: Wochentag des Beginns")
    func weeklyFromStartDate() async throws {
        let start = WP0002Time.monday
        let (master, items) = try await Self.occurrences(of: Self.rule(.weekly), start: start,
                                                         window: WP0002Time.days(from: start, count: 21))
        Self.expectOccurrences(items, of: master, at: [0, 7, 14].map { WP0002Time.adding(days: $0, to: start) })
    }

    @Test("Monatlich am selben Tag des Monats")
    func monthly() async throws {
        let start = WP0002Time.date(2027, 1, 15, 9)
        let window = DateInterval(start: WP0002Time.date(2027, 1, 1), end: WP0002Time.date(2027, 5, 1))
        let (master, items) = try await Self.occurrences(of: Self.rule(.monthly), start: start, window: window)
        Self.expectOccurrences(items, of: master, at: (0..<4).map { WP0002Time.adding(months: $0, to: start) })
    }

    @Test("Jährlich am selben Datum")
    func yearly() async throws {
        let start = WP0002Time.monday
        let window = DateInterval(start: WP0002Time.date(2026, 12, 1), end: WP0002Time.date(2030, 1, 1))
        let (master, items) = try await Self.occurrences(of: Self.rule(.yearly), start: start, window: window)
        Self.expectOccurrences(items, of: master, at: (0..<4).map { WP0002Time.adding(years: $0, to: start) })
    }

    @Test("Intervall: jeden zweiten Tag")
    func dailyWithInterval() async throws {
        let start = WP0002Time.monday
        let (master, items) = try await Self.occurrences(of: Self.rule(.daily, interval: 2), start: start,
                                                         window: WP0002Time.days(from: start, count: 7))
        Self.expectOccurrences(items, of: master, at: [0, 2, 4, 6].map { WP0002Time.adding(days: $0, to: start) })
    }

    @Test("Enddatum begrenzt die Serie")
    func endDate() async throws {
        let start = WP0002Time.monday
        let end = WP0002Time.date(2026, 12, 9, 10)   // nach dem Vorkommen am Mittwoch, vor Donnerstag
        let (master, items) = try await Self.occurrences(of: Self.rule(.daily, endDate: end), start: start,
                                                         window: WP0002Time.days(from: start, count: 14))
        Self.expectOccurrences(items, of: master, at: (0..<3).map { WP0002Time.adding(days: $0, to: start) })
    }

    @Test("Anzahl begrenzt die Serie")
    func occurrenceCount() async throws {
        let start = WP0002Time.monday
        let (master, items) = try await Self.occurrences(of: Self.rule(.weekly, weekdays: [2, 4], count: 3), start: start,
                                                         window: WP0002Time.days(from: start, count: 28))
        Self.expectOccurrences(items, of: master, at: [0, 2, 7].map { WP0002Time.adding(days: $0, to: start) })
    }

    @Test("Auffinden eines Vorkommens über lokale Kennung und occurrenceDate; keys liefert das erste Vorkommen")
    func lookupOccurrence() async throws {
        let (apple, _) = await WP0002Fixture.world()
        let start = WP0002Time.monday
        let master = try await apple.createEvent(WP0002Fixture.eventDraft("Vorlesung", start: start, recurrence: Self.rule(.daily)))
        let items = try await apple.events(in: WP0002Time.days(from: start, count: 5), calendarIDs: nil)
            .sorted { $0.start < $1.start }
        let third = try #require(items.count == 5 ? items[2] : nil)

        let found = try await apple.event(for: third.key)
        #expect(found?.key.occurrenceDate == WP0002Time.adding(days: 2, to: start))
        #expect(found?.start == WP0002Time.adding(days: 2, to: start))
        #expect(found?.key.localID == master.key.localID)

        let externalID = try #require(master.key.externalID)
        let keys = try await apple.keys(withExternalID: externalID, entity: .event)
        #expect(keys.count == 1)
        #expect(keys.first?.localID == master.key.localID)
        #expect(keys.first?.occurrenceDate == start)
    }

    // MARK: 8 Einzelne Instanz und «diese und folgende»

    @Test("Nur dieses Vorkommen ändern: verschoben und abgelöst, occurrenceDate bleibt, die übrigen unverändert")
    func updateThisOccurrence() async throws {
        let (apple, _) = await WP0002Fixture.world()
        let start = WP0002Time.monday
        let window = WP0002Time.days(from: start, count: 5)
        let master = try await apple.createEvent(WP0002Fixture.eventDraft("Vorlesung", start: start, recurrence: Self.rule(.daily)))
        let before = try await apple.events(in: window, calendarIDs: nil).sorted { $0.start < $1.start }
        let wednesday = try #require(before.count == 5 ? before[2] : nil)
        let originalDate = WP0002Time.adding(days: 2, to: start)

        var patch = EventPatch()
        let moved = WP0002Time.date(2026, 12, 9, 15)
        patch.start = .set(moved)
        patch.end = .set(moved.addingTimeInterval(3_600))
        let result = try await apple.updateEvent(wednesday.key, patch: patch, span: .thisOccurrence)
        #expect(result.isDetached)
        #expect(result.key.occurrenceDate == originalDate)
        #expect(result.start == moved)
        #expect(result.end == moved.addingTimeInterval(3_600))
        #expect(result.title == "Vorlesung")

        let after = try await apple.events(in: window, calendarIDs: nil)
        #expect(after.count == 5)
        let detached = after.filter { $0.key.occurrenceDate == originalDate }
        #expect(detached.count == 1)
        #expect(detached.first?.isDetached == true)
        #expect(detached.first?.start == moved)
        for other in after where other.key.occurrenceDate != originalDate {
            #expect(other.isDetached == false)
            #expect(other.start == other.key.occurrenceDate)
            #expect(other.key.localID == master.key.localID)
            #expect(other.title == "Vorlesung")
        }
        #expect(try await apple.event(for: result.key)?.start == moved)
    }

    @Test("Diese und folgende: frühere Vorkommen unverändert, spätere mit neuen Kennungen und neuen Werten")
    func updateThisAndFuture() async throws {
        let (apple, _) = await WP0002Fixture.world()
        let start = WP0002Time.monday
        let window = WP0002Time.days(from: start, count: 5)
        let master = try await apple.createEvent(WP0002Fixture.eventDraft("Vorlesung", start: start, recurrence: Self.rule(.daily)))
        let before = try await apple.events(in: window, calendarIDs: nil).sorted { $0.start < $1.start }
        let wednesday = try #require(before.count == 5 ? before[2] : nil)

        var patch = EventPatch()
        patch.title = .set("Vorlesung neu")
        let result = try await apple.updateEvent(wednesday.key, patch: patch, span: .thisAndFuture)
        #expect(result.title == "Vorlesung neu")
        #expect(result.key.localID != master.key.localID)
        #expect(result.key.externalID != nil)
        #expect(result.key.externalID != master.key.externalID)

        let after = try await apple.events(in: window, calendarIDs: nil).sorted { $0.start < $1.start }
        #expect(after.count == 5)
        #expect(after.map(\.key.occurrenceDate) == (0..<5).map { Optional(WP0002Time.adding(days: $0, to: start)) })
        for (index, item) in after.enumerated() {
            if index < 2 {
                #expect(item.title == "Vorlesung")
                #expect(item.key.localID == master.key.localID)
                #expect(item.key.externalID == master.key.externalID)
            } else {
                #expect(item.title == "Vorlesung neu")
                #expect(item.key.localID == result.key.localID)
                #expect(item.key.externalID == result.key.externalID)
                #expect(item.key.localID != master.key.localID)
                #expect(item.key.externalID != master.key.externalID)
            }
        }
        let masters = await apple.storedEvents().filter { $0.recurrence != nil }
        #expect(masters.count == 2)
    }

    @Test("Nur dieses Vorkommen löschen: die übrigen bleiben")
    func deleteThisOccurrence() async throws {
        let (apple, _) = await WP0002Fixture.world()
        let start = WP0002Time.monday
        let window = WP0002Time.days(from: start, count: 5)
        _ = try await apple.createEvent(WP0002Fixture.eventDraft("Vorlesung", start: start, recurrence: Self.rule(.daily)))
        let before = try await apple.events(in: window, calendarIDs: nil).sorted { $0.start < $1.start }
        let wednesday = try #require(before.count == 5 ? before[2] : nil)

        try await apple.deleteEvent(wednesday.key, span: .thisOccurrence)
        let after = try await apple.events(in: window, calendarIDs: nil).sorted { $0.start < $1.start }
        #expect(after.map(\.start) == [0, 1, 3, 4].map { WP0002Time.adding(days: $0, to: start) })
    }

    @Test("Diese und folgende löschen: nur frühere Vorkommen bleiben")
    func deleteThisAndFuture() async throws {
        let (apple, _) = await WP0002Fixture.world()
        let start = WP0002Time.monday
        let master = try await apple.createEvent(WP0002Fixture.eventDraft("Vorlesung", start: start, recurrence: Self.rule(.daily)))
        let before = try await apple.events(in: WP0002Time.days(from: start, count: 5), calendarIDs: nil)
            .sorted { $0.start < $1.start }
        let wednesday = try #require(before.count == 5 ? before[2] : nil)

        try await apple.deleteEvent(wednesday.key, span: .thisAndFuture)
        let after = try await apple.events(in: WP0002Time.days(from: start, count: 21), calendarIDs: nil)
            .sorted { $0.start < $1.start }
        #expect(after.map(\.start) == [0, 1].map { WP0002Time.adding(days: $0, to: start) })
        #expect(after.allSatisfy { $0.key.localID == master.key.localID })
    }

    @Test("Bei Einzelterminen ist die Reichweite ohne Wirkung")
    func spanIgnoredForSingleEvents() async throws {
        let (apple, _) = await WP0002Fixture.world()
        let event = try await apple.createEvent(WP0002Fixture.eventDraft("Sprechstunde"))
        let other = try await apple.createEvent(WP0002Fixture.eventDraft("Training", start: WP0002Time.date(2026, 12, 8, 18)))

        var patch = EventPatch()
        patch.title = .set("Sprechstunde neu")
        let updated = try await apple.updateEvent(event.key, patch: patch, span: .thisAndFuture)
        #expect(updated.key == event.key)
        #expect(updated.title == "Sprechstunde neu")
        #expect(updated.isDetached == false)
        #expect(updated.key.occurrenceDate == nil)
        #expect(await apple.storedEvents().count == 2)

        try await apple.deleteEvent(event.key, span: .thisAndFuture)
        #expect(try await apple.event(for: event.key) == nil)
        #expect(try await apple.events(in: WP0002Fixture.wideWindow, calendarIDs: nil).map(\.key) == [other.key])
    }
}
