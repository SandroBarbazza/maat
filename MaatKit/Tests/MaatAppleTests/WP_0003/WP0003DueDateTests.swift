import Foundation
import Testing
import MaatCore
import MaatApple

/// v1/WP_0003, Verhalten 8: Fälligkeit mit und ohne Uhrzeit in beide Richtungen,
/// auch am Tag der Zeitumstellung. Der Kalender des Adapters bestimmt «lokal».
@Suite("WP_0003 Fälligkeit")
struct WP0003DueDateTests {
    struct ReadCase: Sendable, CustomTestStringConvertible {
        var label: String
        var timeZoneID: String
        var components: DateComponents
        var expected: DueDate
        var testDescription: String { label }
    }

    struct WriteCase: Sendable, CustomTestStringConvertible {
        var label: String
        var timeZoneID: String
        var due: DueDate
        var year: Int
        var month: Int
        var day: Int
        var hour: Int?
        var minute: Int?
        var testDescription: String { label }
    }

    private static func components(_ year: Int, _ month: Int, _ day: Int, _ hour: Int? = nil, _ minute: Int? = nil, zone: String? = nil) -> DateComponents {
        var components = DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)
        if let zone {
            components.timeZone = TimeZone(identifier: zone)
        }
        return components
    }

    static let readCases: [ReadCase] = [
        ReadCase(label: "Zürich, nur Datum, Beginn der Sommerzeit", timeZoneID: "Europe/Zurich",
                 components: components(2026, 3, 29),
                 expected: DueDate(date: wp0003Date("2026-03-28T23:00:00Z"), hasTime: false)),
        ReadCase(label: "Zürich, nur Datum, Ende der Sommerzeit", timeZoneID: "Europe/Zurich",
                 components: components(2026, 10, 25),
                 expected: DueDate(date: wp0003Date("2026-10-24T22:00:00Z"), hasTime: false)),
        ReadCase(label: "Zürich, Uhrzeit mit Zeitzone, Beginn der Sommerzeit", timeZoneID: "Europe/Zurich",
                 components: components(2026, 3, 29, 10, 30, zone: "Europe/Zurich"),
                 expected: DueDate(date: wp0003Date("2026-03-29T08:30:00Z"), hasTime: true)),
        ReadCase(label: "Zürich, Uhrzeit ohne Zeitzone, Ende der Sommerzeit", timeZoneID: "Europe/Zurich",
                 components: components(2026, 10, 25, 10, 30),
                 expected: DueDate(date: wp0003Date("2026-10-25T09:30:00Z"), hasTime: true)),
        ReadCase(label: "Zürich, Uhrzeit kurz nach Mitternacht", timeZoneID: "Europe/Zurich",
                 components: components(2026, 1, 16, 0, 30),
                 expected: DueDate(date: wp0003Date("2026-01-15T23:30:00Z"), hasTime: true)),
        ReadCase(label: "Zürich, Uhrzeit in fremder Zeitzone der Komponenten", timeZoneID: "Europe/Zurich",
                 components: components(2026, 3, 29, 10, 30, zone: "America/New_York"),
                 expected: DueDate(date: wp0003Date("2026-03-29T14:30:00Z"), hasTime: true)),
        ReadCase(label: "Zürich, nur Datum mit fremder Zeitzone ergibt lokalen Tagesbeginn", timeZoneID: "Europe/Zurich",
                 components: components(2026, 3, 29, zone: "America/Los_Angeles"),
                 expected: DueDate(date: wp0003Date("2026-03-28T23:00:00Z"), hasTime: false)),
        ReadCase(label: "Auckland, nur Datum, Beginn der Sommerzeit", timeZoneID: "Pacific/Auckland",
                 components: components(2026, 9, 27),
                 expected: DueDate(date: wp0003Date("2026-09-26T12:00:00Z"), hasTime: false)),
        ReadCase(label: "Auckland, Uhrzeit ohne Zeitzone, Beginn der Sommerzeit", timeZoneID: "Pacific/Auckland",
                 components: components(2026, 9, 27, 10, 0),
                 expected: DueDate(date: wp0003Date("2026-09-26T21:00:00Z"), hasTime: true)),
    ]

    static let writeCases: [WriteCase] = [
        WriteCase(label: "Zürich, ohne Uhrzeit, Beginn der Sommerzeit", timeZoneID: "Europe/Zurich",
                  due: DueDate(date: wp0003Date("2026-03-28T23:00:00Z"), hasTime: false),
                  year: 2026, month: 3, day: 29, hour: nil, minute: nil),
        WriteCase(label: "Zürich, ohne Uhrzeit, Ende der Sommerzeit", timeZoneID: "Europe/Zurich",
                  due: DueDate(date: wp0003Date("2026-10-24T22:00:00Z"), hasTime: false),
                  year: 2026, month: 10, day: 25, hour: nil, minute: nil),
        WriteCase(label: "Zürich, ohne Uhrzeit, Winter", timeZoneID: "Europe/Zurich",
                  due: DueDate(date: wp0003Date("2026-01-15T23:00:00Z"), hasTime: false),
                  year: 2026, month: 1, day: 16, hour: nil, minute: nil),
        WriteCase(label: "Zürich, mit Uhrzeit, Beginn der Sommerzeit", timeZoneID: "Europe/Zurich",
                  due: DueDate(date: wp0003Date("2026-03-29T08:30:00Z"), hasTime: true),
                  year: 2026, month: 3, day: 29, hour: 10, minute: 30),
        WriteCase(label: "Zürich, mit Uhrzeit, Ende der Sommerzeit", timeZoneID: "Europe/Zurich",
                  due: DueDate(date: wp0003Date("2026-10-25T09:30:00Z"), hasTime: true),
                  year: 2026, month: 10, day: 25, hour: 10, minute: 30),
        WriteCase(label: "Zürich, mit Uhrzeit kurz nach Mitternacht", timeZoneID: "Europe/Zurich",
                  due: DueDate(date: wp0003Date("2026-01-15T23:30:00Z"), hasTime: true),
                  year: 2026, month: 1, day: 16, hour: 0, minute: 30),
        WriteCase(label: "Auckland, ohne Uhrzeit, Beginn der Sommerzeit", timeZoneID: "Pacific/Auckland",
                  due: DueDate(date: wp0003Date("2026-09-26T12:00:00Z"), hasTime: false),
                  year: 2026, month: 9, day: 27, hour: nil, minute: nil),
        WriteCase(label: "Auckland, mit Uhrzeit, Beginn der Sommerzeit", timeZoneID: "Pacific/Auckland",
                  due: DueDate(date: wp0003Date("2026-09-26T21:00:00Z"), hasTime: true),
                  year: 2026, month: 9, day: 27, hour: 10, minute: 0),
    ]

    @Test("Lesen: Komponenten ergeben die Fälligkeit", arguments: readCases)
    func readDueDate(_ testCase: ReadCase) async throws {
        let bridge = WP0003World.bridge()
        bridge.addReminders([WP0003World.rawReminder("rem-due", dueComponents: testCase.components)])
        let adapter = WP0003World.adapter(bridge, calendar: wp0003Calendar(testCase.timeZoneID))

        let reminder = try await adapter.reminder(for: WP0003World.reminderKey("rem-due"))

        #expect(reminder?.due == testCase.expected)
    }

    @Test("Schreiben: Fälligkeit ergibt die Komponenten; Rückweg ergibt dieselbe Fälligkeit", arguments: writeCases)
    func writeDueDate(_ testCase: WriteCase) async throws {
        let bridge = WP0003World.bridge()
        bridge.addReminders([WP0003World.rawReminder("rem-due")])
        let adapter = WP0003World.adapter(bridge, calendar: wp0003Calendar(testCase.timeZoneID))
        var patch = ReminderPatch()
        patch.due = .set(testCase.due)

        let updated = try await adapter.updateReminder(WP0003World.reminderKey("rem-due"), patch: patch)

        let saved = try #require(bridge.savedReminders.first)
        #expect(bridge.savedReminders.count == 1)
        #expect(WP0003ReminderChangesView(saved.changes) == WP0003ReminderChangesView(due: .set))
        let written = try #require(saved.changes.dueComponents ?? nil)
        Self.check(written, testCase)
        #expect(updated.due == testCase.due)
    }

    @Test("Anlegen: Fälligkeit ohne Uhrzeit kommt als Jahr, Monat, Tag an")
    func createReminderDueWithoutTime() async throws {
        let bridge = WP0003World.bridge()
        let adapter = WP0003World.adapter(bridge, calendar: wp0003Calendar("Europe/Zurich"))
        let due = DueDate(date: wp0003Date("2026-10-24T22:00:00Z"), hasTime: false)

        let created = try await adapter.createReminder(ReminderDraft(calendarID: "list-w", title: "Neu", due: due, priority: 0))

        let saved = try #require(bridge.savedReminders.first)
        let written = try #require(saved.changes.dueComponents ?? nil)
        Self.check(written, WriteCase(label: "", timeZoneID: "Europe/Zurich", due: due, year: 2026, month: 10, day: 25, hour: nil, minute: nil))
        #expect(created.due == due)
    }

    private static func check(_ components: DateComponents, _ testCase: WriteCase, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(components.year == testCase.year, sourceLocation: sourceLocation)
        #expect(components.month == testCase.month, sourceLocation: sourceLocation)
        #expect(components.day == testCase.day, sourceLocation: sourceLocation)
        if testCase.due.hasTime {
            #expect(components.hour == testCase.hour, sourceLocation: sourceLocation)
            #expect(components.minute == testCase.minute, sourceLocation: sourceLocation)
            #expect(components.timeZone?.identifier == testCase.timeZoneID, sourceLocation: sourceLocation)
        } else {
            #expect(components.hour == nil, sourceLocation: sourceLocation)
            #expect(components.minute == nil, sourceLocation: sourceLocation)
            #expect(components.second == nil, sourceLocation: sourceLocation)
            #expect(components.nanosecond == nil, sourceLocation: sourceLocation)
            #expect(components.timeZone == nil, sourceLocation: sourceLocation)
        }
    }
}
