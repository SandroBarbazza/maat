import Foundation
import Testing
import MaatCore
import MaatFakes

/// Zu testendes Verhalten 17, 18 und Umfang 6: reine Projektionen auf einem vorgegebenen Snapshot.
@Suite("WP_0005 Projektionen: Tag, Woche, Kanban, Bereich", .timeLimit(.minutes(1)))
struct WP0005ProjectionTests {
    private typealias Make = WP0005Make
    private static let calendar = WP0005Time.calendar

    private static func date(_ day: Int, _ hour: Int = 0, _ minute: Int = 0, month: Int = 12) -> Date {
        WP0005Time.date(2026, month, day, hour, minute)
    }

    private static func dayKey(_ day: Int, month: Int = 12) -> DayKey {
        DayKey(year: 2026, month: month, day: day)
    }

    private static func ids(_ items: [PlanItem]) -> [PlanItemID] {
        items.map(\.id)
    }

    private static func idSet(_ items: [PlanItem]) -> Set<PlanItemID> {
        Set(items.map(\.id))
    }

    // MARK: 17 Tag

    @Test("Tag: timed, allDay, due, earmarked, overdue; Termin über Mitternacht an beiden Tagen")
    func dayPlan() {
        let early = Make.eventItem("Frühsport", start: Self.date(7, 8), end: Self.date(7, 9))
        let late = Make.eventItem("Vorlesung", start: Self.date(7, 10), end: Self.date(7, 11))
        let overnight = Make.eventItem("Nachtzug", start: Self.date(7, 23), end: Self.date(8, 1))
        let tuesday = Make.eventItem("Lerngruppe", start: Self.date(8, 10), end: Self.date(8, 11))
        let allDay = Make.eventItem("Feiertag", start: Self.date(7), end: Self.date(8), allDay: true)
        let dueMonday = Make.reminderItem("Übung 3", due: DueDate(date: Self.date(7), hasTime: false))
        let dueMondayTimed = Make.reminderItem("Anmeldung", due: DueDate(date: Self.date(7, 7), hasTime: true))
        let earmarkOnly = Make.reminderItem("Skript lesen", due: DueDate(date: Self.date(11), hasTime: false),
                                            earmarks: [Self.dayKey(7)])
        let earmarkAndDue = Make.reminderItem("Bericht", due: DueDate(date: Self.date(7), hasTime: false),
                                              earmarks: [Self.dayKey(7)])
        let earmarkDone = Make.reminderItem("Übung 2", completed: true, earmarks: [Self.dayKey(7)])
        let overdueOpen = Make.reminderItem("Rechnung", due: DueDate(date: Self.date(4), hasTime: false))
        let overdueDone = Make.reminderItem("Wäsche", due: DueDate(date: Self.date(4), hasTime: false), completed: true)
        let gone = Make.reminderItem("Gelöscht", due: DueDate(date: Self.date(7), hasTime: false),
                                     earmarks: [Self.dayKey(7)], linkState: .deleted(at: Self.date(6)))
        let snapshot = Make.snapshot(
            items: [late, overnight, tuesday, allDay, dueMonday, dueMondayTimed, earmarkOnly, earmarkAndDue, earmarkDone,
                    overdueOpen, overdueDone, early],
            history: [gone]
        )

        let monday = Projections.day(Self.dayKey(7), in: snapshot, calendar: Self.calendar)
        #expect(monday.day == Self.dayKey(7))
        #expect(Self.ids(monday.timed) == [early.id, late.id, overnight.id])
        #expect(Self.ids(monday.allDay) == [allDay.id])
        #expect(Self.idSet(monday.due) == [dueMonday.id, dueMondayTimed.id, earmarkAndDue.id])
        #expect(monday.due.count == 3)
        #expect(Self.ids(monday.earmarked) == [earmarkOnly.id])
        #expect(Self.ids(monday.overdue) == [overdueOpen.id])
        let everything = monday.timed + monday.allDay + monday.due + monday.earmarked + monday.overdue
        #expect(!everything.contains { $0.id == gone.id })

        let tuesdayPlan = Projections.day(Self.dayKey(8), in: snapshot, calendar: Self.calendar)
        #expect(Self.ids(tuesdayPlan.timed) == [overnight.id, tuesday.id])
        #expect(Self.idSet(tuesdayPlan.overdue) == [dueMonday.id, dueMondayTimed.id, earmarkAndDue.id, overdueOpen.id])
        #expect(tuesdayPlan.earmarked.isEmpty)
        #expect(tuesdayPlan.due.isEmpty)

        let friday = Projections.day(Self.dayKey(11), in: snapshot, calendar: Self.calendar)
        #expect(Self.ids(friday.due) == [earmarkOnly.id])
        #expect(friday.earmarked.isEmpty)
        #expect(friday.timed.isEmpty)
    }

    // MARK: 18 Woche

    @Test("Woche: Montag bis Sonntag, auch wenn der Tag ein Sonntag ist; jeder Tag wie Projections.day")
    func weekDays() {
        let lecture = Make.eventItem("Vorlesung", start: Self.date(9, 10), end: Self.date(9, 12))
        let task = Make.reminderItem("Übung 3", due: DueDate(date: Self.date(13), hasTime: false))
        let snapshot = Make.snapshot(items: [lecture, task])
        let expectedDays = (7...13).map { Self.dayKey($0) }

        for containing in [7, 9, 13] {
            let week = Projections.week(containing: Self.dayKey(containing), in: snapshot, calendar: Self.calendar)
            #expect(week.days.map(\.day) == expectedDays)
            for (index, plan) in week.days.enumerated() where index < expectedDays.count {
                #expect(plan == Projections.day(expectedDays[index], in: snapshot, calendar: Self.calendar))
            }
        }

        let dstWeek = Projections.week(containing: Self.dayKey(25, month: 10), in: snapshot, calendar: Self.calendar)
        #expect(dstWeek.days.map(\.day) == (19...25).map { Self.dayKey($0, month: 10) })
    }

    @Test("Woche: deadlines sind die Fristen dieser Woche, nach Zeit")
    func weekDeadlines() {
        let friday = Make.eventItem("Projektabgabe", start: Self.date(11, 10), end: Self.date(11, 10), isDeadline: true)
        let wednesday = Make.reminderItem("Testat", due: DueDate(date: Self.date(9), hasTime: false), isDeadline: true)
        let sunday = Make.reminderItem("Essay", due: DueDate(date: Self.date(13, 18), hasTime: true), isDeadline: true)
        let nextMonday = Make.reminderItem("Nächste Abgabe", due: DueDate(date: Self.date(14), hasTime: false),
                                           isDeadline: true)
        let lastSunday = Make.eventItem("Frühere Abgabe", start: Self.date(6, 12), end: Self.date(6, 12), isDeadline: true)
        let ordinary = Make.eventItem("Vorlesung", start: Self.date(10, 10), end: Self.date(10, 12))
        let snapshot = Make.snapshot(items: [sunday, nextMonday, friday, ordinary, lastSunday, wednesday])

        let week = Projections.week(containing: Self.dayKey(13), in: snapshot, calendar: Self.calendar)

        #expect(Self.ids(week.deadlines) == [wednesday.id, friday.id, sunday.id])
    }

    // MARK: Kanban

    @Test("Kanban: alle Erinnerungen ohne Frist, je Spalte nach Fälligkeit (ohne zuletzt), dann Titel")
    func kanbanBoard() {
        let laterB = Make.reminderItem("B-Aufgabe", due: DueDate(date: Self.date(10), hasTime: false))
        let laterA = Make.reminderItem("A-Aufgabe", due: DueDate(date: Self.date(10), hasTime: false))
        let soon = Make.reminderItem("Z-Aufgabe", due: DueDate(date: Self.date(8), hasTime: false))
        let undated = Make.reminderItem("0-Aufgabe")
        let working = Make.reminderItem("Bericht", kanban: .inProgress)
        let waiting = Make.reminderItem("Auswertung", kanban: .blocked)
        let finished = Make.reminderItem("Übung 2", completed: true)
        let deadline = Make.reminderItem("Testat", due: DueDate(date: Self.date(9), hasTime: false), isDeadline: true)
        let lecture = Make.eventItem("Vorlesung", start: Self.date(7, 10), end: Self.date(7, 12))
        let gone = Make.reminderItem("Gelöscht", linkState: .deleted(at: Self.date(6)))
        let snapshot = Make.snapshot(
            items: [laterB, undated, working, laterA, waiting, finished, deadline, lecture, soon],
            history: [gone]
        )

        let board = Projections.kanban(areaIDs: nil, in: snapshot)

        #expect(Self.ids(board.open) == [soon.id, laterA.id, laterB.id, undated.id])
        #expect(Self.ids(board.inProgress) == [working.id])
        #expect(Self.ids(board.blocked) == [waiting.id])
        #expect(Self.ids(board.done) == [finished.id])
    }

    @Test("Kanban: Filter auf Bereiche, jede Identität einmal")
    func kanbanFiltered() {
        let uni = MaatID(UUID(uuidString: "00000000-0000-0000-0000-0000000000A1") ?? UUID())
        let databases = MaatID(UUID(uuidString: "00000000-0000-0000-0000-0000000000A2") ?? UUID())
        let shared = Make.reminderItem("Übung 3", areas: [uni, databases])
        let uniOnly = Make.reminderItem("Skript lesen", kanban: .inProgress, areas: [uni])
        let databasesOnly = Make.reminderItem("Auswertung", kanban: .blocked, areas: [databases])
        let none = Make.reminderItem("Einkaufen")
        let snapshot = Make.snapshot(items: [shared, uniOnly, databasesOnly, none])

        let both = Projections.kanban(areaIDs: [uni, databases], in: snapshot)
        #expect(Self.ids(both.open) == [shared.id])
        #expect(Self.ids(both.inProgress) == [uniOnly.id])
        #expect(Self.ids(both.blocked) == [databasesOnly.id])
        #expect(both.done.isEmpty)

        let onlyUni = Projections.kanban(areaIDs: [uni], in: snapshot)
        #expect(Self.ids(onlyUni.open) == [shared.id])
        #expect(Self.ids(onlyUni.inProgress) == [uniOnly.id])
        #expect(onlyUni.blocked.isEmpty)

        let all = Projections.kanban(areaIDs: nil, in: snapshot)
        #expect(Self.idSet(all.open) == [shared.id, none.id])
    }

    // MARK: Bereichsübersicht

    @Test("Übersicht: Termine, Aufgaben, Fristen, jede Identität einmal; offene Aufgaben; Zeit über items und history")
    func overview() {
        let uni = MaatID(UUID(uuidString: "00000000-0000-0000-0000-0000000000B1") ?? UUID())
        let databases = MaatID(UUID(uuidString: "00000000-0000-0000-0000-0000000000B2") ?? UUID())
        let lecture = Make.eventItem("Vorlesung", start: Self.date(7, 10), end: Self.date(7, 12), areas: [uni])
        let block = Make.eventItem("Lernblock", start: Self.date(8, 14), end: Self.date(8, 16), areas: [uni, databases])
        let foreignEvent = Make.eventItem("Training", start: Self.date(8, 18), end: Self.date(8, 19))
        let shared = Make.reminderItem("Übung 3", areas: [uni, databases], booked: 2_100)
        let databasesTask = Make.reminderItem("Auswertung", areas: [databases], booked: 600)
        let finishedTask = Make.reminderItem("Übung 2", completed: true, areas: [uni], booked: 300)
        let foreignTask = Make.reminderItem("Einkaufen", booked: 999)
        let deadlineTask = Make.reminderItem("Testat", due: DueDate(date: Self.date(9), hasTime: false), completed: true,
                                             isDeadline: true, areas: [uni])
        let deadlineEvent = Make.eventItem("Projektabgabe", start: Self.date(11, 12), end: Self.date(11, 12),
                                           isDeadline: true, areas: [databases])
        let gone = Make.reminderItem("Übung 1", areas: [uni], booked: 2_100, linkState: .deleted(at: Self.date(6)))
        let foreignGone = Make.reminderItem("Alt", booked: 50, linkState: .deleted(at: Self.date(5)))
        let snapshot = Make.snapshot(
            items: [lecture, block, foreignEvent, shared, databasesTask, finishedTask, foreignTask, deadlineTask,
                    deadlineEvent],
            history: [gone, foreignGone]
        )

        let combined = Projections.overview(areaIDs: [uni, databases], in: snapshot)
        #expect(combined.areaIDs == [uni, databases])
        #expect(combined.events.filter { $0.id == lecture.id }.count == 1)
        #expect(combined.events.filter { $0.id == block.id }.count == 1)
        #expect(!combined.events.contains { $0.id == foreignEvent.id || $0.entity == .reminder })
        #expect(combined.tasks.filter { $0.id == shared.id }.count == 1)
        #expect(combined.tasks.filter { $0.id == databasesTask.id }.count == 1)
        #expect(combined.tasks.filter { $0.id == finishedTask.id }.count == 1)
        #expect(!combined.tasks.contains { $0.id == foreignTask.id || $0.id == gone.id || $0.entity == .event })
        #expect(Self.idSet(combined.deadlines) == [deadlineTask.id, deadlineEvent.id])
        #expect(combined.deadlines.count == 2)
        #expect(combined.openTaskCount == 2)
        #expect(combined.bookedSeconds == 2_100 + 600 + 300 + 2_100)
        #expect(Self.ids(combined.history) == [gone.id])

        let uniOnly = Projections.overview(areaIDs: [uni], in: snapshot)
        #expect(uniOnly.openTaskCount == 1)
        #expect(uniOnly.bookedSeconds == 2_100 + 300 + 2_100)
        #expect(Self.ids(uniOnly.history) == [gone.id])
        #expect(Self.idSet(uniOnly.deadlines) == [deadlineTask.id])

        let databasesOnly = Projections.overview(areaIDs: [databases], in: snapshot)
        #expect(databasesOnly.openTaskCount == 2)
        #expect(databasesOnly.bookedSeconds == 2_100 + 600)
        #expect(databasesOnly.history.isEmpty)
    }
}
