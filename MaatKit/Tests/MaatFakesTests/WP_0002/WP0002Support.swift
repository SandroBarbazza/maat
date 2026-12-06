import Foundation
import Testing
import MaatCore
import MaatFakes

/// Gemeinsame Hilfen der Tests von v1/WP_0002. Nur synthetische Daten.
enum WP0002Time {
    static let calendar = TestClock.zurich

    /// Lokale Zeit Europe/Zurich. Fällt bei ungültigen Angaben nie mit einem Abbruch aus.
    static func date(
        _ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0,
        sourceLocation: SourceLocation = #_sourceLocation
    ) -> Date {
        let components = DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)
        guard let value = calendar.date(from: components) else {
            Issue.record("Ungültiges Datum \(year)-\(month)-\(day)", sourceLocation: sourceLocation)
            return Date(timeIntervalSince1970: 0)
        }
        return value
    }

    /// Montag, 7. Dezember 2026, 08:00 Uhr in Zürich.
    static var monday: Date { date(2026, 12, 7, 8) }

    static func day(_ date: Date) -> DayKey {
        DayKey(date, calendar: calendar)
    }

    static func startOfDay(_ year: Int, _ month: Int, _ day: Int) -> Date {
        date(year, month, day)
    }

    /// Lokale Tage `from` … `to` (einschliesslich) als Intervall.
    static func days(from start: Date, count: Int) -> DateInterval {
        let begin = calendar.startOfDay(for: start)
        let end = calendar.date(byAdding: .day, value: count, to: begin) ?? begin.addingTimeInterval(Double(count) * 86_400)
        return DateInterval(start: begin, end: end)
    }

    static func adding(days: Int, to date: Date) -> Date {
        calendar.date(byAdding: .day, value: days, to: date) ?? date.addingTimeInterval(Double(days) * 86_400)
    }

    static func adding(months: Int, to date: Date) -> Date {
        calendar.date(byAdding: .month, value: months, to: date) ?? date
    }

    static func adding(years: Int, to date: Date) -> Date {
        calendar.date(byAdding: .year, value: years, to: date) ?? date
    }
}

enum WP0002Fixture {
    static let sourceA = "wp0002-quelle-a"
    static let sourceB = "wp0002-quelle-b"

    static func calendar(
        _ id: String, _ entity: AppleEntity, source: String = sourceA, writable: Bool = true
    ) -> AppleCalendar {
        AppleCalendar(id: id, sourceID: source, sourceTitle: "Quelle \(source)", entity: entity,
                      title: "Kalender \(id)", colorHex: nil, allowsModifications: writable)
    }

    /// Welt mit Uhr am Montag 08:00, zwei beschreibbaren Terminkalendern `kal-a`, `kal-b` (gleiche Quelle),
    /// einem schreibgeschützten `kal-ro`, zwei Listen `liste-a`, `liste-b` und einer schreibgeschützten `liste-ro`.
    /// Standards sind nicht gesetzt.
    static func world(now: Date = WP0002Time.monday) async -> (InMemoryAppleData, TestClock) {
        let clock = TestClock(now)
        let apple = InMemoryAppleData(clock: clock)
        await apple.addCalendar(calendar("kal-a", .event))
        await apple.addCalendar(calendar("kal-b", .event))
        await apple.addCalendar(calendar("kal-ro", .event, writable: false))
        await apple.addCalendar(calendar("liste-a", .reminder))
        await apple.addCalendar(calendar("liste-b", .reminder))
        await apple.addCalendar(calendar("liste-ro", .reminder, writable: false))
        return (apple, clock)
    }

    static func eventDraft(
        _ title: String = "Lerngruppe", calendarID: String? = "kal-a", start: Date = WP0002Time.monday,
        minutes: Int = 60, location: String? = nil, notes: String? = nil, recurrence: RecurrenceRule? = nil
    ) -> EventDraft {
        EventDraft(calendarID: calendarID, title: title, start: start, end: start.addingTimeInterval(Double(minutes) * 60),
                   isAllDay: false, location: location, notes: notes, recurrence: recurrence)
    }

    static func reminderDraft(
        _ title: String = "Übung 3", calendarID: String? = "liste-a", due: DueDate? = nil, priority: Int = 0,
        notes: String? = nil, recurrence: RecurrenceRule? = nil
    ) -> ReminderDraft {
        ReminderDraft(calendarID: calendarID, title: title, due: due, priority: priority, notes: notes,
                      recurrence: recurrence)
    }

    static let allReminders = ReminderQuery(calendarIDs: nil, includeIncomplete: true, completedSince: .distantPast)
    static let openReminders = ReminderQuery(calendarIDs: nil, includeIncomplete: true, completedSince: nil)
    static let completedReminders = ReminderQuery(calendarIDs: nil, includeIncomplete: false, completedSince: .distantPast)

    static var wideWindow: DateInterval {
        DateInterval(start: WP0002Time.date(2026, 1, 1), end: WP0002Time.date(2030, 1, 1))
    }
}

/// Name des Falls eines `MaatError` ohne Nachricht, für Vergleiche, deren Text der WP offenlässt.
func wp0002Case(_ error: MaatError?) -> String {
    guard let error else { return "kein Fehler" }
    switch error {
    case .notImplemented: return "notImplemented"
    case .accessDenied: return "accessDenied"
    case .readOnly: return "readOnly"
    case .notFound: return "notFound"
    case .ambiguous: return "ambiguous"
    case .saveFailed: return "saveFailed"
    case .invalidInput: return "invalidInput"
    case .policyDenied: return "policyDenied"
    case .stale: return "stale"
    case .persistence: return "persistence"
    case .unavailable: return "unavailable"
    }
}

/// Führt `body` aus und liefert den geworfenen `MaatError` (oder `nil`, wenn nichts oder etwas anderes geworfen wurde).
func wp0002Error<T>(_ body: () async throws -> T) async -> MaatError? {
    do {
        _ = try await body()
        return nil
    } catch let error as MaatError {
        return error
    } catch {
        return nil
    }
}

actor WP0002Collector<Element: Sendable> {
    private(set) var items: [Element] = []
    private(set) var finished = false

    func add(_ element: Element) { items.append(element) }
    func finish() { finished = true }
}

/// Liest einen Strom im Hintergrund mit. Das Abonnement entsteht beim Aufruf von `changes()` vor dem Auslöser;
/// danach wartet `waitFor` auf die erwartete Anzahl Elemente. Ein beendeter Strom oder eine Frist ohne Elemente
/// zählt als Fehlschlag, nie als Hänger.
final class WP0002StreamProbe<Element: Sendable>: Sendable {
    let collector = WP0002Collector<Element>()
    private let task: Task<Void, Never>

    init(_ stream: AsyncStream<Element>) {
        let collector = self.collector
        task = Task {
            for await element in stream {
                await collector.add(element)
            }
            await collector.finish()
        }
    }

    deinit { task.cancel() }

    /// `true`, sobald mindestens `count` Elemente vorliegen; `false` bei beendetem Strom oder nach `timeout`.
    func waitFor(count: Int, timeout: Duration = .seconds(10)) async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while clock.now < deadline {
            let current = await collector.items.count
            if current >= count { return true }
            if await collector.finished { return await collector.items.count >= count }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return false
    }

    func items() async -> [Element] { await collector.items }

    func cancel() { task.cancel() }
}
