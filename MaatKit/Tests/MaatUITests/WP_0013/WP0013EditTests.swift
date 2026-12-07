import Foundation
import Testing
import MaatCore
import MaatFakes
import MaatUI

/// Ein Planungsstand mit einer Aufgabe, die alle Beziehungen trägt, und ihren Nachbarn.
@MainActor
private struct RichTask {
    let parent = WP0013Fixtures.task("Projektarbeit")
    let prerequisite = WP0013Fixtures.task("Daten erheben")
    let child = WP0013Fixtures.task("Teil A")
    let submission = WP0013Fixtures.event("Projektabgabe", start: WP0013Fixtures.dec8(16), end: WP0013Fixtures.dec8(17))
    let item: PlanItem

    init(isReadOnly: Bool = false) {
        item = WP0013Fixtures.task(
            "Übung 3",
            listID: isReadOnly ? WP0013Fixtures.listShared : WP0013Fixtures.listPrivate,
            due: WP0013Fixtures.dueDay(10),
            priority: 5,
            notes: "Aufgaben 1 bis 4",
            isReadOnly: isReadOnly,
            areaIDs: [WP0013Fixtures.areaWithoutTarget.id],
            parent: parent.id,
            children: [child.id],
            deadline: submission.id,
            blockers: [Blocker(prerequisite: prerequisite.id, title: "Daten erheben")],
            earmarks: [WP0013Fixtures.day(9)],
            estimateMinutes: 90
        )
    }

    var items: [PlanItem] { [item, parent, prerequisite, child, submission] }
    var snapshot: PlanningSnapshot { WP0013Fixtures.snapshot(items: items) }

    /// Derselbe Stand, die Aufgabe mit anderem Titel und anderer Notiz (z. B. in Apple geändert).
    func changedInApple(title: String, notes: String) -> PlanningSnapshot {
        var changed = item
        changed.title = title
        changed.reminder?.title = title
        changed.reminder?.notes = notes
        return WP0013Fixtures.snapshot(items: [changed, parent, prerequisite, child, submission])
    }

    func harness() -> WP0013Harness {
        WP0013Harness(.edit(item.id), snapshot: snapshot)
    }
}

@Suite("WP_0013 EditorModel: Bearbeiten, Beziehungen, Fehler und Löschen", .timeLimit(.minutes(1)))
@MainActor
struct WP0013EditTests {
    private typealias F = WP0013Fixtures

    // Laden

    @Test("load im Modus edit füllt die Felder der Aufgabe aus dem Snapshot")
    func loadFillsTaskFields() async {
        let rich = RichTask()
        let harness = rich.harness()
        await harness.model.load()

        #expect(harness.reading.count(.snapshot) + harness.reading.count(.refresh) >= 1)
        #expect(harness.model.isLoaded)
        #expect(harness.model.kind == .task)
        #expect(harness.model.mode == .edit)
        #expect(harness.model.isReadOnly == false)
        #expect(harness.model.originLabel == nil)
        #expect(harness.model.errorMessage == nil)
        #expect(harness.model.title == "Übung 3")
        #expect(harness.model.notes == "Aufgaben 1 bis 4")
        #expect(harness.model.due == F.dueDay(10))
        #expect(harness.model.priority == 5)
        #expect(harness.model.earmark == F.day(9))
        #expect(harness.model.estimateMinutes == 90)
        #expect(harness.model.areaIDs == [F.areaWithoutTarget.id])
        #expect(harness.model.parent == rich.parent.id)
        #expect(harness.model.deadline == rich.submission.id)
        #expect(harness.model.prerequisites == [rich.prerequisite.id])
        #expect(harness.model.isDeadline == false)
        #expect(harness.model.recurrence.mode == .none)
        #expect(harness.model.subtasks.map(\.id) == [rich.child.id])
        #expect(harness.writing.calls.isEmpty)
    }

    @Test("load im Modus edit füllt die Felder des Termins aus dem Snapshot")
    func loadFillsEventFields() async {
        let task = F.task("Übung 3")
        let block = F.event(
            "Lernblock", start: F.dec8(9), end: F.dec8(11, 30), location: "Bibliothek", notes: "Laptop",
            areaIDs: [F.areaWithTarget.id], isWorkBlock: true, checklist: [task.id]
        )
        let harness = WP0013Harness(.edit(block.id), snapshot: F.snapshot(items: [block, task]))
        await harness.model.load()

        #expect(harness.model.kind == .event)
        #expect(harness.model.mode == .edit)
        #expect(harness.model.title == "Lernblock")
        #expect(harness.model.start == F.dec8(9))
        #expect(harness.model.end == F.dec8(11, 30))
        #expect(harness.model.isAllDay == false)
        #expect(harness.model.location == "Bibliothek")
        #expect(harness.model.notes == "Laptop")
        #expect(harness.model.isWorkBlock)
        #expect(harness.model.checklist == [task.id])
        #expect(harness.model.areaIDs == [F.areaWithTarget.id])
        #expect(harness.model.isSeriesInstance == false)
        #expect(harness.model.span == .thisOccurrence)
    }

    // Fall 6

    @Test("Nur der Titel geändert: genau ein updateTask, im Patch nur title .set, alles andere .keep")
    func titleOnlyPatch() async {
        let rich = RichTask()
        let harness = rich.harness()
        await harness.model.load()
        harness.model.title = "Übung 3 überarbeiten"

        let saved = await harness.model.save()

        var expected = TaskPatch()
        expected.title = .set("Übung 3 überarbeiten")
        #expect(saved)
        #expect(harness.writing.calls == [.updateTask(rich.item.id, expected)])
        #expect(harness.navigation.sheet == nil)
    }

    @Test("Ohne Änderung wird nichts geschrieben (Aufgabe mit allen Beziehungen)")
    func unchangedTaskWritesNothing() async {
        let harness = RichTask().harness()
        await harness.model.load()

        _ = await harness.model.save()
        await settle()

        #expect(harness.writing.calls.isEmpty)
        #expect(harness.proposals.calls.isEmpty)
    }

    @Test("Ohne Änderung wird nichts geschrieben (Arbeitsblock mit Checkliste und Bereich)")
    func unchangedEventWritesNothing() async {
        let task = F.task("Übung 3")
        let block = F.event("Lernblock", areaIDs: [F.areaWithTarget.id], isWorkBlock: true, checklist: [task.id])
        let harness = WP0013Harness(.edit(block.id), snapshot: F.snapshot(items: [block, task]))
        await harness.model.load()

        _ = await harness.model.save()
        await settle()

        #expect(harness.writing.calls.isEmpty)
    }

    @Test("Ohne Änderung wird nichts geschrieben (wiederkehrende Aufgabe nach Kalender)")
    func unchangedRecurringTaskWritesNothing() async {
        let rule = RecurrenceRule(frequency: .weekly, interval: 1)
        let item = F.task("Abfall rausstellen", due: F.dueDay(8), recurrence: rule, series: SeriesInfo(seriesID: MaatID(), recurrence: .calendar(rule)))
        let harness = WP0013Harness(.edit(item.id), snapshot: F.snapshot(items: [item]))
        await harness.model.load()

        #expect(harness.model.recurrence.mode == .calendar)
        #expect(harness.model.recurrence.frequency == .weekly)
        #expect(harness.model.recurrence.interval == 1)

        _ = await harness.model.save()
        await settle()

        #expect(harness.writing.calls.isEmpty)
    }

    @Test("Wiederkehrende Aufgabe ab Erledigung: Auswahl zeigt Modus, Frequenz und Intervall")
    func loadsAfterCompletionRecurrence() async {
        let item = F.task(
            "Wäsche machen", due: F.dueDay(9),
            series: SeriesInfo(seriesID: MaatID(), recurrence: .afterCompletion(RecurrenceInterval(value: 2, unit: .weekly)))
        )
        let harness = WP0013Harness(.edit(item.id), snapshot: F.snapshot(items: [item]))
        await harness.model.load()

        #expect(harness.model.recurrence.mode == .afterCompletion)
        #expect(harness.model.recurrence.frequency == .weekly)
        #expect(harness.model.recurrence.interval == 2)
    }

    @Test("Geänderte Fälligkeit: im Patch nur due .set")
    func dueOnlyPatch() async {
        let rich = RichTask()
        let harness = rich.harness()
        await harness.model.load()
        harness.model.due = F.dueDay(12)

        let saved = await harness.model.save()

        var expected = TaskPatch()
        expected.due = .set(F.dueDay(12))
        #expect(saved)
        #expect(harness.writing.calls == [.updateTask(rich.item.id, expected)])
    }

    @Test("Andere Liste gewählt: im Patch nur listID .set")
    func listChangePatch() async {
        let rich = RichTask()
        let harness = rich.harness()
        await harness.model.load()
        harness.model.targetID = F.listUni

        let saved = await harness.model.save()

        var expected = TaskPatch()
        expected.listID = .set(F.listUni)
        #expect(saved)
        #expect(harness.writing.calls == [.updateTask(rich.item.id, expected)])
    }

    @Test("Wiederholung beim Bearbeiten gesetzt: im Patch nur recurrence .set")
    func recurrenceChangePatch() async {
        let rich = RichTask()
        let harness = rich.harness()
        await harness.model.load()
        harness.model.recurrence.mode = .afterCompletion
        harness.model.recurrence.frequency = .weekly
        harness.model.recurrence.interval = 2

        let saved = await harness.model.save()

        var expected = TaskPatch()
        expected.recurrence = .set(.afterCompletion(RecurrenceInterval(value: 2, unit: .weekly)))
        #expect(saved)
        #expect(harness.writing.calls == [.updateTask(rich.item.id, expected)])
    }

    @Test("Termin: nur Beginn und Ende geändert, Patch nur start und end .set, Reichweite «nur dieser»")
    func eventTimesPatch() async {
        let event = F.event("Lerngruppe", start: F.dec8(10), end: F.dec8(11))
        let harness = WP0013Harness(.edit(event.id), snapshot: F.snapshot(items: [event]))
        await harness.model.load()
        harness.model.start = F.dec8(15)
        harness.model.end = F.dec8(16, 30)

        let saved = await harness.model.save()

        var expected = EventPatch()
        expected.start = .set(F.dec8(15))
        expected.end = .set(F.dec8(16, 30))
        #expect(saved)
        #expect(harness.writing.calls == [.updateEvent(event.id, expected, span: .thisOccurrence)])
    }

    @Test("Termin: Ende vor Beginn beim Bearbeiten ergibt validationMessage und keinen Aufruf")
    func eventEndBeforeStartInEdit() async {
        let event = F.event("Lerngruppe", start: F.dec8(10), end: F.dec8(11))
        let harness = WP0013Harness(.edit(event.id), snapshot: F.snapshot(items: [event]))
        await harness.model.load()
        harness.model.end = F.dec8(9)

        #expect(harness.model.canSave == false)
        let saved = await harness.model.save()
        await settle()

        #expect(saved == false)
        #expect(harness.model.validationMessage != nil)
        #expect(harness.writing.calls.isEmpty)
    }

    @Test("Titel und Vormerkung geändert: updateTask nur mit Titel und setEarmark, sonst nichts")
    func appleFieldAndRelationTogether() async {
        let item = F.task("Übung 3", earmarks: [])
        let harness = WP0013Harness(.edit(item.id), snapshot: F.snapshot(items: [item]))
        await harness.model.load()
        harness.model.title = "Übung 3 fertig"
        harness.model.earmark = F.day(11)

        let saved = await harness.model.save()

        var expected = TaskPatch()
        expected.title = .set("Übung 3 fertig")
        #expect(saved)
        #expect(harness.writing.calls.count == 2)
        #expect(harness.writing.calls.contains(.updateTask(item.id, expected)))
        #expect(harness.writing.calls.contains(.setEarmark(item.id, day: F.day(11), present: true)))
    }

    // Fall 7

    @Test("Geänderte Vormerkung ruft nur setEarmark")
    func earmarkOnly() async {
        let item = F.task("Übung 3", earmarks: [])
        let harness = WP0013Harness(.edit(item.id), snapshot: F.snapshot(items: [item]))
        await harness.model.load()
        #expect(harness.model.earmark == nil)
        harness.model.earmark = F.day(9)

        let saved = await harness.model.save()

        #expect(saved)
        #expect(harness.writing.calls == [.setEarmark(item.id, day: F.day(9), present: true)])
    }

    @Test("Geänderte Schätzung ruft nur setEstimate")
    func estimateOnly() async {
        let rich = RichTask()
        let harness = rich.harness()
        await harness.model.load()
        harness.model.estimateMinutes = 120

        let saved = await harness.model.save()

        #expect(saved)
        #expect(harness.writing.calls == [.setEstimate(rich.item.id, totalMinutes: 120)])
    }

    @Test("Bereiche geändert: setAssignment je hinzugefügtem und entferntem Bereich, sonst nichts")
    func areaChangesUseSetAssignment() async {
        let rich = RichTask()
        let harness = rich.harness()
        await harness.model.load()
        harness.model.areaIDs = [F.areaHousehold.id]

        let saved = await harness.model.save()

        #expect(saved)
        #expect(harness.writing.calls.count == 2)
        #expect(harness.writing.calls.contains(.setAssignment(rich.item.id, areaID: F.areaHousehold.id, assigned: true)))
        #expect(harness.writing.calls.contains(.setAssignment(rich.item.id, areaID: F.areaWithoutTarget.id, assigned: false)))
    }

    @Test("Voraussetzung hinzugefügt und entfernt: setDependency mit present true bzw. false")
    func prerequisiteChangesUseSetDependency() async {
        let rich = RichTask()
        let other = F.task("Literatur suchen")
        let harness = WP0013Harness(.edit(rich.item.id), snapshot: F.snapshot(items: rich.items + [other]))
        await harness.model.load()
        harness.model.prerequisites = [other.id]

        let saved = await harness.model.save()

        #expect(saved)
        #expect(harness.writing.calls.count == 2)
        #expect(harness.writing.calls.contains(.setDependency(blocked: rich.item.id, prerequisite: other.id, present: true)))
        #expect(harness.writing.calls.contains(.setDependency(blocked: rich.item.id, prerequisite: rich.prerequisite.id, present: false)))
    }

    @Test("Elternaufgabe entfernt: genau ein setParent mit nil")
    func parentRemovedUsesSetParent() async {
        let rich = RichTask()
        let harness = rich.harness()
        await harness.model.load()
        harness.model.parent = nil

        let saved = await harness.model.save()

        #expect(saved)
        #expect(harness.writing.calls == [.setParent(rich.item.id, parent: nil)])
    }

    @Test("Fristkennzeichen gesetzt: genau ein markDeadline")
    func deadlineFlagUsesMarkDeadline() async {
        let rich = RichTask()
        let harness = rich.harness()
        await harness.model.load()
        harness.model.isDeadline = true

        let saved = await harness.model.save()

        #expect(saved)
        #expect(harness.writing.calls == [.markDeadline(rich.item.id, true)])
    }

    // Fall 8

    @Test("Vorhandener Kalendertermin als Frist: genau ein setDeadline mit diesem Eintrag, nichts angelegt (P1)")
    func existingCalendarEventAsDeadline() async {
        let submission = F.event("Projektabgabe", start: F.dec8(16), end: F.dec8(17))
        let item = F.task("Bericht schreiben")
        let harness = WP0013Harness(.edit(item.id), snapshot: F.snapshot(items: [item, submission]))
        await harness.model.load()
        #expect(harness.model.deadline == nil)
        #expect(harness.model.deadlineCandidates.map(\.id).contains(submission.id))
        harness.model.deadline = submission.id

        let saved = await harness.model.save()

        #expect(saved)
        #expect(harness.writing.calls == [.setDeadline(task: item.id, deadline: submission.id)])
    }

    // Fall 9

    @Test("Serientermin: isSeriesInstance, Vorgabe «nur dieser» geht an updateEvent")
    func seriesDefaultSpan() async {
        let event = F.event("Vorlesung", seriesOccurrence: F.dec8(10))
        let harness = WP0013Harness(.edit(event.id), snapshot: F.snapshot(items: [event]))
        await harness.model.load()

        #expect(harness.model.isSeriesInstance)
        #expect(harness.model.span == .thisOccurrence)

        harness.model.title = "Vorlesung (Raumwechsel)"
        let saved = await harness.model.save()

        var expected = EventPatch()
        expected.title = .set("Vorlesung (Raumwechsel)")
        #expect(saved)
        #expect(harness.writing.calls == [.updateEvent(event.id, expected, span: .thisOccurrence)])
    }

    @Test("Serientermin: gewählte Reichweite «dieser und folgende» geht an updateEvent")
    func seriesChosenSpan() async {
        let event = F.event("Vorlesung", seriesOccurrence: F.dec8(10))
        let harness = WP0013Harness(.edit(event.id), snapshot: F.snapshot(items: [event]))
        await harness.model.load()
        harness.model.span = .thisAndFuture
        harness.model.location = "Hörsaal 3"

        let saved = await harness.model.save()

        var expected = EventPatch()
        expected.location = .set("Hörsaal 3")
        #expect(saved)
        #expect(harness.writing.calls == [.updateEvent(event.id, expected, span: .thisAndFuture)])
    }

    // Fall 11 (Bearbeiten)

    @Test("Checkliste erweitert: setBlockTask für die neue Aufgabe, kein updateEvent")
    func checklistAdditionUsesSetBlockTask() async {
        let first = F.task("Übung 3")
        let second = F.task("Skript lesen")
        let block = F.event("Lernblock", isWorkBlock: true, checklist: [first.id])
        let harness = WP0013Harness(.edit(block.id), snapshot: F.snapshot(items: [block, first, second]))
        await harness.model.load()
        harness.model.checklist = [first.id, second.id]

        let saved = await harness.model.save()

        #expect(saved)
        #expect(harness.writing.calls == [.setBlockTask(block: block.id, task: second.id, linked: true)])
    }

    @Test("Checkliste verkleinert: setBlockTask mit linked false für die entfernte Aufgabe")
    func checklistRemovalUsesSetBlockTask() async {
        let first = F.task("Übung 3")
        let second = F.task("Skript lesen")
        let block = F.event("Lernblock", isWorkBlock: true, checklist: [first.id, second.id])
        let harness = WP0013Harness(.edit(block.id), snapshot: F.snapshot(items: [block, first, second]))
        await harness.model.load()
        harness.model.checklist = [second.id]

        let saved = await harness.model.save()

        #expect(saved)
        #expect(harness.writing.calls == [.setBlockTask(block: block.id, task: first.id, linked: false)])
    }

    @Test("Arbeitsblock-Kennzeichen gesetzt: genau ein setWorkBlock")
    func workBlockFlagUsesSetWorkBlock() async {
        let event = F.event("Lerngruppe", isWorkBlock: false)
        let harness = WP0013Harness(.edit(event.id), snapshot: F.snapshot(items: [event]))
        await harness.model.load()
        harness.model.isWorkBlock = true

        let saved = await harness.model.save()

        #expect(saved)
        #expect(harness.writing.calls == [.setWorkBlock(event.id, true)])
    }

    // Fall 12

    @Test("Unteraufgabe hinzufügen: createTask mit parent der bearbeiteten Aufgabe")
    func addSubtaskCreatesChild() async {
        let rich = RichTask()
        let harness = rich.harness()
        await harness.model.load()

        await harness.model.addSubtask(title: "Teil B")

        #expect(harness.createdTasks.count == 1)
        #expect(harness.createdTasks.first?.title == "Teil B")
        #expect(harness.createdTasks.first?.parent == rich.item.id)
        #expect(harness.writing.count(.updateTask) == 0)
        #expect(harness.isSheetOpen)
    }

    @Test("Unteraufgabe mit leerem Titel: kein Aufruf")
    func addSubtaskWithEmptyTitleDoesNothing() async {
        let harness = RichTask().harness()
        await harness.model.load()

        await harness.model.addSubtask(title: "")
        await settle()

        #expect(harness.writing.calls.isEmpty)
    }

    // Fall 13

    @Test("Schreibgeschützt: isReadOnly; geänderter Titel führt zu keinem Aufruf, geänderte Vormerkung wird geschrieben")
    func readOnlyTaskWritesOnlyMaatRelations() async {
        let rich = RichTask(isReadOnly: true)
        let harness = rich.harness()
        await harness.model.load()
        #expect(harness.model.isReadOnly)

        harness.model.title = "Übung 3 umbenannt"
        harness.model.notes = "andere Notiz"
        harness.model.earmark = F.day(11)
        _ = await harness.model.save()
        await settle()

        #expect(harness.writing.count(.updateTask) == 0)
        #expect(harness.writing.count(.updateEvent) == 0)
        #expect(harness.writing.calls.contains(.setEarmark(rich.item.id, day: F.day(11), present: true)))
        let unexpected = harness.writingMethods.subtracting([.setEarmark])
        #expect(unexpected.isEmpty)
    }

    @Test("Schreibgeschützter Termin: geänderte Zeiten ohne Aufruf, Bereichszuordnung wird geschrieben")
    func readOnlyEventWritesOnlyMaatRelations() async {
        let holiday = F.event("Feiertag", calendarID: F.calendarHolidays, isReadOnly: true)
        let harness = WP0013Harness(.edit(holiday.id), snapshot: F.snapshot(items: [holiday]))
        await harness.model.load()
        #expect(harness.model.isReadOnly)

        harness.model.start = F.dec8(12)
        harness.model.end = F.dec8(13)
        harness.model.areaIDs = [F.areaHousehold.id]
        _ = await harness.model.save()
        await settle()

        #expect(harness.writing.count(.updateEvent) == 0)
        #expect(harness.writing.calls == [.setAssignment(holiday.id, areaID: F.areaHousehold.id, assigned: true)])
    }

    // Fall 14

    @Test("saveFailed: false, errorMessage, Sheet offen, Felder zeigen den Stand des frischen Snapshots")
    func saveFailedShowsFreshState() async {
        let rich = RichTask()
        let harness = rich.harness()
        await harness.model.load()
        let fresh = rich.changedInApple(title: "Übung 3 (in Apple geändert)", notes: "Neue Notiz aus Apple")
        let reading = harness.reading
        harness.writing.onCall { call in
            if case .updateTask = call {
                reading.snapshotValue = fresh
            }
        }
        harness.writing.fail(.updateTask, with: MaatError.saveFailed("abgelehnt"))
        harness.model.title = "Übung 3 in maat"

        let saved = await harness.model.save()

        #expect(saved == false)
        #expect(harness.model.errorMessage != nil)
        #expect(harness.isSheetOpen)
        #expect(harness.model.title == "Übung 3 (in Apple geändert)")
        #expect(harness.model.notes == "Neue Notiz aus Apple")
        #expect(harness.writing.count(.updateTask) == 1)
    }

    @Test("Scheitert ein Beziehungsaufruf: false, errorMessage, Sheet offen")
    func relationFailureKeepsWindowOpen() async {
        let rich = RichTask()
        let harness = rich.harness()
        await harness.model.load()
        harness.writing.fail(.setEstimate, with: MaatError.persistence("Speicher voll"))
        harness.model.estimateMinutes = 30

        let saved = await harness.model.save()

        #expect(saved == false)
        #expect(harness.model.errorMessage != nil)
        #expect(harness.isSheetOpen)
    }

    @Test("Doppelklick: während updateTask läuft, sendet ein zweites save nichts doppelt")
    func concurrentEditSaveSendsOnce() async {
        let rich = RichTask()
        let harness = rich.harness()
        await harness.model.load()
        harness.model.title = "Übung 3 neu"
        let gate = CallGate()
        defer { gate.open() }
        harness.writing.hold(.updateTask, at: gate)
        let model = harness.model

        let first = Task { await model.save() }
        #expect(await gate.waitForArrivals(1))
        let second = Task { await model.save() }
        await settle()
        #expect(harness.writing.count(.updateTask) == 1)

        gate.open()
        _ = await first.value
        _ = await second.value
        await settle()

        #expect(harness.writing.count(.updateTask) == 1)
    }

    @Test("cancel im Modus edit schliesst ohne Aufruf, auch mit geänderten Feldern")
    func cancelInEditWritesNothing() async {
        let harness = RichTask().harness()
        await harness.model.load()
        harness.model.title = "verworfen"
        harness.model.earmark = F.day(12)

        await harness.model.cancel()
        await settle()

        #expect(harness.navigation.sheet == nil)
        #expect(harness.writing.calls.isEmpty)
        #expect(harness.proposals.calls.isEmpty)
    }

    // Fall 15

    @Test("delete im Modus edit ruft writing.delete mit Vorgabe «nur dieser» und liefert true")
    func deleteTask() async {
        let rich = RichTask()
        let harness = rich.harness()
        await harness.model.load()

        let deleted = await harness.model.delete()

        #expect(deleted)
        #expect(harness.writing.calls == [.delete(rich.item.id, span: .thisOccurrence)])
    }

    @Test("delete eines Serientermins übergibt die gewählte Reichweite")
    func deleteSeriesWithChosenSpan() async {
        let event = F.event("Vorlesung", seriesOccurrence: F.dec8(10))
        let harness = WP0013Harness(.edit(event.id), snapshot: F.snapshot(items: [event]))
        await harness.model.load()
        harness.model.span = .thisAndFuture

        let deleted = await harness.model.delete()

        #expect(deleted)
        #expect(harness.writing.calls == [.delete(event.id, span: .thisAndFuture)])
    }

    @Test("delete scheitert: false, errorMessage, Sheet offen")
    func deleteFailureKeepsWindowOpen() async {
        let rich = RichTask()
        let harness = rich.harness()
        await harness.model.load()
        harness.writing.fail(.delete, with: MaatError.saveFailed("abgelehnt"))

        let deleted = await harness.model.delete()

        #expect(deleted == false)
        #expect(harness.model.errorMessage != nil)
        #expect(harness.isSheetOpen)
        #expect(harness.writing.count(.delete) == 1)
    }

    // Fall 22

    @Test("Nicht mehr vorhandener Eintrag: errorMessage, kein Abbruch, save schreibt nichts")
    func missingItemReportsError() async {
        let harness = WP0013Harness(.edit(.record(MaatID())), snapshot: F.snapshot(items: [F.task("Übung 3")]))
        await harness.model.load()

        #expect(harness.model.errorMessage != nil)
        let saved = await harness.model.save()
        await settle()

        #expect(saved == false)
        #expect(harness.writing.calls.isEmpty)
        #expect(harness.isSheetOpen)
    }
}
