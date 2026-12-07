import Foundation
import Testing
import MaatCore
import MaatFakes
import MaatUI

@Suite("WP_0013 EditorModel: Anlegen von Aufgaben und Terminen", .timeLimit(.minutes(1)))
@MainActor
struct WP0013CreateTests {
    private typealias F = WP0013Fixtures

    // Art und Modus

    @Test("Neue Aufgabe und neuer Termin: Art, Modus create, ohne Herkunft und ohne Schreibschutz")
    func kindAndModeForNewEntries() async {
        let task = WP0013Harness(.newTask(NewTaskSeed()))
        #expect(task.model.isLoaded == false)
        await task.model.load()
        #expect(task.model.isLoaded)
        #expect(task.model.kind == .task)
        #expect(task.model.mode == .create)
        #expect(task.model.originLabel == nil)
        #expect(task.model.original == nil)
        #expect(task.model.staleNotice == nil)
        #expect(task.model.isReadOnly == false)
        #expect(task.model.span == .thisOccurrence)

        let event = WP0013Harness(.newEvent(NewEventSeed(isWorkBlock: false, tasks: [])))
        await event.model.load()
        #expect(event.model.isLoaded)
        #expect(event.model.kind == .event)
        #expect(event.model.mode == .create)
        #expect(event.model.originLabel == nil)
        #expect(event.model.isReadOnly == false)
        #expect(event.model.isSeriesInstance == false)

        await settle()
        #expect(task.writing.calls.isEmpty)
        #expect(event.writing.calls.isEmpty)
        #expect(task.proposals.calls.isEmpty)
        #expect(event.proposals.calls.isEmpty)
    }

    // Fall 1

    @Test("Neue Aufgabe: save ruft createTask einmal mit Titel, Fälligkeit, Priorität und Notizen; Sheet schliesst")
    func newTaskSavesDraft() async {
        let harness = WP0013Harness(.newTask(NewTaskSeed()))
        await harness.model.load()
        harness.model.title = "Übung 3"
        harness.model.due = F.dueDay(10)
        harness.model.priority = 5
        harness.model.notes = "Kapitel 2"
        #expect(harness.model.canSave)

        let saved = await harness.model.save()

        #expect(saved)
        #expect(harness.writing.count(.createTask) == 1)
        let draft = harness.createdTasks.first
        #expect(draft?.title == "Übung 3")
        #expect(draft?.due == F.dueDay(10))
        #expect(draft?.priority == 5)
        #expect(draft?.notes == "Kapitel 2")
        #expect(draft?.recurrence == nil)
        #expect(draft?.listID == nil)
        #expect(harness.writing.count(.createEvent) == 0)
        #expect(harness.proposals.calls.isEmpty)
        #expect(harness.navigation.sheet == nil)
    }

    @Test("Neue Aufgabe mit leerem Titel: canSave false, save liefert false ohne Aufruf, Sheet bleibt offen")
    func emptyTitlePreventsSave() async {
        let harness = WP0013Harness(.newTask(NewTaskSeed(due: F.dueDay(10))))
        await harness.model.load()
        harness.model.title = ""
        harness.model.priority = 3

        #expect(harness.model.canSave == false)
        let saved = await harness.model.save()
        await settle()

        #expect(saved == false)
        #expect(harness.writing.calls.isEmpty)
        #expect(harness.isSheetOpen)
    }

    @Test("Ausgangswert der Aufgabe: Bereich, Elternaufgabe, Fälligkeit und Vormerkung stehen in Feldern und Entwurf")
    func taskSeedFillsFieldsAndDraft() async {
        let parent = F.task("Projektarbeit")
        let seed = NewTaskSeed(
            areaID: F.areaWithoutTarget.id, parent: parent.id, due: F.dueDay(11), earmark: F.day(9)
        )
        let harness = WP0013Harness(.newTask(seed), snapshot: F.snapshot(items: [parent]))
        await harness.model.load()

        #expect(harness.model.areaIDs == [F.areaWithoutTarget.id])
        #expect(harness.model.parent == parent.id)
        #expect(harness.model.due == F.dueDay(11))
        #expect(harness.model.earmark == F.day(9))
        #expect(harness.model.areas.map(\.id).contains(F.areaWithoutTarget.id))

        harness.model.title = "Tests schreiben"
        let saved = await harness.model.save()

        #expect(saved)
        #expect(harness.createdTasks.count == 1)
        let draft = harness.createdTasks.first
        #expect(draft?.areaID == F.areaWithoutTarget.id)
        #expect(draft?.parent == parent.id)
        #expect(draft?.due == F.dueDay(11))
        #expect(draft?.earmark == F.day(9))
    }

    @Test("Schätzung und Fristkennzeichen einer neuen Aufgabe stehen im Entwurf")
    func estimateAndDeadlineFlagInDraft() async {
        let harness = WP0013Harness(.newTask(NewTaskSeed()))
        await harness.model.load()
        harness.model.title = "Projektabgabe Statistik"
        harness.model.due = F.dueDay(11)
        harness.model.estimateMinutes = 120
        harness.model.isDeadline = true

        let saved = await harness.model.save()

        #expect(saved)
        #expect(harness.createdTasks.count == 1)
        #expect(harness.createdTasks.first?.estimateMinutes == 120)
        #expect(harness.createdTasks.first?.isDeadline == true)
    }

    // Fall 2

    @Test("Neuer Termin ohne Ausgangszeiten: Beginn und Ende leer, canSave false, kein Aufruf (P5)")
    func newEventWithoutSeedTimesHasNoTimes() async {
        let harness = WP0013Harness(.newEvent(NewEventSeed(isWorkBlock: true, tasks: [])))
        await harness.model.load()

        #expect(harness.model.start == nil)
        #expect(harness.model.end == nil)

        harness.model.title = "Lernblock"
        #expect(harness.model.start == nil)
        #expect(harness.model.end == nil)
        #expect(harness.model.canSave == false)

        let saved = await harness.model.save()
        await settle()

        #expect(saved == false)
        #expect(harness.model.start == nil)
        #expect(harness.model.end == nil)
        #expect(harness.writing.calls.isEmpty)
        #expect(harness.isSheetOpen)
    }

    @Test("Neuer Termin nur mit Beginn: canSave false, kein Aufruf, Ende bleibt leer")
    func newEventWithStartOnlyCannotSave() async {
        let harness = WP0013Harness(.newEvent(NewEventSeed(isWorkBlock: false, tasks: [])))
        await harness.model.load()
        harness.model.title = "Lerngruppe"
        harness.model.start = F.dec8(14)

        #expect(harness.model.end == nil)
        #expect(harness.model.canSave == false)
        let saved = await harness.model.save()
        await settle()

        #expect(saved == false)
        #expect(harness.writing.calls.isEmpty)
    }

    @Test("Neuer Termin mit Ausgangszeiten aus einer Geste: genau diese Werte, createEvent erhält sie unverändert")
    func newEventWithSeedTimesKeepsThem() async {
        let start = F.dec8(13, 15)
        let end = F.dec8(14, 45)
        let harness = WP0013Harness(.newEvent(NewEventSeed(start: start, end: end, isWorkBlock: false, tasks: [])))
        await harness.model.load()

        #expect(harness.model.start == start)
        #expect(harness.model.end == end)

        harness.model.title = "Lerngruppe"
        harness.model.location = "Bibliothek"
        #expect(harness.model.canSave)
        let saved = await harness.model.save()

        #expect(saved)
        #expect(harness.createdEvents.count == 1)
        let draft = harness.createdEvents.first
        #expect(draft?.title == "Lerngruppe")
        #expect(draft?.start == start)
        #expect(draft?.end == end)
        #expect(draft?.isAllDay == false)
        #expect(draft?.location == "Bibliothek")
        #expect(draft?.calendarID == nil)
        #expect(harness.writing.count(.createTask) == 0)
        #expect(harness.navigation.sheet == nil)
    }

    // Fall 3

    @Test("Ende vor Beginn: validationMessage gesetzt, canSave false, kein Aufruf")
    func endBeforeStartIsRejected() async {
        let harness = WP0013Harness(.newEvent(NewEventSeed(isWorkBlock: false, tasks: [])))
        await harness.model.load()
        harness.model.title = "Lerngruppe"
        harness.model.start = F.dec8(14)
        harness.model.end = F.dec8(13)

        #expect(harness.model.canSave == false)
        let saved = await harness.model.save()
        await settle()

        #expect(saved == false)
        #expect(harness.model.validationMessage != nil)
        #expect(harness.writing.calls.isEmpty)
        #expect(harness.isSheetOpen)
    }

    @Test("Gültige Zeiten nach einer ungültigen Eingabe: validationMessage weg, Speichern möglich")
    func validationClearsAfterCorrection() async {
        let harness = WP0013Harness(.newEvent(NewEventSeed(isWorkBlock: false, tasks: [])))
        await harness.model.load()
        harness.model.title = "Lerngruppe"
        harness.model.start = F.dec8(14)
        harness.model.end = F.dec8(13)
        #expect(harness.model.canSave == false)

        harness.model.end = F.dec8(15)

        #expect(harness.model.canSave)
        let saved = await harness.model.save()
        #expect(saved)
        #expect(harness.model.validationMessage == nil)
        #expect(harness.createdEvents.count == 1)
        #expect(harness.createdEvents.first?.end == F.dec8(15))
    }

    // Fall 4

    @Test("Ziel: Bereich ohne Zielliste nennt den Apple-Standard, createTask erhält listID nil (P5)")
    func areaWithoutTargetUsesAppleDefault() async {
        let harness = WP0013Harness(.newTask(NewTaskSeed(areaID: F.areaWithoutTarget.id)))
        await harness.model.load()

        #expect(harness.model.targetID == nil)
        #expect(harness.model.defaultTargetTitle.localizedCaseInsensitiveContains("Standard"))

        harness.model.title = "Abfall rausstellen"
        let saved = await harness.model.save()

        #expect(saved)
        #expect(harness.createdTasks.count == 1)
        #expect(harness.createdTasks.first?.listID == nil)
        #expect(harness.createdTasks.first?.areaID == F.areaWithoutTarget.id)
    }

    @Test("Ziel: Bereich mit Zielliste nennt deren Titel; createTask legt nicht in eine andere Liste")
    func areaWithTargetListUsesIt() async {
        let harness = WP0013Harness(.newTask(NewTaskSeed(areaID: F.areaWithTarget.id)))
        await harness.model.load()

        #expect(harness.model.targetID == nil)
        #expect(harness.model.defaultTargetTitle == F.listUniTitle)

        harness.model.title = "Übung 4"
        let saved = await harness.model.save()

        #expect(saved)
        #expect(harness.createdTasks.count == 1)
        let listID = harness.createdTasks.first?.listID
        #expect(listID == nil || listID == F.listUni)
        #expect(harness.createdTasks.first?.areaID == F.areaWithTarget.id)
    }

    @Test("Ziel: ausdrückliche Wahl hat Vorrang vor der Zielliste des Bereichs")
    func explicitTargetWins() async {
        let harness = WP0013Harness(.newTask(NewTaskSeed(areaID: F.areaWithTarget.id)))
        await harness.model.load()
        harness.model.title = "Übung 4"
        harness.model.targetID = F.listPrivate

        let saved = await harness.model.save()

        #expect(saved)
        #expect(harness.createdTasks.count == 1)
        #expect(harness.createdTasks.first?.listID == F.listPrivate)
    }

    @Test("Ziel eines Termins: Bereich mit Zielkalender nennt dessen Titel; ausdrückliche Wahl geht an createEvent")
    func eventTargetFollowsAreaAndExplicitChoice() async {
        let seed = NewEventSeed(start: F.dec8(9), end: F.dec8(10), areaID: F.areaWithTarget.id, isWorkBlock: false, tasks: [])
        let harness = WP0013Harness(.newEvent(seed))
        await harness.model.load()

        #expect(harness.model.defaultTargetTitle == F.calendarUniTitle)

        harness.model.title = "Sprechstunde"
        harness.model.targetID = F.calendarPrivate
        let saved = await harness.model.save()

        #expect(saved)
        #expect(harness.createdEvents.count == 1)
        #expect(harness.createdEvents.first?.calendarID == F.calendarPrivate)
        #expect(harness.createdEvents.first?.areaID == F.areaWithTarget.id)
    }

    @Test("targets enthält nur beschreibbare Ziele der passenden Art")
    func targetsAreWritableOfKind() async {
        let task = WP0013Harness(.newTask(NewTaskSeed()))
        await task.model.load()
        let taskTargets = Set(task.model.targets.map(\.id))
        #expect(taskTargets.contains(F.listPrivate))
        #expect(taskTargets.contains(F.listUni))
        #expect(!taskTargets.contains(F.listShared))
        #expect(!taskTargets.contains(F.calendarPrivate))
        #expect(!taskTargets.contains(F.calendarUni))

        let event = WP0013Harness(.newEvent(NewEventSeed(isWorkBlock: false, tasks: [])))
        await event.model.load()
        let eventTargets = Set(event.model.targets.map(\.id))
        #expect(eventTargets.contains(F.calendarPrivate))
        #expect(eventTargets.contains(F.calendarUni))
        #expect(!eventTargets.contains(F.calendarHolidays))
        #expect(!eventTargets.contains(F.listPrivate))
    }

    // Fall 5

    @Test("Anlegen aus einem Bereich: der Entwurf trägt den Bereich, ein zweiter Bereich führt zu setAssignment")
    func secondAreaIsAssignedAfterCreate() async {
        let created = PlanItemID.record(MaatID())
        let harness = WP0013Harness(.newTask(NewTaskSeed(areaID: F.areaWithoutTarget.id)))
        harness.writing.createTaskAnswer = created
        await harness.model.load()
        harness.model.title = "Datenbankentwurf"
        harness.model.areaIDs.insert(F.areaHousehold.id)

        let saved = await harness.model.save()

        #expect(saved)
        #expect(harness.createdTasks.count == 1)
        #expect(harness.createdTasks.first?.areaID == F.areaWithoutTarget.id)
        let assignments = harness.writing.calls.filter { $0.method == .setAssignment }
        #expect(assignments.contains(.setAssignment(created, areaID: F.areaHousehold.id, assigned: true)))
        #expect(!assignments.contains { call in
            if case .setAssignment(_, _, let assigned) = call { return assigned == false }
            return false
        })
        if let create = harness.firstIndex(of: .createTask), let assign = harness.firstIndex(of: .setAssignment) {
            #expect(create < assign)
        } else {
            Issue.record("createTask und setAssignment erwartet")
        }
    }

    @Test("Voraussetzungen einer neuen Aufgabe: setDependency nach createTask mit der neuen ID")
    func prerequisitesAreWrittenAfterCreate() async {
        let prerequisite = F.task("Daten erheben")
        let created = PlanItemID.record(MaatID())
        let harness = WP0013Harness(.newTask(NewTaskSeed()), snapshot: F.snapshot(items: [prerequisite]))
        harness.writing.createTaskAnswer = created
        await harness.model.load()
        harness.model.title = "Daten auswerten"
        harness.model.prerequisites = [prerequisite.id]

        let saved = await harness.model.save()

        #expect(saved)
        #expect(harness.createdTasks.count == 1)
        #expect(harness.writing.calls.contains(.setDependency(blocked: created, prerequisite: prerequisite.id, present: true)))
        if let create = harness.firstIndex(of: .createTask), let dependency = harness.firstIndex(of: .setDependency) {
            #expect(create < dependency)
        } else {
            Issue.record("createTask und setDependency erwartet")
        }
    }

    // Fall 8 (Anlegen)

    @Test("Neue Aufgabe mit vorhandenem Kalendertermin als Frist: verknüpft genau diesen Eintrag, legt keine Frist an (P1)")
    func newTaskLinksExistingCalendarDeadline() async {
        let submission = F.event("Projektabgabe", start: F.dec8(16), end: F.dec8(17))
        let created = PlanItemID.record(MaatID())
        let harness = WP0013Harness(.newTask(NewTaskSeed()), snapshot: F.snapshot(items: [submission]))
        harness.writing.createTaskAnswer = created
        await harness.model.load()
        #expect(harness.model.deadlineCandidates.map(\.id).contains(submission.id))
        harness.model.title = "Bericht schreiben"
        harness.model.deadline = submission.id

        let saved = await harness.model.save()

        #expect(saved)
        #expect(harness.writing.count(.createTask) == 1)
        #expect(harness.writing.count(.createEvent) == 0)
        let inDraft = harness.createdTasks.first?.deadline == submission.id
        let linkedAfter = harness.writing.calls.contains(.setDeadline(task: created, deadline: submission.id))
        #expect(inDraft || linkedAfter)
        let otherDeadlines = harness.writing.calls.contains { call in
            if case .setDeadline(_, let deadline) = call { return deadline != submission.id }
            return false
        }
        #expect(!otherDeadlines)
    }

    @Test("Auswahllisten: offene Aufgaben als Kandidaten; Fristkandidaten sind Fristeinträge und Kalendertermine")
    func candidatesFollowSnapshot() async {
        let openTask = F.task("Übung 3")
        let doneTask = F.task("Übung 2", isCompleted: true)
        let deadlineTask = F.task("Abgabe Seminararbeit", isDeadline: true)
        let lecture = F.event("Vorlesung Statistik")
        let harness = WP0013Harness(
            .newTask(NewTaskSeed()), snapshot: F.snapshot(items: [openTask, doneTask, deadlineTask, lecture])
        )
        await harness.model.load()

        let taskIDs = harness.model.taskCandidates.map(\.id)
        #expect(taskIDs.contains(openTask.id))
        #expect(!taskIDs.contains(doneTask.id))
        #expect(!taskIDs.contains(lecture.id))

        let deadlineIDs = harness.model.deadlineCandidates.map(\.id)
        #expect(deadlineIDs.contains(deadlineTask.id))
        #expect(deadlineIDs.contains(lecture.id))
        #expect(!deadlineIDs.contains(openTask.id))
    }

    // Fall 10

    @Test("Wiederholung «Wöchentlich, nach Kalender» ergibt TaskRecurrence.calendar mit Frequenz und Intervall (P6)")
    func weeklyCalendarRecurrence() async {
        let harness = WP0013Harness(.newTask(NewTaskSeed()))
        await harness.model.load()
        #expect(harness.model.recurrence.mode == .none)
        harness.model.title = "Abfall rausstellen"
        harness.model.due = F.dueDay(8)
        harness.model.recurrence.mode = .calendar
        harness.model.recurrence.frequency = .weekly
        harness.model.recurrence.interval = 1
        harness.model.recurrence.weekdays = [3]

        #expect(harness.model.canSave)
        let saved = await harness.model.save()

        #expect(saved)
        #expect(harness.createdTasks.count == 1)
        #expect(harness.createdTasks.first?.recurrence == .calendar(RecurrenceRule(frequency: .weekly, interval: 1, weekdays: [3])))
    }

    @Test("Wiederholung «alle zwei Wochen ab Erledigung» ergibt TaskRecurrence.afterCompletion (P7)")
    func everyTwoWeeksAfterCompletion() async {
        let harness = WP0013Harness(.newTask(NewTaskSeed()))
        await harness.model.load()
        harness.model.title = "Wäsche machen"
        harness.model.due = F.dueDay(7)
        harness.model.recurrence.mode = .afterCompletion
        harness.model.recurrence.frequency = .weekly
        harness.model.recurrence.interval = 2

        let saved = await harness.model.save()

        #expect(saved)
        #expect(harness.createdTasks.count == 1)
        #expect(harness.createdTasks.first?.recurrence == .afterCompletion(RecurrenceInterval(value: 2, unit: .weekly)))
    }

    @Test("Monatlich nach Kalender ergibt die monatliche Regel")
    func monthlyCalendarRecurrence() async {
        let harness = WP0013Harness(.newTask(NewTaskSeed()))
        await harness.model.load()
        harness.model.title = "Rechnungen bezahlen"
        harness.model.due = F.dueDay(31)
        harness.model.recurrence.mode = .calendar
        harness.model.recurrence.frequency = .monthly
        harness.model.recurrence.interval = 1
        harness.model.recurrence.weekdays = nil

        let saved = await harness.model.save()

        #expect(saved)
        #expect(harness.createdTasks.first?.recurrence == .calendar(RecurrenceRule(frequency: .monthly, interval: 1)))
    }

    @Test("Wiederholung ohne Fälligkeit: validationMessage, canSave false, kein Aufruf")
    func recurrenceRequiresDue() async {
        for mode in [RecurrenceChoice.Mode.calendar, .afterCompletion] {
            let harness = WP0013Harness(.newTask(NewTaskSeed()))
            await harness.model.load()
            harness.model.title = "Wäsche machen"
            harness.model.due = nil
            harness.model.recurrence.mode = mode
            harness.model.recurrence.frequency = .weekly
            harness.model.recurrence.interval = 1

            #expect(harness.model.canSave == false)
            let saved = await harness.model.save()
            await settle()

            #expect(saved == false)
            #expect(harness.model.validationMessage != nil)
            #expect(harness.writing.calls.isEmpty)
        }
    }

    // Fall 11 (Anlegen)

    @Test("Arbeitsblock: gewählte Aufgaben stehen in EventPlanDraft.tasks in gewählter Reihenfolge")
    func workBlockTasksKeepChosenOrder() async {
        let first = F.task("Übung 3")
        let second = F.task("Skript lesen")
        let third = F.task("Zusammenfassung")
        let seed = NewEventSeed(start: F.dec8(9), end: F.dec8(11), isWorkBlock: true, tasks: [first.id, second.id])
        let harness = WP0013Harness(.newEvent(seed), snapshot: F.snapshot(items: [first, second, third]))
        await harness.model.load()

        #expect(harness.model.isWorkBlock)
        #expect(harness.model.checklist == [first.id, second.id])

        harness.model.title = "Lernblock"
        harness.model.checklist = [third.id, first.id, second.id]
        let saved = await harness.model.save()

        #expect(saved)
        #expect(harness.createdEvents.count == 1)
        #expect(harness.createdEvents.first?.isWorkBlock == true)
        #expect(harness.createdEvents.first?.tasks == [third.id, first.id, second.id])
        #expect(harness.createdEvents.first?.start == F.dec8(9))
        #expect(harness.createdEvents.first?.end == F.dec8(11))
    }

    // Fehler beim Anlegen

    @Test("createTask scheitert: false, errorMessage, Sheet offen; erneutes Speichern versucht es noch einmal")
    func failedCreateKeepsWindowOpenAndAllowsRetry() async {
        let harness = WP0013Harness(.newTask(NewTaskSeed()))
        await harness.model.load()
        harness.model.title = "Übung 3"
        harness.writing.fail(.createTask, with: MaatError.saveFailed("abgelehnt"))

        let first = await harness.model.save()

        #expect(first == false)
        #expect(harness.model.errorMessage != nil)
        #expect(harness.isSheetOpen)
        #expect(harness.writing.count(.createTask) == 1)

        harness.writing.succeed(.createTask)
        let second = await harness.model.save()

        #expect(second)
        #expect(harness.writing.count(.createTask) == 2)
        #expect(harness.navigation.sheet == nil)
    }

    // Doppelte Auslösung

    @Test("Doppelklick: während createTask läuft, erzeugt ein zweites save keine zweite Aufgabe")
    func concurrentSaveCreatesOnce() async {
        let harness = WP0013Harness(.newTask(NewTaskSeed()))
        await harness.model.load()
        harness.model.title = "Übung 3"
        let gate = CallGate()
        defer { gate.open() }
        harness.writing.hold(.createTask, at: gate)
        let model = harness.model

        let first = Task { await model.save() }
        #expect(await gate.waitForArrivals(1))
        let second = Task { await model.save() }
        await settle()
        #expect(harness.writing.count(.createTask) == 1)

        gate.open()
        let results = [await first.value, await second.value]
        await settle()

        #expect(harness.writing.count(.createTask) == 1)
        #expect(results.contains(true))
        #expect(harness.navigation.sheet == nil)
    }

    @Test("Nach erfolgreichem Anlegen erzeugt ein weiteres save keine zweite Aufgabe")
    func secondSaveAfterCreateDoesNothing() async {
        let harness = WP0013Harness(.newEvent(NewEventSeed(start: F.dec8(9), end: F.dec8(10), isWorkBlock: false, tasks: [])))
        await harness.model.load()
        harness.model.title = "Lerngruppe"

        let first = await harness.model.save()
        _ = await harness.model.save()
        await settle()

        #expect(first)
        #expect(harness.writing.count(.createEvent) == 1)
    }

    // Abbrechen und Löschen im Modus create

    @Test("cancel im Modus create schliesst das Sheet ohne jeden Schreib- oder Vorschlagsaufruf")
    func cancelInCreateWritesNothing() async {
        let harness = WP0013Harness(.newTask(NewTaskSeed()))
        await harness.model.load()
        harness.model.title = "Übung 3"

        await harness.model.cancel()
        await settle()

        #expect(harness.navigation.sheet == nil)
        #expect(harness.writing.calls.isEmpty)
        #expect(harness.proposals.calls.isEmpty)
    }

    // Fall 15 (create)

    @Test("delete im Modus create ist ohne Wirkung")
    func deleteInCreateDoesNothing() async {
        let harness = WP0013Harness(.newEvent(NewEventSeed(start: F.dec8(9), end: F.dec8(10), isWorkBlock: false, tasks: [])))
        await harness.model.load()
        harness.model.title = "Lerngruppe"

        let deleted = await harness.model.delete()
        await settle()

        #expect(deleted == false)
        #expect(harness.writing.calls.isEmpty)
        #expect(harness.proposals.calls.isEmpty)
        #expect(harness.isSheetOpen)
    }
}
