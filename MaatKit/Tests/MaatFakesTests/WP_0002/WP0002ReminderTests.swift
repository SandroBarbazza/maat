import Foundation
import Testing
import MaatCore
import MaatFakes

/// Zu testendes Verhalten 9 und 10: Erinnerungsserien in beiden Modi, Erledigungsdatum, Filter nach `completedSince`.
@Suite("WP_0002 InMemoryAppleData: Erinnerungen und Erinnerungsserien", .timeLimit(.minutes(1)))
struct WP0002ReminderTests {

    /// Wöchentlich am Dienstag (1 = Sonntag … 7 = Samstag).
    private static let tuesdays = RecurrenceRule(frequency: .weekly, interval: 1, weekdays: [3], endDate: nil, occurrenceCount: nil)
    private static let daily = RecurrenceRule(frequency: .daily, interval: 1, weekdays: nil, endDate: nil, occurrenceCount: nil)

    private static func dateOnly(_ year: Int, _ month: Int, _ day: Int) -> DueDate {
        DueDate(date: WP0002Time.startOfDay(year, month, day), hasTime: false)
    }

    private static func complete(_ key: AppleItemKey, in apple: InMemoryAppleData) async throws {
        var patch = ReminderPatch()
        patch.isCompleted = .set(true)
        _ = try await apple.updateReminder(key, patch: patch)
    }

    /// Legt eine Serie mit Fälligkeit `due` an und erledigt sie zum Zeitpunkt `completedAt`.
    private static func completeSeries(
        mode: ReminderRollMode, rule: RecurrenceRule, due: DueDate, completedAt: Date
    ) async throws -> (apple: InMemoryAppleData, clock: TestClock, original: AppleReminder) {
        let (apple, clock) = await WP0002Fixture.world()
        await apple.setReminderRollMode(mode)
        let original = try await apple.createReminder(WP0002Fixture.reminderDraft("Übung 3", due: due, recurrence: rule))
        clock.set(completedAt)
        try await complete(original.key, in: apple)
        return (apple, clock, original)
    }

    // MARK: 9 Erinnerungsserien

    @Test("Serie: vor dem Erledigen ist genau ein offenes Vorkommen sichtbar")
    func onlyOneOpenOccurrenceVisible() async throws {
        let (apple, _) = await WP0002Fixture.world()
        let created = try await apple.createReminder(
            WP0002Fixture.reminderDraft("Übung 3", due: Self.dateOnly(2026, 12, 8), recurrence: Self.tuesdays))
        let open = try await apple.reminders(WP0002Fixture.allReminders)
        #expect(open.map(\.key) == [created.key])
        #expect(open.first?.due == Self.dateOnly(2026, 12, 8))
        #expect(open.first?.recurrence == Self.tuesdays)
    }

    @Test("spawnsNext (Vorgabe): Dienstagsserie am Mittwoch erledigt; erledigter Eintrag behält Kennungen, nächstes am folgenden Dienstag mit neuen")
    func spawnsNextTuesdaySeries() async throws {
        let (apple, clock) = await WP0002Fixture.world()
        let original = try await apple.createReminder(
            WP0002Fixture.reminderDraft("Übung 3", due: Self.dateOnly(2026, 12, 8), recurrence: Self.tuesdays))
        let completedAt = WP0002Time.date(2026, 12, 9, 10)
        clock.set(completedAt)
        try await Self.complete(original.key, in: apple)

        let done = try await apple.reminder(for: original.key)
        #expect(done?.key == original.key)
        #expect(done?.isCompleted == true)
        #expect(done?.completionDate == completedAt)
        #expect(done?.due == Self.dateOnly(2026, 12, 8))

        let open = try await apple.reminders(WP0002Fixture.openReminders)
        #expect(open.count == 1)
        let next = try #require(open.first)
        #expect(next.key.localID != original.key.localID)
        #expect(next.key.externalID != nil)
        #expect(next.key.externalID != original.key.externalID)
        #expect(next.key.calendarID == original.key.calendarID)
        #expect(next.due == Self.dateOnly(2026, 12, 15))
        #expect(next.title == "Übung 3")
        #expect(next.isCompleted == false)

        let completed = try await apple.reminders(WP0002Fixture.completedReminders)
        #expect(completed.map(\.key) == [original.key])
        #expect(Set(try await apple.reminders(WP0002Fixture.allReminders).map(\.key)) == [original.key, next.key])
        // Ein Portaufruf, auch wenn zwei Einträge betroffen sind.
        #expect(await apple.writeCount() == 2)
    }

    @Test("advancesInPlace: Dienstagsserie am Mittwoch erledigt; Eintrag bleibt offen mit neuer Fälligkeit, erledigte Kopie mit neuen Kennungen")
    func advancesInPlaceTuesdaySeries() async throws {
        let completedAt = WP0002Time.date(2026, 12, 9, 10)
        let (apple, _, original) = try await Self.completeSeries(
            mode: .advancesInPlace, rule: Self.tuesdays, due: Self.dateOnly(2026, 12, 8), completedAt: completedAt)

        let current = try await apple.reminder(for: original.key)
        #expect(current?.key.localID == original.key.localID)
        #expect(current?.key.externalID == original.key.externalID)
        #expect(current?.isCompleted == false)
        #expect(current?.due == Self.dateOnly(2026, 12, 15))

        let open = try await apple.reminders(WP0002Fixture.openReminders)
        #expect(open.map(\.key) == [original.key])

        let completed = try await apple.reminders(WP0002Fixture.completedReminders)
        #expect(completed.count == 1)
        let copy = try #require(completed.first)
        #expect(copy.key.localID != original.key.localID)
        #expect(copy.key.externalID != nil)
        #expect(copy.key.externalID != original.key.externalID)
        #expect(copy.isCompleted)
        #expect(copy.completionDate == completedAt)
        #expect(copy.title == "Übung 3")
        #expect(copy.due == Self.dateOnly(2026, 12, 8))
        #expect(await apple.writeCount() == 2)
    }

    @Test("Fälligkeit nach Erledigung: erstes Regelvorkommen nach dem späteren von Fälligkeit und Erledigungstag",
          arguments: [ReminderRollMode.spawnsNext, .advancesInPlace])
    func nextDueRule(_ mode: ReminderRollMode) async throws {
        // Vor der Fälligkeit erledigt (Montag): massgebend ist die Fälligkeit am Dienstag 8.
        let early = try await Self.completeSeries(
            mode: mode, rule: Self.tuesdays, due: Self.dateOnly(2026, 12, 8), completedAt: WP0002Time.date(2026, 12, 7, 9))
        #expect(try await early.apple.reminders(WP0002Fixture.openReminders).map(\.due) == [Self.dateOnly(2026, 12, 15)])

        // Mehr als eine Woche zu spät erledigt (Donnerstag 17.): massgebend ist der Erledigungstag.
        let late = try await Self.completeSeries(
            mode: mode, rule: Self.tuesdays, due: Self.dateOnly(2026, 12, 8), completedAt: WP0002Time.date(2026, 12, 17, 18))
        #expect(try await late.apple.reminders(WP0002Fixture.openReminders).map(\.due) == [Self.dateOnly(2026, 12, 22)])

        // Täglich, am Fälligkeitstag erledigt: am Folgetag fällig.
        let sameDay = try await Self.completeSeries(
            mode: mode, rule: Self.daily, due: Self.dateOnly(2026, 12, 7), completedAt: WP0002Time.date(2026, 12, 7, 20))
        #expect(try await sameDay.apple.reminders(WP0002Fixture.openReminders).map(\.due) == [Self.dateOnly(2026, 12, 8)])
    }

    @Test("Erledigen erzeugt genau ein nächstes Vorkommen; das nächste rückt beim Erledigen weiter",
          arguments: [ReminderRollMode.spawnsNext, .advancesInPlace])
    func chainOfCompletions(_ mode: ReminderRollMode) async throws {
        let (apple, clock, _) = try await Self.completeSeries(
            mode: mode, rule: Self.tuesdays, due: Self.dateOnly(2026, 12, 8), completedAt: WP0002Time.date(2026, 12, 9, 10))
        #expect(try await apple.reminders(WP0002Fixture.openReminders).count == 1)
        #expect(try await apple.reminders(WP0002Fixture.completedReminders).count == 1)

        let next = try #require(try await apple.reminders(WP0002Fixture.openReminders).first)
        clock.set(WP0002Time.date(2026, 12, 15, 11))
        try await Self.complete(next.key, in: apple)

        let open = try await apple.reminders(WP0002Fixture.openReminders)
        #expect(open.count == 1)
        #expect(open.first?.due == Self.dateOnly(2026, 12, 22))
        let completed = try await apple.reminders(WP0002Fixture.completedReminders)
        #expect(completed.count == 2)
        #expect(Set(completed.compactMap(\.completionDate)) == [WP0002Time.date(2026, 12, 9, 10), WP0002Time.date(2026, 12, 15, 11)])
    }

    @Test("spawnsNext: Wieder-Öffnen des erledigten Eintrags macht das nächste Vorkommen nicht rückgängig")
    func reopenDoesNotUndoSpawnsNext() async throws {
        let (apple, _, original) = try await Self.completeSeries(
            mode: .spawnsNext, rule: Self.tuesdays, due: Self.dateOnly(2026, 12, 8), completedAt: WP0002Time.date(2026, 12, 9, 10))
        let next = try #require(try await apple.reminders(WP0002Fixture.openReminders).first)

        var reopen = ReminderPatch()
        reopen.isCompleted = .set(false)
        _ = try await apple.updateReminder(original.key, patch: reopen)

        #expect(try await apple.reminder(for: original.key)?.isCompleted == false)
        let stillThere = try await apple.reminder(for: next.key)
        #expect(stillThere?.isCompleted == false)
        #expect(stillThere?.due == Self.dateOnly(2026, 12, 15))
    }

    @Test("advancesInPlace: Wieder-Öffnen der erledigten Kopie setzt die Fälligkeit nicht zurück")
    func reopenDoesNotUndoAdvancesInPlace() async throws {
        let (apple, _, original) = try await Self.completeSeries(
            mode: .advancesInPlace, rule: Self.tuesdays, due: Self.dateOnly(2026, 12, 8), completedAt: WP0002Time.date(2026, 12, 9, 10))
        let copy = try #require(try await apple.reminders(WP0002Fixture.completedReminders).first)

        var reopen = ReminderPatch()
        reopen.isCompleted = .set(false)
        _ = try await apple.updateReminder(copy.key, patch: reopen)

        #expect(try await apple.reminder(for: copy.key)?.isCompleted == false)
        let current = try await apple.reminder(for: original.key)
        #expect(current?.isCompleted == false)
        #expect(current?.due == Self.dateOnly(2026, 12, 15))
    }

    @Test("Von aussen erledigte Serie rückt wie in der Apple-App weiter (spawnsNext)")
    func externalCompletionRollsSeries() async throws {
        let (apple, clock) = await WP0002Fixture.world()
        let original = try await apple.createReminder(
            WP0002Fixture.reminderDraft("Übung 3", due: Self.dateOnly(2026, 12, 8), recurrence: Self.tuesdays))
        clock.set(WP0002Time.date(2026, 12, 9, 10))
        var patch = ReminderPatch()
        patch.isCompleted = .set(true)
        await apple.externalUpdateReminder(original.key, patch)

        #expect(try await apple.reminder(for: original.key)?.isCompleted == true)
        let open = try await apple.reminders(WP0002Fixture.openReminders)
        #expect(open.count == 1)
        #expect(open.first?.due == Self.dateOnly(2026, 12, 15))
        #expect(open.first?.key.localID != original.key.localID)
        #expect(await apple.writeCount() == 1)
    }

    // MARK: 10 Erledigungsdatum und Filter

    @Test("Erledigen setzt completionDate auf die Uhr, ausser der Patch setzt es ausdrücklich")
    func completionDate() async throws {
        let (apple, clock) = await WP0002Fixture.world()
        let first = try await apple.createReminder(WP0002Fixture.reminderDraft("Übung 1"))
        let second = try await apple.createReminder(WP0002Fixture.reminderDraft("Übung 2"))
        clock.advance(5_400)
        let now = clock.now()

        var complete = ReminderPatch()
        complete.isCompleted = .set(true)
        let done = try await apple.updateReminder(first.key, patch: complete)
        #expect(done.isCompleted)
        #expect(done.completionDate == now)
        #expect(try await apple.reminder(for: first.key)?.completionDate == now)

        let explicit = WP0002Time.date(2026, 12, 5, 16, 30)
        var completeWithDate = ReminderPatch()
        completeWithDate.isCompleted = .set(true)
        completeWithDate.completionDate = .set(explicit)
        let doneExplicit = try await apple.updateReminder(second.key, patch: completeWithDate)
        #expect(doneExplicit.isCompleted)
        #expect(doneExplicit.completionDate == explicit)
        #expect(try await apple.reminder(for: second.key)?.completionDate == explicit)
    }

    @Test("Von aussen «erledigt ohne Datum» ist darstellbar und erscheint bei jeder Abfrage nach Erledigten")
    func completedWithoutDate() async throws {
        let (apple, clock) = await WP0002Fixture.world()
        let reminder = try await apple.createReminder(WP0002Fixture.reminderDraft("Übung 8"))
        var patch = ReminderPatch()
        patch.isCompleted = .set(true)
        patch.completionDate = .set(nil)
        await apple.externalUpdateReminder(reminder.key, patch)

        let stored = try await apple.reminder(for: reminder.key)
        #expect(stored?.isCompleted == true)
        #expect(stored?.completionDate == nil)

        let recent = ReminderQuery(calendarIDs: nil, includeIncomplete: false, completedSince: clock.now().addingTimeInterval(86_400))
        #expect(try await apple.reminders(recent).map(\.key) == [reminder.key])
        #expect(try await apple.reminders(WP0002Fixture.openReminders).isEmpty)
    }

    @Test("reminders filtert offene nach includeIncomplete und erledigte nach completedSince (ab, einschliesslich)")
    func completedSinceFilter() async throws {
        let (apple, _) = await WP0002Fixture.world()
        let old = try await apple.createReminder(WP0002Fixture.reminderDraft("Alt"))
        let recent = try await apple.createReminder(WP0002Fixture.reminderDraft("Neu"))
        let open = try await apple.createReminder(WP0002Fixture.reminderDraft("Offen"))
        let undated = try await apple.createReminder(WP0002Fixture.reminderDraft("Ohne Datum"))

        let oldDate = WP0002Time.date(2026, 12, 1, 12)
        let recentDate = WP0002Time.date(2026, 12, 6, 12)
        for (key, date) in [(old.key, oldDate), (recent.key, recentDate)] {
            var patch = ReminderPatch()
            patch.isCompleted = .set(true)
            patch.completionDate = .set(date)
            _ = try await apple.updateReminder(key, patch: patch)
        }
        var undatedPatch = ReminderPatch()
        undatedPatch.isCompleted = .set(true)
        undatedPatch.completionDate = .set(nil)
        await apple.externalUpdateReminder(undated.key, undatedPatch)

        let since = WP0002Time.date(2026, 12, 3)
        func keys(_ includeIncomplete: Bool, _ completedSince: Date?) async throws -> Set<AppleItemKey> {
            Set(try await apple.reminders(ReminderQuery(calendarIDs: nil, includeIncomplete: includeIncomplete,
                                                        completedSince: completedSince)).map(\.key))
        }
        #expect(try await keys(false, since) == [recent.key, undated.key])
        #expect(try await keys(true, since) == [recent.key, undated.key, open.key])
        #expect(try await keys(true, nil) == [open.key])
        #expect(try await keys(false, nil).isEmpty)
        #expect(try await keys(false, recentDate) == [recent.key, undated.key])
        #expect(try await keys(false, .distantPast) == [old.key, recent.key, undated.key])
    }
}
