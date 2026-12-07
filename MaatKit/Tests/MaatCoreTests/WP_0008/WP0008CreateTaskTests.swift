import Foundation
import Testing
import MaatCore
import MaatFakes

/// v1/WP_0008 — `createTask`: Ziel nach L34, immer ein `ItemRecord`, Bereich, maat-Felder, Wiederholung,
/// alle maat-Daten in einem `apply`.
@Suite("WP_0008 Aufgaben anlegen")
struct WP0008CreateTaskTests {
    private typealias T = WP0008Time
    private typealias C = WP0008Calendars

    // MARK: Fall 1 (P5) — Ziel und Bereich

    @Test("Bereich ohne Zielliste: Erinnerung in der Apple-Standardliste, Aufgabe gehört zum Bereich")
    func areaWithoutTargetListUsesDefaultList() async throws {
        let world = await WP0008World.make()
        let area = try await world.seedArea("WP8 Datenbanken", id: WP0008IDs.fixed(1))

        let id = try await world.ops.createTask(TaskDraft(
            title: "WP8 Übungsblatt abgeben", priority: 0, areaID: area.id, isDeadline: false
        ))

        let recordID = try #require(id.wp0008RecordID, "createTask liefert .record(id)")
        let reminders = await world.apple.storedReminders()
        #expect(reminders.count == 1)
        let reminder = try #require(reminders.first)
        #expect(reminder.title == "WP8 Übungsblatt abgeben")
        #expect(reminder.key.calendarID == C.list.id)

        let record = try #require(try await world.itemRecord(recordID))
        #expect(record.ref.localID == reminder.key.localID)
        #expect(record.ref.entity == .reminder)

        let assignments = try await world.store.all(AreaAssignment.self)
        #expect(assignments.count == 1)
        #expect(assignments.first?.areaID == area.id)
        #expect(assignments.first?.itemID == recordID)

        let snapshot = try await world.refresh()
        let item = try #require(WP0008World.item(id, in: snapshot))
        #expect(item.entity == .reminder)
        #expect(item.calendarID == C.list.id)
        #expect(item.areaIDs == [area.id])
        #expect(await world.apple.writeCount() == 1)
    }

    @Test("Bereich mit Zielliste: Erinnerung in der Zielliste des Bereichs")
    func areaTargetListIsUsed() async throws {
        let world = await WP0008World.make()
        let area = try await world.seedArea("WP8 Statistik", id: WP0008IDs.fixed(2), targetList: C.areaList.id)

        let id = try await world.ops.createTask(TaskDraft(
            title: "WP8 Serie 4 rechnen", priority: 0, areaID: area.id, isDeadline: false
        ))

        let reminders = await world.apple.storedReminders()
        #expect(reminders.count == 1)
        #expect(reminders.first?.key.calendarID == C.areaList.id)
        let snapshot = try await world.refresh()
        let item = try #require(WP0008World.item(id, in: snapshot))
        #expect(item.calendarID == C.areaList.id)
        #expect(item.areaIDs.contains(area.id))
    }

    @Test("Ausdrückliche Liste im Entwurf hat Vorrang vor der Zielliste des Bereichs")
    func explicitListWins() async throws {
        let world = await WP0008World.make()
        let area = try await world.seedArea("WP8 Statistik", id: WP0008IDs.fixed(3), targetList: C.areaList.id)

        let id = try await world.ops.createTask(TaskDraft(
            title: "WP8 Formelblatt drucken", listID: C.otherList.id, priority: 0, areaID: area.id, isDeadline: false
        ))

        let reminders = await world.apple.storedReminders()
        #expect(reminders.count == 1)
        #expect(reminders.first?.key.calendarID == C.otherList.id)
        let snapshot = try await world.refresh()
        let item = try #require(WP0008World.item(id, in: snapshot))
        #expect(item.calendarID == C.otherList.id)
        #expect(item.areaIDs.contains(area.id), "Die Aufgabe gehört trotzdem zum Bereich, aus dem sie entstand")
    }

    // MARK: Fall 2 — ohne Bereich

    @Test("Ohne Bereich: Standardliste, Datensatz, aber keine Bereichszuordnung")
    func withoutAreaNoAssignment() async throws {
        let world = await WP0008World.make()

        let id = try await world.ops.createTask(TaskDraft(
            title: "WP8 Velo flicken", due: T.dueDay(9), priority: 1, notes: "WP8 Schlauch kaufen", isDeadline: false
        ))

        let recordID = try #require(id.wp0008RecordID, "createTask liefert immer .record(id)")
        #expect(try await world.itemRecord(recordID) != nil)
        let reminders = await world.apple.storedReminders()
        #expect(reminders.count == 1)
        let reminder = try #require(reminders.first)
        #expect(reminder.key.calendarID == C.list.id)
        #expect(reminder.due == T.dueDay(9))
        #expect(reminder.priority == 1)
        #expect(reminder.notes == "WP8 Schlauch kaufen")
        #expect(reminder.recurrence == nil)
        #expect(try await world.store.all(AreaAssignment.self).isEmpty)

        let snapshot = try await world.refresh()
        let item = try #require(WP0008World.item(id, in: snapshot))
        #expect(item.areaIDs.isEmpty)
        #expect(item.kanban == .open)
    }

    // MARK: Fall 3 — leerer Titel

    @Test("Leerer Titel: invalidInput, weder Erinnerung noch maat-Daten")
    func emptyTitleIsRejected() async throws {
        let world = await WP0008World.make()
        let area = try await world.seedArea("WP8 Datenbanken", id: WP0008IDs.fixed(4))
        try await world.refresh()
        let before = try await world.state()

        let error = await wp0008Error {
            _ = try await world.ops.createTask(TaskDraft(
                title: "", priority: 0, areaID: area.id, earmark: T.dayKey(8), estimateMinutes: 30, isDeadline: false
            ))
        }

        #expect(error?.wp0008IsInvalidInput == true, "erhalten: \(String(describing: error))")
        #expect(try await world.state() == before)
        #expect(await world.writes().isEmpty)
    }

    // MARK: maat-Felder des Entwurfs, ein apply

    @Test("Eltern, Frist, Vormerkung und Schätzung aus dem Entwurf: als maat-Daten, ein apply, eine Apple-Schreibung")
    func draftMaatFieldsInOneApply() async throws {
        let world = await WP0008World.make()
        let parentReminder = await world.seedReminder("WP8 Semesterprojekt")
        let deadlineReminder = await world.seedReminder("WP8 Abgabe Semesterprojekt", due: T.dueAt(11, 12))
        let parent = try await world.record(parentReminder.key)
        let deadline = try await world.record(deadlineReminder.key)
        let area = try await world.seedArea("WP8 Projekt", id: WP0008IDs.fixed(5))
        let appliesBefore = await world.applyCount()
        let writesBefore = await world.apple.writeCount()

        let id = try await world.ops.createTask(TaskDraft(
            title: "WP8 Tests schreiben", due: T.dueDay(10), priority: 0, areaID: area.id,
            parent: .record(parent.id), deadline: .record(deadline.id), earmark: T.dayKey(9),
            estimateMinutes: 45, isDeadline: false
        ))

        #expect(await world.applyCount() == appliesBefore + 1, "alle maat-Daten der Operation in einem apply")
        #expect(await world.apple.writeCount() == writesBefore + 1, "nur die neue Erinnerung wird geschrieben")
        #expect(await world.apple.storedReminders().count == 3, "die Frist erzeugt keine weitere Erinnerung")
        let writes = await world.writes()
        #expect(writes.count == 1)
        if case .createReminder(let draft)? = writes.first {
            #expect(draft.title == "WP8 Tests schreiben")
            #expect(draft.due == T.dueDay(10))
        } else {
            Issue.record("Erwartet war genau ein createReminder, erhalten: \(writes)")
        }

        let snapshot = try await world.refresh()
        let item = try #require(WP0008World.item(id, in: snapshot))
        #expect(item.parent == .record(parent.id))
        #expect(item.deadline == .record(deadline.id))
        #expect(item.earmarks == [T.dayKey(9)])
        #expect(item.estimateMinutes == 45)
        #expect(item.areaIDs == [area.id])
        #expect(item.reminder?.due == T.dueDay(10))
        let parentItem = try #require(WP0008World.item(.record(parent.id), in: snapshot))
        #expect(parentItem.children.contains(id))
        #expect(parentItem.reminder?.isCompleted == false)
        let deadlineItem = try #require(WP0008World.item(.record(deadline.id), in: snapshot))
        #expect(deadlineItem.deadlineMembers.contains(id))
        #expect(deadlineItem.reminder?.due == T.dueAt(11, 12))
    }

    @Test("isDeadline im Entwurf markiert den neuen Eintrag als Frist")
    func draftIsDeadline() async throws {
        let world = await WP0008World.make()

        let id = try await world.ops.createTask(TaskDraft(
            title: "WP8 Gemeinsame Abgabe", due: T.dueAt(11, 18), priority: 0, isDeadline: true
        ))

        let recordID = try #require(id.wp0008RecordID)
        let record = try #require(try await world.itemRecord(recordID))
        #expect(record.isDeadline)
        let snapshot = try await world.refresh()
        let item = try #require(WP0008World.item(id, in: snapshot))
        #expect(item.isDeadline)
        #expect(await world.apple.storedReminders().count == 1)
    }

    // MARK: Fall 24 — Wiederholung beim Anlegen

    @Test("«Nach Kalender»: native Regel in Apple und RecurringSeries mit aktuellem Vorkommen")
    func calendarRecurrenceSetsNativeRuleAndSeries() async throws {
        let world = await WP0008World.make()
        let rule = RecurrenceRule(frequency: .weekly, interval: 1, weekdays: [3])
        let appliesBefore = await world.applyCount()

        let id = try await world.ops.createTask(TaskDraft(
            title: "WP8 Karton rausstellen", due: T.dueDay(8), priority: 0, recurrence: .calendar(rule), isDeadline: false
        ))

        #expect(await world.applyCount() == appliesBefore + 1)
        let recordID = try #require(id.wp0008RecordID)
        let reminders = await world.apple.storedReminders()
        #expect(reminders.count == 1)
        #expect(reminders.first?.recurrence == rule)

        let series = try await world.store.all(RecurringSeries.self)
        #expect(series.count == 1)
        let entry = try #require(series.first)
        #expect(entry.recurrence == .calendar(rule))
        #expect(entry.currentItemID == recordID)
        #expect(entry.currentDue == T.dueDay(8))
        let record = try #require(try await world.itemRecord(recordID))
        #expect(record.seriesID == entry.id)

        let snapshot = try await world.refresh()
        let item = try #require(WP0008World.item(id, in: snapshot))
        #expect(item.series?.seriesID == entry.id)
        #expect(item.series?.recurrence == .calendar(rule))
    }

    @Test("«Ab Erledigung»: keine native Regel, aber RecurringSeries mit aktuellem Vorkommen")
    func afterCompletionRecurrenceHasNoNativeRule() async throws {
        let world = await WP0008World.make()
        let interval = RecurrenceInterval(value: 1, unit: .weekly)

        let id = try await world.ops.createTask(TaskDraft(
            title: "WP8 Wäsche machen", due: T.dueDay(7), priority: 0, recurrence: .afterCompletion(interval),
            isDeadline: false
        ))

        let recordID = try #require(id.wp0008RecordID)
        let reminders = await world.apple.storedReminders()
        #expect(reminders.count == 1)
        #expect(reminders.first?.recurrence == nil)

        let series = try await world.store.all(RecurringSeries.self)
        #expect(series.count == 1)
        let entry = try #require(series.first)
        #expect(entry.recurrence == .afterCompletion(interval))
        #expect(entry.currentItemID == recordID)
        #expect(entry.currentDue == T.dueDay(7))
        let record = try #require(try await world.itemRecord(recordID))
        #expect(record.seriesID == entry.id)

        let snapshot = try await world.refresh()
        let item = try #require(WP0008World.item(id, in: snapshot))
        #expect(item.series?.recurrence == .afterCompletion(interval))
    }
}
