import Foundation
import Testing
import MaatCore
import MaatFakes
import MaatUI

@Suite("WP_0020 Szenarien P7–P9")
@MainActor
struct WP0020P7toP9Tests {
    // P7: Fällig Montag, eine Woche ab Erledigung; am Mittwoch von aussen erledigt; Laden am
    // Donnerstag: genau eine Folgeaufgabe für den folgenden Mittwoch; erneutes Laden erhält dieselbe.
    @Test("P7 Wiederholung ab Erledigung", .timeLimit(.minutes(1)))
    func p7RepeatAfterCompletion() async throws {
        let title = "Wäsche machen"
        let world = try await WP0020World.make()
        await world.expectNoModel()
        let taskID = try await world.environment.writing.createTask(TaskDraft(
            title: title,
            listID: WP0020World.homeList.id,
            due: try WP0020Time.dayDue(2026, 12, 7),
            priority: 0,
            recurrence: .afterCompletion(RecurrenceInterval(value: 1, unit: .weekly)),
            isDeadline: false
        ))
        let created = try WP0020World.item(taskID, in: try await world.load())
        let key = try #require(created.reminder?.key)

        world.clock.set(try WP0020Time.at(2026, 12, 9, 18, 0))
        var outside = ReminderPatch()
        outside.isCompleted = .set(true)
        outside.completionDate = .set(world.clock.now())
        await world.apple.externalUpdateReminder(key, outside)

        world.clock.set(try WP0020Time.at(2026, 12, 10, 8, 0))
        let thursday = try await world.load()
        let wednesday = try WP0020Time.dayDue(2026, 12, 16)
        let open = await world.storedReminders(titled: title).filter { !$0.isCompleted }
        #expect(open.count == 1)
        let followUp = try #require(open.first)
        #expect(followUp.due == wednesday)
        let openItems = thursday.items.filter { $0.title == title && $0.reminder?.isCompleted == false }
        #expect(openItems.count == 1)
        #expect(openItems.first?.reminder?.due == wednesday)

        // Erneuter Abgleich erhält dieselbe Folgeaufgabe.
        world.clock.advance(120)
        let again = try await world.load()
        let openAgain = await world.storedReminders(titled: title).filter { !$0.isCompleted }
        #expect(openAgain.count == 1)
        #expect(openAgain.first?.key.localID == followUp.key.localID)
        #expect(openAgain.first?.due == wednesday)
        let openItemsAgain = again.items.filter { $0.title == title && $0.reminder?.isCompleted == false }
        #expect(openItemsAgain.count == 1)
        #expect(openItemsAgain.first?.id == openItems.first?.id)
    }

    // P8: Fester Folgetermin begrenzt die freie Zeit; von zwei Fenstern mit vergleichbarer
    // Übergangszeit wird das nähere vorgeschlagen; ein Fenster unmittelbar am festen Termin wird nicht
    // ohne Berücksichtigung der fehlenden Übergangszeit gewählt (anderes Fenster oder Hinweis).
    @Test("P8 Puffer beim Umplanen", .timeLimit(.minutes(1)))
    func p8BufferWhenRescheduling() async throws {
        let lectureStart = try WP0020Time.at(2026, 12, 8, 10, 0)
        let lectureEnd = try WP0020Time.at(2026, 12, 8, 12, 0)
        let world = try await WP0020World.make { apple in
            _ = await apple.externalCreateEvent(EventDraft(
                calendarID: WP0020World.lectureCalendar.id,
                title: "Vorlesung Statistik",
                start: lectureStart,
                end: lectureEnd,
                isAllDay: false
            ))
        }
        await world.expectNoModel()
        try await world.environment.writing.setCalendarFixed(calendarID: WP0020World.lectureCalendar.id, true)
        let block = try await world.environment.writing.createEvent(EventPlanDraft(
            title: "Fokusblock",
            start: try WP0020Time.at(2026, 12, 8, 15, 0),
            end: try WP0020Time.at(2026, 12, 8, 16, 0),
            isAllDay: false,
            isWorkBlock: true,
            tasks: []
        ))
        let snapshot = try await world.load()

        // Wunsch 11:30 liegt in der Vorlesung; das Fenster danach ist näher als das davor.
        let week = WeekModel(environment: world.environment, navigation: world.navigation)
        week.apply(snapshot)
        week.requestMove(block, toStart: try WP0020Time.at(2026, 12, 8, 11, 30))
        guard case .reschedule(let move)? = world.navigation.sheet else {
            Issue.record("Keine Umplanung geöffnet")
            return
        }
        let reschedule = RescheduleModel(request: move, environment: world.environment, navigation: world.navigation)
        await reschedule.load()
        let plan = try #require(reschedule.plan)
        #expect(wp0020HasFixedOverlap(plan.conflicts, title: "Vorlesung Statistik"))
        let change = try #require(plan.changes.first { $0.title == "Fokusblock" })
        let lecture = DateInterval(start: lectureStart, end: lectureEnd)
        #expect(!(change.new.start < lecture.end && change.new.end > lecture.start), "überschneidet den festen Termin")
        #expect(change.new.start >= lectureEnd, "das nähere Fenster liegt nach dem festen Termin")
        #expect(change.new.duration == 3600)
        let gapMinutes = Int(change.new.start.timeIntervalSince(lectureEnd) / 60)
        let warnsTight = change.warnings.contains { warning in
            if case .tightTransition(let neighbor, _) = warning {
                return neighbor == "Vorlesung Statistik"
            }
            return false
        }
        #expect(gapMinutes >= PlanningSettings.standard.preferredGapMinutes || warnsTight)

        // Bestätigung übernimmt den Vorschlag; der feste Termin bleibt.
        await reschedule.confirm()
        #expect(reschedule.errorMessage == nil)
        let moved = await world.storedEvents(titled: "Fokusblock")
        #expect(moved.count == 1)
        #expect(moved.first?.start == change.new.start)
        #expect(moved.first?.end == change.new.end)
        let lectures = await world.storedEvents(titled: "Vorlesung Statistik")
        #expect(lectures.first?.start == lectureStart)
        #expect(lectures.first?.end == lectureEnd)
    }

    // P9: Aufgabe mit offener Voraussetzung steht unter «Geblockt» mit Grund; Beginnen führt zu
    // «In Arbeit», der Hinweis bleibt. Im Block: Aufgabe wählen, Pause, Wechsel, Stopp →
    // Aufgabenzeiten ergeben die Blocksumme. Spontane Sitzung ohne Kalenderblock erzeugt keinen Termin.
    @Test("P9 Kanban und Timer", .timeLimit(.minutes(1)))
    func p9KanbanAndTimer() async throws {
        let world = try await WP0020World.make()
        await world.expectNoModel()
        let study = WP0020World.studyList.id
        let writing = world.environment.writing

        // Kanban: geblockt mit Grund, beginnen trotz Voraussetzung.
        let reading = try await world.task("Literatur lesen", list: study)
        let essay = try await world.task("Essay schreiben", list: study)
        try await writing.setDependency(blocked: essay, prerequisite: reading, present: true)
        var snapshot = try await world.load()
        let kanban = KanbanModel(environment: world.environment, navigation: world.navigation)
        kanban.apply(snapshot)
        let blocked = try #require(kanban.board.blocked.first { $0.id == essay })
        #expect(kanban.blockerText(for: blocked)?.contains("Literatur lesen") == true)
        await kanban.begin(essay)
        #expect(kanban.errorMessage == nil)
        snapshot = try await world.load()
        kanban.apply(snapshot)
        let started = try #require(kanban.board.inProgress.first { $0.id == essay })
        #expect(!kanban.board.blocked.contains { $0.id == essay })
        #expect(kanban.blockerText(for: started)?.contains("Literatur lesen") == true)

        // Block mit zwei Aufgaben: wählen, Pause, Wechsel, Stopp.
        let first = try await world.task("Kapitel 1 überarbeiten", list: study)
        let second = try await world.task("Kapitel 2 überarbeiten", list: study)
        world.clock.set(try WP0020Time.at(2026, 12, 7, 9, 0))
        let block = try await writing.createEvent(EventPlanDraft(
            title: "Schreibblock",
            start: try WP0020Time.at(2026, 12, 7, 9, 0),
            end: try WP0020Time.at(2026, 12, 7, 11, 0),
            isAllDay: false,
            isWorkBlock: true,
            tasks: [first, second]
        ))
        snapshot = try await world.load()
        let blockRecord = try #require(try WP0020World.item(block, in: snapshot).record?.id)
        let firstRecord = try #require(try WP0020World.item(first, in: snapshot).record?.id)
        let secondRecord = try #require(try WP0020World.item(second, in: snapshot).record?.id)
        let eventsBefore = await world.apple.storedEvents().count

        let bar = TimerBarModel(environment: world.environment, navigation: world.navigation)
        bar.apply(snapshot)
        await bar.startOn(block, usePlannedMinutes: false)
        #expect(bar.errorMessage == nil)
        #expect(bar.state.phase == .running)
        #expect(bar.state.block == block)
        await bar.switchTo(first)
        world.clock.advance(20 * 60)
        await bar.pause()
        world.clock.advance(5 * 60)
        await bar.resume()
        world.clock.advance(10 * 60)
        await bar.switchTo(second)
        world.clock.advance(15 * 60)
        await bar.stop()
        #expect(bar.errorMessage == nil)
        #expect(bar.state.phase == .idle)

        let report = try await world.environment.time.report(TimeQuery())
        let blockTime = try #require(report.perBlock[blockRecord])
        let firstSeconds = report.perTask[firstRecord] ?? 0
        let secondSeconds = report.perTask[secondRecord] ?? 0
        #expect(firstSeconds == 30 * 60)
        #expect(secondSeconds == 15 * 60)
        #expect(blockTime.totalSeconds == 45 * 60)
        #expect(blockTime.unassignedSeconds == 0)
        #expect(firstSeconds + secondSeconds + blockTime.unassignedSeconds == blockTime.totalSeconds)

        // Spontane Sitzung ohne Kalenderblock.
        let spontaneous = try await world.task("Mails beantworten", list: study)
        snapshot = try await world.load()
        bar.apply(snapshot)
        await bar.startOn(spontaneous, usePlannedMinutes: true)
        #expect(bar.errorMessage == nil)
        #expect(bar.state.phase == .running)
        world.clock.advance(25 * 60)
        await bar.stop()
        #expect(await world.apple.storedEvents().count == eventsBefore)
        snapshot = try await world.load()
        #expect(try WP0020World.item(spontaneous, in: snapshot).bookedSeconds == 25 * 60)
    }
}
