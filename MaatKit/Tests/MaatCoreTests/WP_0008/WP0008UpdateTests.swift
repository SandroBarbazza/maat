import Foundation
import Testing
import MaatCore
import MaatFakes

/// v1/WP_0008 — feldweises Ändern (S3, P2, L19), Wiederholung ändern, gemeinsame Frist verschieben (L13).
@Suite("WP_0008 Feldweise ändern")
struct WP0008UpdateTests {
    private typealias T = WP0008Time
    private typealias C = WP0008Calendars

    // MARK: Fall 4 (S3) — nur der Titel

    @Test("updateTask mit nur Titel: übrige Felder und Identität bleiben, genau eine feldweise Schreibung")
    func updateTaskTitleOnly() async throws {
        let world = await WP0008World.make()
        let rule = RecurrenceRule(frequency: .weekly, interval: 1)
        let seeded = await world.seedReminder(
            "WP8 Pflanzen giessen", due: T.dueAt(9, 18), priority: 5, notes: "WP8 Balkon zuerst", recurrence: rule
        )
        try await world.refresh()
        let writesBefore = await world.apple.writeCount()

        var patch = TaskPatch()
        patch.title = .set("WP8 Pflanzen giessen und düngen")
        try await world.ops.updateTask(.apple(seeded.key), patch)

        #expect(await world.apple.writeCount() == writesBefore + 1)
        let reminders = await world.apple.storedReminders()
        #expect(reminders.count == 1, "kein Löschen und Neuanlegen")
        let reminder = try #require(reminders.first)
        #expect(reminder.key == seeded.key, "derselbe Apple-Eintrag")
        #expect(reminder.title == "WP8 Pflanzen giessen und düngen")
        #expect(reminder.due == seeded.due)
        #expect(reminder.priority == seeded.priority)
        #expect(reminder.notes == seeded.notes)
        #expect(reminder.recurrence == seeded.recurrence)
        #expect(reminder.hasAlarms == seeded.hasAlarms)
        #expect(reminder.isCompleted == false)

        var expected = ReminderPatch()
        expected.title = .set("WP8 Pflanzen giessen und düngen")
        let writes = await world.writes()
        #expect(writes.count == 1)
        if case .updateReminder(let key, let sent)? = writes.first {
            #expect(key.localID == seeded.key.localID)
            #expect(sent == expected, "nur das Feld mit .set wird an Apple übergeben")
        } else {
            Issue.record("Erwartet war genau ein updateReminder, erhalten: \(writes)")
        }
        #expect(try await world.store.all(ItemRecord.self).isEmpty, "eine reine Apple-Änderung legt keinen Datensatz an (L11)")

        let snapshot = try await world.refresh()
        let item = try #require(WP0008World.item(.apple(seeded.key), in: snapshot))
        #expect(item.title == "WP8 Pflanzen giessen und düngen")
    }

    @Test("updateEvent mit nur Titel: Ort, Notizen, Zeiten bleiben, genau eine feldweise Schreibung")
    func updateEventTitleOnly() async throws {
        let world = await WP0008World.make()
        let seeded = await world.seedEvent(
            "WP8 Lerngruppe", T.dec(9, 10), T.dec(9, 12), location: "WP8 Raum 3", notes: "WP8 Kapitel 5"
        )
        try await world.refresh()
        let writesBefore = await world.apple.writeCount()

        var patch = EventPatch()
        patch.title = .set("WP8 Lerngruppe Statistik")
        try await world.ops.updateEvent(.apple(seeded.key), patch, span: .thisOccurrence)

        #expect(await world.apple.writeCount() == writesBefore + 1)
        let events = await world.apple.storedEvents()
        #expect(events.count == 1)
        let event = try #require(events.first)
        #expect(event.key == seeded.key)
        #expect(event.title == "WP8 Lerngruppe Statistik")
        #expect(event.start == seeded.start)
        #expect(event.end == seeded.end)
        #expect(event.location == seeded.location)
        #expect(event.notes == seeded.notes)
        #expect(event.isAllDay == seeded.isAllDay)
        #expect(event.hasAlarms == seeded.hasAlarms)

        let writes = await world.writes()
        #expect(writes.count == 1)
        if case .updateEvent(let key, let sent, _)? = writes.first {
            #expect(key.localID == seeded.key.localID)
            #expect(sent == patch, "nur das Feld mit .set wird an Apple übergeben")
        } else {
            Issue.record("Erwartet war genau ein updateEvent, erhalten: \(writes)")
        }
    }

    // MARK: Fall 5 (P2) — Änderung sichtbar, Listenwechsel erhält Datensatz und Zuordnung

    @Test("Änderung in maat erscheint im Apple-Bestand; Listenwechsel erhält Datensatz und Bereichszuordnung")
    func changeVisibleAndListMoveKeepsRecord() async throws {
        let world = await WP0008World.make()
        let area = try await world.seedArea("WP8 Uni", id: WP0008IDs.fixed(10))
        let id = try await world.ops.createTask(TaskDraft(
            title: "WP8 Bericht schreiben", due: T.dueDay(10), priority: 0, areaID: area.id, isDeadline: false
        ))
        let recordID = try #require(id.wp0008RecordID)
        let created = try #require(await world.apple.storedReminders().first)

        var rename = TaskPatch()
        rename.title = .set("WP8 Bericht fertigstellen")
        try await world.ops.updateTask(id, rename)
        #expect(await world.apple.storedReminders().first?.title == "WP8 Bericht fertigstellen")
        var snapshot = try await world.refresh()
        #expect(WP0008World.item(id, in: snapshot)?.title == "WP8 Bericht fertigstellen")

        let writesBefore = await world.apple.writeCount()
        var move = TaskPatch()
        move.listID = .set(C.otherList.id)
        try await world.ops.updateTask(id, move)

        #expect(await world.apple.writeCount() == writesBefore + 1)
        let reminders = await world.apple.storedReminders()
        #expect(reminders.count == 1, "verschoben, nicht kopiert")
        let moved = try #require(reminders.first)
        #expect(moved.key.calendarID == C.otherList.id)
        #expect(moved.key.externalID == created.key.externalID)
        #expect(moved.title == "WP8 Bericht fertigstellen")
        #expect(moved.due == T.dueDay(10))

        snapshot = try await world.refresh()
        let item = try #require(WP0008World.item(id, in: snapshot), "dieselbe Identität nach dem Listenwechsel")
        #expect(item.calendarID == C.otherList.id)
        #expect(item.areaIDs.contains(area.id))
        #expect(item.linkState == .linked)
        let assignments = try await world.store.all(AreaAssignment.self)
        #expect(assignments.count == 1)
        #expect(assignments.first?.itemID == recordID)
        #expect(try await world.store.all(ItemRecord.self).count == 1)
    }

    // MARK: Fall 6 (L19) — Serientermin

    @Test("Serientermin «nur dieser»: nur das gewählte Vorkommen ändert sich")
    func seriesThisOccurrence() async throws {
        let world = await WP0008World.make()
        let rule = RecurrenceRule(frequency: .weekly, interval: 1)
        let seeded = await world.seedEvent("WP8 Kolloquium", T.dec(8, 14), T.dec(8, 15), recurrence: rule)
        try await world.refresh()
        let second = WP0008World.occurrence(seeded.key, at: T.dec(15, 14))

        var patch = EventPatch()
        patch.title = .set("WP8 Kolloquium Gastvortrag")
        try await world.ops.updateEvent(.apple(second), patch, span: .thisOccurrence)

        let occurrences = try await world.apple.events(in: T.december, calendarIDs: nil)
        let titles = Dictionary(occurrences.map { ($0.start, $0.title) }, uniquingKeysWith: { first, _ in first })
        #expect(titles[T.dec(8, 14)] == "WP8 Kolloquium")
        #expect(titles[T.dec(15, 14)] == "WP8 Kolloquium Gastvortrag")
        #expect(titles[T.dec(22, 14)] == "WP8 Kolloquium")
        #expect(titles[T.dec(29, 14)] == "WP8 Kolloquium")
        let writes = await world.writes()
        #expect(writes.count == 1)
        if case .updateEvent(_, _, let span)? = writes.first {
            #expect(span == .thisOccurrence)
        } else {
            Issue.record("Erwartet war genau ein updateEvent, erhalten: \(writes)")
        }
    }

    @Test("Serientermin «dieser und folgende»: frühere bleiben, das gewählte und spätere ändern sich")
    func seriesThisAndFuture() async throws {
        let world = await WP0008World.make()
        let rule = RecurrenceRule(frequency: .weekly, interval: 1)
        let seeded = await world.seedEvent("WP8 Kolloquium", T.dec(8, 14), T.dec(8, 15), recurrence: rule)
        try await world.refresh()
        let second = WP0008World.occurrence(seeded.key, at: T.dec(15, 14))

        var patch = EventPatch()
        patch.title = .set("WP8 Kolloquium neu")
        try await world.ops.updateEvent(.apple(second), patch, span: .thisAndFuture)

        let occurrences = try await world.apple.events(in: T.december, calendarIDs: nil)
        let titles = Dictionary(occurrences.map { ($0.start, $0.title) }, uniquingKeysWith: { first, _ in first })
        #expect(titles[T.dec(8, 14)] == "WP8 Kolloquium")
        #expect(titles[T.dec(15, 14)] == "WP8 Kolloquium neu")
        #expect(titles[T.dec(22, 14)] == "WP8 Kolloquium neu")
        #expect(titles[T.dec(29, 14)] == "WP8 Kolloquium neu")
        let writes = await world.writes()
        #expect(writes.count == 1)
        if case .updateEvent(_, _, let span)? = writes.first {
            #expect(span == .thisAndFuture)
        } else {
            Issue.record("Erwartet war genau ein updateEvent, erhalten: \(writes)")
        }
    }

    /// Auslegung von Ziel 2 («führt die maat-Daten konsistent nach»): Teilt «dieser und folgende» die
    /// Serie (neue Kennungen ab dem gewählten Vorkommen), bleibt der Datensatz des bearbeiteten
    /// Vorkommens verknüpft und behält seine maat-Daten.
    @Test("Serienvorkommen mit Datensatz «dieser und folgende» ändern: Datensatz bleibt verknüpft, Kennzeichen bleibt")
    func seriesThisAndFutureKeepsRecord() async throws {
        let world = await WP0008World.make()
        let rule = RecurrenceRule(frequency: .weekly, interval: 1)
        let seeded = await world.seedEvent("WP8 Schreibblock", T.dec(8, 8), T.dec(8, 10), recurrence: rule)
        var record = try await world.record(WP0008World.occurrence(seeded.key, at: T.dec(15, 8)))
        record.isWorkBlock = true
        try await world.put([record])
        try await world.refresh()

        var patch = EventPatch()
        patch.title = .set("WP8 Schreibblock lang")
        patch.end = .set(T.dec(15, 11))
        try await world.ops.updateEvent(.record(record.id), patch, span: .thisAndFuture)

        let snapshot = try await world.refresh()
        let item = try #require(WP0008World.item(.record(record.id), in: snapshot), "dieselbe Identität nach der Teilung")
        #expect(item.title == "WP8 Schreibblock lang")
        #expect(item.event?.start == T.dec(15, 8))
        #expect(item.event?.end == T.dec(15, 11))
        #expect(item.isWorkBlock)
        #expect(item.linkState == .linked)
        #expect(WP0008World.historyItem(.record(record.id), in: snapshot) == nil)
    }

    // MARK: Fall 24 — Wiederholung ändern und entfernen

    @Test("Wiederholung «nach Kalender» nachträglich setzen, dann entfernen: native Regel und Serie kommen und gehen")
    func addAndRemoveCalendarRecurrence() async throws {
        let world = await WP0008World.make()
        let seeded = await world.seedReminder("WP8 Altpapier bündeln", due: T.dueDay(8))
        try await world.refresh()
        let rule = RecurrenceRule(frequency: .weekly, interval: 2)

        var add = TaskPatch()
        add.recurrence = .set(.calendar(rule))
        try await world.ops.updateTask(.apple(seeded.key), add)

        #expect(await world.apple.storedReminders().first?.recurrence == rule)
        let series = try await world.store.all(RecurringSeries.self)
        #expect(series.count == 1)
        let entry = try #require(series.first)
        #expect(entry.recurrence == .calendar(rule))
        let records = try await world.store.all(ItemRecord.self)
        #expect(records.count == 1)
        let record = try #require(records.first)
        #expect(entry.currentItemID == record.id)
        #expect(record.seriesID == entry.id)
        var snapshot = try await world.refresh()
        #expect(WP0008World.item(.record(record.id), in: snapshot)?.series?.seriesID == entry.id)

        var remove = TaskPatch()
        remove.recurrence = .set(nil)
        try await world.ops.updateTask(.record(record.id), remove)

        #expect(await world.apple.storedReminders().first?.recurrence == nil)
        #expect(try await world.store.all(RecurringSeries.self).isEmpty)
        snapshot = try await world.refresh()
        let item = try #require(WP0008World.item(.record(record.id), in: snapshot))
        #expect(item.series == nil)
        #expect(await world.apple.storedReminders().count == 1)
    }

    @Test("Wechsel «nach Kalender» → «ab Erledigung» entfernt die native Regel und passt die Serie an; Entfernen löscht sie")
    func switchCalendarToAfterCompletion() async throws {
        let world = await WP0008World.make()
        let rule = RecurrenceRule(frequency: .weekly, interval: 1, weekdays: [3])
        let id = try await world.ops.createTask(TaskDraft(
            title: "WP8 Bad putzen", due: T.dueDay(8), priority: 0, recurrence: .calendar(rule), isDeadline: false
        ))
        let interval = RecurrenceInterval(value: 10, unit: .daily)

        var change = TaskPatch()
        change.recurrence = .set(.afterCompletion(interval))
        try await world.ops.updateTask(id, change)

        #expect(await world.apple.storedReminders().first?.recurrence == nil)
        let series = try await world.store.all(RecurringSeries.self)
        #expect(series.count == 1)
        #expect(series.first?.recurrence == .afterCompletion(interval))
        var snapshot = try await world.refresh()
        #expect(WP0008World.item(id, in: snapshot)?.series?.recurrence == .afterCompletion(interval))

        var remove = TaskPatch()
        remove.recurrence = .set(nil)
        try await world.ops.updateTask(id, remove)

        #expect(try await world.store.all(RecurringSeries.self).isEmpty)
        #expect(await world.apple.storedReminders().first?.recurrence == nil)
        snapshot = try await world.refresh()
        #expect(WP0008World.item(id, in: snapshot)?.series == nil)
    }

    // MARK: Fall 15 (P4, L13) — gemeinsame Frist verschieben

    @Test("Frist-Erinnerung verschieben: nur der Fristeintrag ändert sich; Fälligkeit und Block der Mitglieder bleiben")
    func moveSharedReminderDeadline() async throws {
        let world = await WP0008World.make()
        let deadlineReminder = await world.seedReminder("WP8 Projektabgabe", due: T.dueAt(11, 12))
        let memberOne = await world.seedReminder("WP8 Tests fertig", due: T.dueDay(10))
        let memberTwo = await world.seedReminder("WP8 Bericht fertig")
        let block = await world.seedEvent("WP8 Block Tests", T.dec(9, 9), T.dec(9, 11))
        var deadline = try await world.record(deadlineReminder.key)
        let one = try await world.record(memberOne.key)
        let two = try await world.record(memberTwo.key)
        var blockRecord = try await world.record(block.key)
        deadline.isDeadline = true
        blockRecord.isWorkBlock = true
        try await world.put([
            deadline, blockRecord,
            DeadlineLink(id: WP0008IDs.fixed(20), deadlineItemID: deadline.id, taskItemID: one.id),
            DeadlineLink(id: WP0008IDs.fixed(21), deadlineItemID: deadline.id, taskItemID: two.id),
            BlockTask(id: WP0008IDs.fixed(22), blockItemID: blockRecord.id, taskItemID: one.id, sortIndex: 0),
        ])
        try await world.refresh()
        let linksBefore = try await world.store.all(DeadlineLink.self)
        let blockTasksBefore = try await world.store.all(BlockTask.self)
        let eventsBefore = await world.apple.storedEvents()
        let writesBefore = await world.apple.writeCount()

        var patch = TaskPatch()
        patch.due = .set(T.dueAt(14, 12))
        try await world.ops.updateTask(.record(deadline.id), patch)

        #expect(await world.apple.writeCount() == writesBefore + 1)
        let writes = await world.writes()
        #expect(writes.count == 1)
        #expect(writes.first?.targetLocalID == deadlineReminder.key.localID, "nur der Fristeintrag wird geschrieben")
        let reminders = await world.apple.storedReminders()
        #expect(reminders.first { $0.key.localID == deadlineReminder.key.localID }?.due == T.dueAt(14, 12))
        #expect(reminders.first { $0.key.localID == memberOne.key.localID }?.due == T.dueDay(10))
        #expect(reminders.first { $0.key.localID == memberTwo.key.localID }?.due == nil)
        #expect(await world.apple.storedEvents() == eventsBefore)
        #expect(try await world.store.all(DeadlineLink.self) == linksBefore)
        #expect(try await world.store.all(BlockTask.self) == blockTasksBefore)

        let snapshot = try await world.refresh()
        let oneItem = try #require(WP0008World.item(.record(one.id), in: snapshot))
        #expect(oneItem.deadline == .record(deadline.id))
        #expect(oneItem.blocks == [.record(blockRecord.id)])
        let deadlineItem = try #require(WP0008World.item(.record(deadline.id), in: snapshot))
        #expect(Set(deadlineItem.deadlineMembers) == [.record(one.id), .record(two.id)])
        #expect(deadlineItem.reminder?.due == T.dueAt(14, 12))
    }

    @Test("Frist als Kalendertermin verschieben: nur der Termin ändert sich, Mitgliedsaufgabe bleibt")
    func moveSharedEventDeadline() async throws {
        let world = await WP0008World.make()
        let deadlineEvent = await world.seedEvent("WP8 Abgabe Seminararbeit", T.dec(11, 12), T.dec(11, 13))
        let member = await world.seedReminder("WP8 Literatur ordnen", due: T.dueDay(10))
        var deadline = try await world.record(deadlineEvent.key)
        let task = try await world.record(member.key)
        deadline.isDeadline = true
        try await world.put([
            deadline,
            DeadlineLink(id: WP0008IDs.fixed(23), deadlineItemID: deadline.id, taskItemID: task.id),
        ])
        try await world.refresh()
        let remindersBefore = await world.apple.storedReminders()
        let writesBefore = await world.apple.writeCount()

        var patch = EventPatch()
        patch.start = .set(T.dec(14, 12))
        patch.end = .set(T.dec(14, 13))
        try await world.ops.updateEvent(.record(deadline.id), patch, span: .thisOccurrence)

        #expect(await world.apple.writeCount() == writesBefore + 1)
        #expect(await world.apple.storedReminders() == remindersBefore)
        let event = try #require(await world.apple.storedEvents().first)
        #expect(event.start == T.dec(14, 12))
        #expect(event.end == T.dec(14, 13))
        let snapshot = try await world.refresh()
        #expect(WP0008World.item(.record(task.id), in: snapshot)?.deadline == .record(deadline.id))
    }
}
