import Foundation
import Testing
import MaatCore
import MaatFakes

/// Zu testendes Verhalten 11–16 im Snapshot: Bereiche, Mehrfachzuordnung, Checkliste, Unteraufgaben, Frist,
/// Kanban mit Blockern; dazu Serie, Vormerkung und Schätzung.
@Suite("WP_0005 Abgeleitete Beziehungen im Snapshot", .timeLimit(.minutes(1)))
struct WP0005RelationsTests {

    // MARK: 11 Bereich über Quelle

    @Test("Neuer Eintrag in einer verknüpften Liste bzw. einem verknüpften Kalender gehört ohne Zutun zum Bereich")
    func areaBySource() async throws {
        let world = await WP0005World()
        let area = try await world.area("Databases")
        try await world.source(area, calendarID: "liste-a", entity: .reminder)
        try await world.source(area, calendarID: "kal-a", entity: .event)
        _ = try await world.engine.refresh()

        let task = await world.reminder("Übung 3", list: "liste-a")
        let lecture = await world.event("Vorlesung", calendar: "kal-a")
        let other = await world.reminder("Einkaufen", list: "liste-b")
        let snapshot = try await world.engine.refresh()

        #expect(snapshot.wp0005Item(.apple(task.key))?.areaIDs == [area.id])
        #expect(snapshot.wp0005Item(.apple(lecture.key))?.areaIDs == [area.id])
        #expect(snapshot.wp0005Item(.apple(other.key))?.areaIDs == [])
        #expect(try await world.store.all(ItemRecord.self).isEmpty)
        let overview = Projections.overview(areaIDs: [area.id], in: snapshot)
        #expect(overview.tasks.map(\.id) == [.apple(task.key)])
        #expect(overview.events.map(\.id) == [.apple(lecture.key)])
    }

    // MARK: 12 Mehrfachzuordnung (P3)

    @Test("Mehrfachzuordnung: Eintrag in zwei Bereichen; kombinierte Übersicht und Kanban zählen ihn einmal")
    func multipleAreasCountOnce() async throws {
        let world = await WP0005World()
        let uni = try await world.area("Uni")
        let databases = try await world.area("Databases", sortIndex: 1)
        try await world.source(uni, calendarID: "liste-a", entity: .reminder)
        let shared = await world.reminder("Übung 3", list: "liste-a")
        let uniOnly = await world.reminder("Skript lesen", list: "liste-a")
        let done = await world.reminder("Übung 2", list: "liste-a")
        await world.complete(done.key, at: WP0005Time.adding(days: -2, to: WP0005Time.now))
        let sharedRecord = try await world.link(shared.key, title: "Übung 3")
        try await world.assign(sharedRecord, to: databases)
        try await world.book(sharedRecord, minutes: 35)

        let snapshot = try await world.engine.refresh()

        let item = try #require(snapshot.wp0005Item(.record(sharedRecord.id)))
        #expect(item.areaIDs == [uni.id, databases.id])

        let combined = Projections.overview(areaIDs: [uni.id, databases.id], in: snapshot)
        #expect(combined.tasks.filter { $0.id == .record(sharedRecord.id) }.count == 1)
        #expect(Set(combined.tasks.map(\.id)) == [.record(sharedRecord.id), .apple(uniOnly.key), .apple(done.key)])
        #expect(combined.tasks.count == 3)
        #expect(combined.openTaskCount == 2)
        #expect(combined.bookedSeconds == (try await world.ledgerSeconds(sharedRecord.id)))

        #expect(Projections.overview(areaIDs: [uni.id], in: snapshot).openTaskCount == 2)
        #expect(Projections.overview(areaIDs: [databases.id], in: snapshot).openTaskCount == 1)

        let board = Projections.kanban(areaIDs: [uni.id, databases.id], in: snapshot)
        let all = board.open + board.inProgress + board.blocked + board.done
        #expect(all.filter { $0.id == .record(sharedRecord.id) }.count == 1)
        #expect(all.count == 3)
        let databasesBoard = Projections.kanban(areaIDs: [databases.id], in: snapshot)
        #expect((databasesBoard.open + databasesBoard.inProgress + databasesBoard.blocked + databasesBoard.done)
            .map(\.id) == [.record(sharedRecord.id)])
    }

    // MARK: 13 Checkliste und Blöcke

    @Test("Checkliste und Blöcke stimmen überein; dieselbe Aufgabe in zwei Blöcken")
    func checklistAndBlocks() async throws {
        let world = await WP0005World()
        let mondayBlock = await world.event("Lernblock Mo", start: WP0005Time.date(2026, 12, 7, 14))
        let tuesdayBlock = await world.event("Lernblock Di", start: WP0005Time.date(2026, 12, 8, 14))
        let first = await world.reminder("Übung 3")
        let second = await world.reminder("Skript lesen")
        let mondayRecord = try await world.link(mondayBlock.key, title: "Lernblock Mo", isWorkBlock: true)
        let tuesdayRecord = try await world.link(tuesdayBlock.key, title: "Lernblock Di", isWorkBlock: true)
        let firstRecord = try await world.link(first.key, title: "Übung 3")
        let secondRecord = try await world.link(second.key, title: "Skript lesen")
        try await world.put([
            BlockTask(id: world.ids.next(), blockItemID: mondayRecord.id, taskItemID: secondRecord.id, sortIndex: 1),
            BlockTask(id: world.ids.next(), blockItemID: mondayRecord.id, taskItemID: firstRecord.id, sortIndex: 0),
            BlockTask(id: world.ids.next(), blockItemID: tuesdayRecord.id, taskItemID: firstRecord.id, sortIndex: 0),
        ])

        let snapshot = try await world.engine.refresh()

        let monday = try #require(snapshot.wp0005Item(.record(mondayRecord.id)))
        let tuesday = try #require(snapshot.wp0005Item(.record(tuesdayRecord.id)))
        let firstItem = try #require(snapshot.wp0005Item(.record(firstRecord.id)))
        let secondItem = try #require(snapshot.wp0005Item(.record(secondRecord.id)))
        #expect(monday.isWorkBlock)
        #expect(monday.checklist == [.record(firstRecord.id), .record(secondRecord.id)])
        #expect(tuesday.checklist == [.record(firstRecord.id)])
        #expect(Set(firstItem.blocks) == [.record(mondayRecord.id), .record(tuesdayRecord.id)])
        #expect(firstItem.blocks.count == 2)
        #expect(secondItem.blocks == [.record(mondayRecord.id)])
        #expect(monday.progress == ItemProgress(done: 0, total: 2))

        await world.complete(second.key)
        let after = try await world.engine.refresh()
        #expect(after.wp0005Item(.record(mondayRecord.id))?.progress == ItemProgress(done: 1, total: 2))
        #expect(after.wp0005Item(.record(tuesdayRecord.id))?.progress == ItemProgress(done: 0, total: 1))
    }

    // MARK: 14 Unteraufgaben (P4)

    @Test("Unteraufgaben: progress zählt erledigte; alle erledigt ergibt vollen Fortschritt, die Elternaufgabe bleibt offen")
    func subtaskProgress() async throws {
        let world = await WP0005World()
        let parent = await world.reminder("Projekt abgeben")
        let tests = await world.reminder("Tests bearbeiten")
        let report = await world.reminder("Bericht schreiben")
        let parentRecord = try await world.link(parent.key, title: "Projekt abgeben")
        let testsRecord = try await world.link(tests.key, title: "Tests bearbeiten", parentID: parentRecord.id)
        let reportRecord = try await world.link(report.key, title: "Bericht schreiben", parentID: parentRecord.id)

        let snapshot = try await world.engine.refresh()
        let parentItem = try #require(snapshot.wp0005Item(.record(parentRecord.id)))
        #expect(Set(parentItem.children) == [.record(testsRecord.id), .record(reportRecord.id)])
        #expect(parentItem.children.count == 2)
        #expect(parentItem.progress == ItemProgress(done: 0, total: 2))
        #expect(snapshot.wp0005Item(.record(testsRecord.id))?.parent == .record(parentRecord.id))
        #expect(snapshot.wp0005Item(.record(reportRecord.id))?.parent == .record(parentRecord.id))
        #expect(parentItem.parent == nil)

        await world.complete(tests.key)
        let partial = try await world.engine.refresh()
        #expect(partial.wp0005Item(.record(parentRecord.id))?.progress == ItemProgress(done: 1, total: 2))

        await world.complete(report.key)
        let full = try await world.engine.refresh()
        let finished = try #require(full.wp0005Item(.record(parentRecord.id)))
        #expect(finished.progress == ItemProgress(done: 2, total: 2))
        #expect(finished.reminder?.isCompleted == false)
        #expect(finished.kanban != .done)
        #expect(try await world.apple.reminder(for: parent.key)?.isCompleted == false)
        #expect(await world.apple.writeCount() == 0)
    }

    // MARK: 15 Gemeinsame Frist

    @Test("Gemeinsame Frist: deadline der Aufgaben und deadlineMembers stimmen überein; ein Kalendertermin ist Frist")
    func sharedDeadline() async throws {
        let world = await WP0005World()
        let submission = await world.event("Projektabgabe", start: WP0005Time.date(2026, 12, 11, 12), minutes: 0)
        let first = await world.reminder("Tests bearbeiten")
        let second = await world.reminder("Bericht schreiben")
        let unrelated = await world.reminder("Einkaufen")
        let deadlineRecord = try await world.link(submission.key, title: "Projektabgabe", isDeadline: true)
        let firstRecord = try await world.link(first.key, title: "Tests bearbeiten")
        let secondRecord = try await world.link(second.key, title: "Bericht schreiben")
        try await world.put([
            DeadlineLink(id: world.ids.next(), deadlineItemID: deadlineRecord.id, taskItemID: firstRecord.id),
            DeadlineLink(id: world.ids.next(), deadlineItemID: deadlineRecord.id, taskItemID: secondRecord.id),
        ])

        let snapshot = try await world.engine.refresh()

        let deadline = try #require(snapshot.wp0005Item(.record(deadlineRecord.id)))
        #expect(deadline.entity == .event)
        #expect(deadline.isDeadline)
        #expect(Set(deadline.deadlineMembers) == [.record(firstRecord.id), .record(secondRecord.id)])
        #expect(deadline.deadlineMembers.count == 2)
        #expect(snapshot.wp0005Item(.record(firstRecord.id))?.deadline == .record(deadlineRecord.id))
        #expect(snapshot.wp0005Item(.record(secondRecord.id))?.deadline == .record(deadlineRecord.id))
        #expect(snapshot.wp0005Item(.apple(unrelated.key))?.deadline == nil)
        #expect(snapshot.wp0005Item(.record(firstRecord.id))?.isDeadline == false)
    }

    // MARK: 16 Kanban im Snapshot

    @Test("Kanban: Vormerkung allein bleibt «Offen»; Termine haben keine Spalte")
    func earmarkAloneStaysOpen() async throws {
        let world = await WP0005World()
        let task = await world.reminder("Übung 3")
        let lecture = await world.event("Vorlesung")
        let record = try await world.link(task.key, title: "Übung 3")
        try await world.put([
            Earmark(id: world.ids.next(), itemID: record.id, day: DayKey(year: 2026, month: 12, day: 7)),
            Earmark(id: world.ids.next(), itemID: record.id, day: DayKey(year: 2026, month: 12, day: 9)),
            Estimate(id: world.ids.next(), itemID: record.id, totalMinutes: 90),
        ])

        let snapshot = try await world.engine.refresh()

        let item = try #require(snapshot.wp0005Item(.record(record.id)))
        #expect(item.kanban == .open)
        #expect(Set(item.earmarks) == [DayKey(year: 2026, month: 12, day: 7), DayKey(year: 2026, month: 12, day: 9)])
        #expect(item.earmarks.count == 2)
        #expect(item.estimateMinutes == 90)
        #expect(snapshot.wp0005Item(.apple(lecture.key))?.kanban == nil)
    }

    @Test("Kanban: offene Voraussetzung blockt mit Titel; begonnen trotz Blocker «In Arbeit» mit sichtbarem Blocker")
    func blockedAndStartedAnyway() async throws {
        let world = await WP0005World()
        let prerequisite = await world.reminder("Daten beschaffen")
        let blocked = await world.reminder("Auswertung")
        let started = await world.reminder("Bericht")
        let prerequisiteRecord = try await world.link(prerequisite.key, title: "Daten beschaffen")
        let blockedRecord = try await world.link(blocked.key, title: "Auswertung")
        let startedRecord = try await world.link(started.key, title: "Bericht",
                                                 startedAt: WP0005Time.adding(days: -1, to: WP0005Time.now))
        try await world.put([
            Dependency(id: world.ids.next(), blockedItemID: blockedRecord.id, prerequisiteItemID: prerequisiteRecord.id),
            Dependency(id: world.ids.next(), blockedItemID: startedRecord.id, prerequisiteItemID: prerequisiteRecord.id),
        ])
        await world.rename(prerequisite.key, to: "Daten beschaffen (Server)")

        let snapshot = try await world.engine.refresh()

        let expectedBlocker = Blocker(prerequisite: .record(prerequisiteRecord.id), title: "Daten beschaffen (Server)")
        let blockedItem = try #require(snapshot.wp0005Item(.record(blockedRecord.id)))
        #expect(blockedItem.kanban == .blocked)
        #expect(blockedItem.blockers == [expectedBlocker])
        let startedItem = try #require(snapshot.wp0005Item(.record(startedRecord.id)))
        #expect(startedItem.kanban == .inProgress)
        #expect(startedItem.blockers == [expectedBlocker])
        let prerequisiteItem = try #require(snapshot.wp0005Item(.record(prerequisiteRecord.id)))
        #expect(prerequisiteItem.kanban == .open)
        #expect(prerequisiteItem.blockers.isEmpty)
    }

    @Test("Kanban: erledigte Voraussetzung blockt nicht mehr, die Spalte folgt dem Fortschritt")
    func completedPrerequisiteUnblocks() async throws {
        let world = await WP0005World()
        let prerequisite = await world.reminder("Daten beschaffen")
        let notStarted = await world.reminder("Auswertung")
        let started = await world.reminder("Bericht")
        let prerequisiteRecord = try await world.link(prerequisite.key, title: "Daten beschaffen")
        let notStartedRecord = try await world.link(notStarted.key, title: "Auswertung")
        let startedRecord = try await world.link(started.key, title: "Bericht",
                                                 startedAt: WP0005Time.adding(days: -1, to: WP0005Time.now))
        try await world.put([
            Dependency(id: world.ids.next(), blockedItemID: notStartedRecord.id, prerequisiteItemID: prerequisiteRecord.id),
            Dependency(id: world.ids.next(), blockedItemID: startedRecord.id, prerequisiteItemID: prerequisiteRecord.id),
        ])
        await world.complete(prerequisite.key)

        let snapshot = try await world.engine.refresh()

        #expect(snapshot.wp0005Item(.record(notStartedRecord.id))?.kanban == .open)
        #expect(snapshot.wp0005Item(.record(notStartedRecord.id))?.blockers == [])
        #expect(snapshot.wp0005Item(.record(startedRecord.id))?.kanban == .inProgress)
        #expect(snapshot.wp0005Item(.record(startedRecord.id))?.blockers == [])
        #expect(snapshot.wp0005Item(.record(prerequisiteRecord.id))?.kanban == .done)
    }

    @Test("Kanban: gelöschte Voraussetzung blockt nicht; erledigt bleibt «Erledigt» trotz offener Voraussetzung")
    func deletedPrerequisiteAndDone() async throws {
        let world = await WP0005World()
        let gone = await world.reminder("Altes Vorhaben")
        let open = await world.reminder("Daten beschaffen")
        let task = await world.reminder("Auswertung")
        let finished = await world.reminder("Übung 2")
        let goneRecord = try await world.link(gone.key, title: "Altes Vorhaben")
        let openRecord = try await world.link(open.key, title: "Daten beschaffen")
        let taskRecord = try await world.link(task.key, title: "Auswertung")
        let finishedRecord = try await world.link(finished.key, title: "Übung 2")
        try await world.put([
            Dependency(id: world.ids.next(), blockedItemID: taskRecord.id, prerequisiteItemID: goneRecord.id),
            Dependency(id: world.ids.next(), blockedItemID: finishedRecord.id, prerequisiteItemID: openRecord.id),
        ])
        _ = try await world.engine.refresh()
        await world.apple.externalDelete(gone.key)
        await world.complete(finished.key)
        _ = try await world.engine.refresh()
        // Löschung erst nach Bestätigung durch ein späteres Laden (E15).
        world.clock.advance(60)

        let snapshot = try await world.engine.refresh()

        #expect(snapshot.wp0005History(.record(goneRecord.id)) != nil)
        #expect(snapshot.wp0005Item(.record(taskRecord.id))?.kanban == .open)
        #expect(snapshot.wp0005Item(.record(taskRecord.id))?.blockers == [])
        #expect(snapshot.wp0005Item(.record(finishedRecord.id))?.kanban == .done)
    }

    // MARK: Serie aus dem Datensatz

    @Test("series aus der RecurringSeries des Datensatzes; native Regel ohne Serie als .calendar(regel)")
    func seriesInfo() async throws {
        let world = await WP0005World()
        let laundry = await world.reminder("Wäsche machen", due: DueDate(date: WP0005Time.startOfDay(2026, 12, 9), hasTime: false))
        let weekly = RecurrenceRule(frequency: .weekly, interval: 1, weekdays: nil, endDate: nil, occurrenceCount: nil)
        let trash = await world.apple.externalCreateReminder(ReminderDraft(
            calendarID: "liste-a", title: "Abfall rausstellen",
            due: DueDate(date: WP0005Time.startOfDay(2026, 12, 8), hasTime: false), priority: 0, notes: nil,
            recurrence: weekly
        ))
        let plain = await world.reminder("Einkaufen")
        let seriesID = world.ids.next()
        let laundryRecord = try await world.link(laundry.key, title: "Wäsche machen", seriesID: seriesID)
        let recurrence = TaskRecurrence.afterCompletion(RecurrenceInterval(value: 1, unit: .weekly))
        try await world.put([RecurringSeries(id: seriesID, recurrence: recurrence, currentItemID: laundryRecord.id)])

        let snapshot = try await world.engine.refresh()

        #expect(snapshot.wp0005Item(.record(laundryRecord.id))?.series == SeriesInfo(seriesID: seriesID, recurrence: recurrence))
        #expect(snapshot.wp0005Item(.apple(trash.key))?.series == SeriesInfo(seriesID: nil, recurrence: .calendar(weekly)))
        #expect(snapshot.wp0005Item(.apple(plain.key))?.series == nil)
    }
}

/// Zu testendes Verhalten 16: jede Zeile der Kanban-Tabelle als reine Regel (L14).
@Suite("WP_0005 KanbanRules", .timeLimit(.minutes(1)))
struct WP0005KanbanRulesTests {
    private static let started: Date = WP0005Time.date(2026, 12, 6, 9)

    @Test("Erledigt hat Vorrang vor Voraussetzung und Beginn")
    func doneWins() {
        for hasOpenPrerequisite in [false, true] {
            for startedAt in [nil, Self.started] as [Date?] {
                #expect(KanbanRules.column(isCompleted: true, hasOpenPrerequisite: hasOpenPrerequisite,
                                           startedAt: startedAt) == .done)
            }
        }
    }

    @Test("Offene Voraussetzung und nicht begonnen: Geblockt")
    func blocked() {
        #expect(KanbanRules.column(isCompleted: false, hasOpenPrerequisite: true, startedAt: nil) == .blocked)
    }

    @Test("Offene Voraussetzung, trotzdem begonnen: In Arbeit")
    func blockedButStarted() {
        #expect(KanbanRules.column(isCompleted: false, hasOpenPrerequisite: true, startedAt: Self.started) == .inProgress)
    }

    @Test("Begonnen ohne Voraussetzung: In Arbeit")
    func started() {
        #expect(KanbanRules.column(isCompleted: false, hasOpenPrerequisite: false, startedAt: Self.started) == .inProgress)
    }

    @Test("Nicht begonnen, keine offene Voraussetzung: Offen")
    func open() {
        #expect(KanbanRules.column(isCompleted: false, hasOpenPrerequisite: false, startedAt: nil) == .open)
    }
}
