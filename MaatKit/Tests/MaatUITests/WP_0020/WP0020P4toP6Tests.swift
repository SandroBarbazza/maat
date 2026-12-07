import Foundation
import Testing
import MaatCore
import MaatFakes
import MaatUI

/// `.overlap` mit diesem Titel und `isFixed == true`.
func wp0020HasFixedOverlap(_ conflicts: [Conflict], title: String) -> Bool {
    conflicts.contains { conflict in
        if case .overlap(let conflictTitle, _, let isFixed) = conflict {
            return conflictTitle == title && isFixed
        }
        return false
    }
}

@Suite("WP_0020 Szenarien P4–P6")
@MainActor
struct WP0020P4toP6Tests {
    // P4: Gemeinsame Frist von Freitag auf Montag: Mittwochsblock und eigene Donnerstagsfälligkeit
    // bleiben unverändert. Abhaken der letzten Unteraufgabe zeigt vollen Fortschritt; die Abgabe ist
    // erst nach eigenem Abhaken erledigt.
    @Test("P4 Frist und Checkliste", .timeLimit(.minutes(1)))
    func p4DeadlineAndChecklist() async throws {
        let world = try await WP0020World.make()
        await world.expectNoModel()
        let writing = world.environment.writing
        let study = WP0020World.studyList.id

        let submission = try await world.task(
            "Projektabgabe Bericht", list: study, due: try WP0020Time.dayDue(2026, 12, 11), isDeadline: true
        )
        let sources = try await world.task("Quellen sammeln", list: study)
        let report = try await world.task("Bericht schreiben", list: study, due: try WP0020Time.dayDue(2026, 12, 10))
        try await writing.setParent(sources, parent: submission)
        try await writing.setParent(report, parent: submission)
        try await writing.setDeadline(task: sources, deadline: submission)
        try await writing.setDeadline(task: report, deadline: submission)
        let blockStart = try WP0020Time.at(2026, 12, 9, 14, 0)
        let blockEnd = try WP0020Time.at(2026, 12, 9, 16, 0)
        _ = try await writing.createEvent(EventPlanDraft(
            title: "Schreibblock",
            start: blockStart,
            end: blockEnd,
            isAllDay: false,
            isWorkBlock: true,
            tasks: [report]
        ))
        try await world.load()

        // Gemeinsame Frist von Freitag auf Montag, über den Editor.
        let editor = EditorModel(request: .edit(submission), environment: world.environment, navigation: world.navigation)
        await editor.load()
        let friday = try WP0020Time.dayDue(2026, 12, 11)
        #expect(editor.due == friday)
        editor.due = try WP0020Time.dayDue(2026, 12, 14)
        #expect(await editor.save())
        var snapshot = try await world.load()

        let monday = try WP0020Time.dayDue(2026, 12, 14)
        #expect(try WP0020World.item(submission, in: snapshot).reminder?.due == monday)
        #expect(await world.storedReminders(titled: "Projektabgabe Bericht").first?.due == monday)
        let blocks = await world.storedEvents(titled: "Schreibblock")
        #expect(blocks.count == 1)
        #expect(blocks.first?.start == blockStart)
        #expect(blocks.first?.end == blockEnd)
        let thursday = try WP0020Time.dayDue(2026, 12, 10)
        #expect(await world.storedReminders(titled: "Bericht schreiben").first?.due == thursday)
        #expect(try WP0020World.item(report, in: snapshot).reminder?.due == thursday)
        #expect(try WP0020World.item(report, in: snapshot).deadline == submission)

        // Unteraufgaben abhaken (Kanban), die Abgabe bleibt offen.
        let kanban = KanbanModel(environment: world.environment, navigation: world.navigation)
        kanban.apply(snapshot)
        await kanban.toggleCompleted(sources)
        #expect(kanban.errorMessage == nil)
        snapshot = try await world.load()
        kanban.apply(snapshot)
        await kanban.toggleCompleted(report)
        #expect(kanban.errorMessage == nil)
        snapshot = try await world.load()

        let parent = try WP0020World.item(submission, in: snapshot)
        #expect(parent.progress == ItemProgress(done: 2, total: 2))
        #expect(parent.reminder?.isCompleted == false)
        #expect(await world.storedReminders(titled: "Projektabgabe Bericht").first?.isCompleted == false)

        // Erst das eigene Abhaken erledigt die Abgabe.
        kanban.apply(snapshot)
        await kanban.toggleCompleted(submission)
        #expect(kanban.errorMessage == nil)
        snapshot = try await world.load()
        #expect(await world.storedReminders(titled: "Projektabgabe Bericht").first?.isCompleted == true)
        let done = try #require((snapshot.items + snapshot.history).first { $0.id == submission })
        #expect(done.reminder?.isCompleted == true)
    }

    // P5: Aufgabe aus einem Bereich ohne Zielliste landet in der Standardliste und im Bereich. Der
    // Editor für einen neuen Block hat keine vorbelegten Zeiten. Verschieben in einen Termin eines
    // fixen Kalenders: Konflikt gemeldet, der feste Termin steht nicht in den Änderungen, nach
    // Bestätigung ist er unverändert.
    @Test("P5 Erstellen und Umplanen", .timeLimit(.minutes(1)))
    func p5CreateAndReschedule() async throws {
        let lectureStart = try WP0020Time.at(2026, 12, 8, 10, 0)
        let lectureEnd = try WP0020Time.at(2026, 12, 8, 12, 0)
        let world = try await WP0020World.make { apple in
            _ = await apple.externalCreateEvent(EventDraft(
                calendarID: WP0020World.lectureCalendar.id,
                title: "Vorlesung Analysis",
                start: lectureStart,
                end: lectureEnd,
                isAllDay: false
            ))
        }
        await world.expectNoModel()
        let area = try await world.makeArea("Sprachkurs")
        #expect(area.targetListID == nil)
        try await world.load()

        // Aufgabe aus dem Bereich anlegen (Editor mit Bereich als Ausgangswert).
        let taskEditor = EditorModel(
            request: .newTask(NewTaskSeed(areaID: area.id)), environment: world.environment, navigation: world.navigation
        )
        await taskEditor.load()
        #expect(taskEditor.areaIDs == [area.id])
        taskEditor.title = "Vokabeln lernen"
        #expect(await taskEditor.save())
        let stored = await world.storedReminders(titled: "Vokabeln lernen")
        #expect(stored.count == 1)
        #expect(stored.first?.key.calendarID == WP0020World.inbox.id)
        var snapshot = try await world.load()
        let created = try #require(WP0020World.items(titled: "Vokabeln lernen", in: snapshot).first)
        #expect(created.areaIDs.contains(area.id))

        // Neuer Block aus der Woche ohne Geste: keine vorbelegten Zeiten.
        let week = WeekModel(environment: world.environment, navigation: world.navigation)
        week.apply(snapshot)
        week.newEvent(start: nil, minutes: nil)
        guard case .editor(let request)? = world.navigation.sheet else {
            Issue.record("Kein Editor geöffnet")
            return
        }
        world.navigation.dismissSheet()
        let blockEditor = EditorModel(request: request, environment: world.environment, navigation: world.navigation)
        await blockEditor.load()
        blockEditor.title = "Lernblock"
        blockEditor.isWorkBlock = true
        #expect(blockEditor.start == nil)
        #expect(blockEditor.end == nil)
        #expect(!blockEditor.canSave)

        // Block in die Vorlesung (fixer Kalender) verschieben.
        try await world.environment.writing.setCalendarFixed(calendarID: WP0020World.lectureCalendar.id, true)
        let block = try await world.environment.writing.createEvent(EventPlanDraft(
            title: "Lernblock",
            start: try WP0020Time.at(2026, 12, 8, 14, 0),
            end: try WP0020Time.at(2026, 12, 8, 15, 0),
            isAllDay: false,
            isWorkBlock: true,
            tasks: [created.id]
        ))
        snapshot = try await world.load()
        let lecture = try #require(WP0020World.items(titled: "Vorlesung Analysis", in: snapshot).first)
        week.apply(snapshot)
        week.requestMove(block, toStart: try WP0020Time.at(2026, 12, 8, 10, 30))
        guard case .reschedule(let move)? = world.navigation.sheet else {
            Issue.record("Keine Umplanung geöffnet")
            return
        }
        let reschedule = RescheduleModel(request: move, environment: world.environment, navigation: world.navigation)
        await reschedule.load()
        let plan = try #require(reschedule.plan)
        #expect(wp0020HasFixedOverlap(plan.conflicts, title: "Vorlesung Analysis"))
        #expect(!plan.changes.contains { $0.item == lecture.id || $0.title == "Vorlesung Analysis" })

        await reschedule.confirm()
        let lectures = await world.storedEvents(titled: "Vorlesung Analysis")
        #expect(lectures.count == 1)
        #expect(lectures.first?.start == lectureStart)
        #expect(lectures.first?.end == lectureEnd)
        #expect(lectures.first?.key.calendarID == WP0020World.lectureCalendar.id)
    }

    // P6: Wöchentlich am Dienstag über den Editor angelegt: native Regel im Apple-Bestand. Abhaken
    // von aussen: nächstes Vorkommen mit eigener Fälligkeit im selben Bereich. Abhaken über maat:
    // genau eine offene Erinnerung der Serie im Apple-Bestand. Beide `ReminderRollMode`.
    @Test(
        "P6 Wiederkehrende Erinnerung",
        .timeLimit(.minutes(1)),
        arguments: [ReminderRollMode.spawnsNext, ReminderRollMode.advancesInPlace]
    )
    func p6RecurringReminder(mode: ReminderRollMode) async throws {
        let title = "Abfall rausstellen"
        let world = try await WP0020World.make(rollMode: mode)
        await world.expectNoModel()
        let area = try await world.makeArea("Haushalt", targetListID: WP0020World.homeList.id)
        try await world.load()

        let editor = EditorModel(
            request: .newTask(NewTaskSeed(areaID: area.id)), environment: world.environment, navigation: world.navigation
        )
        await editor.load()
        editor.title = title
        editor.due = try WP0020Time.dayDue(2026, 12, 8)
        var choice = editor.recurrence
        choice.mode = .calendar
        choice.frequency = .weekly
        choice.interval = 1
        choice.weekdays = [3]
        editor.recurrence = choice
        #expect(editor.validationMessage == nil)
        #expect(await editor.save())

        let created = await world.storedReminders(titled: title).filter { !$0.isCompleted }
        #expect(created.count == 1)
        let first = try #require(created.first)
        #expect(first.recurrence?.frequency == .weekly)
        #expect(first.recurrence?.interval == 1)
        #expect(first.recurrence?.weekdays == [3])
        try await world.load()

        // Dieses Vorkommen in Apple abhaken.
        world.clock.set(try WP0020Time.at(2026, 12, 8, 19, 0))
        var outside = ReminderPatch()
        outside.isCompleted = .set(true)
        outside.completionDate = .set(world.clock.now())
        await world.apple.externalUpdateReminder(first.key, outside)
        var snapshot = try await world.load()

        let nextDue = try WP0020Time.dayDue(2026, 12, 15)
        let open = snapshot.items.filter { $0.title == title && $0.reminder?.isCompleted == false }
        #expect(open.count == 1)
        let next = try #require(open.first)
        #expect(next.reminder?.due == nextDue)
        #expect(next.areaIDs.contains(area.id))

        // Umgekehrter Weg: über maat abhaken.
        let kanban = KanbanModel(environment: world.environment, navigation: world.navigation)
        kanban.apply(snapshot)
        await kanban.toggleCompleted(next.id)
        #expect(kanban.errorMessage == nil)
        snapshot = try await world.load()
        let stillOpen = await world.storedReminders(titled: title).filter { !$0.isCompleted }
        #expect(stillOpen.count == 1)
        #expect(snapshot.items.filter { $0.title == title && $0.reminder?.isCompleted == false }.count == 1)
    }
}
