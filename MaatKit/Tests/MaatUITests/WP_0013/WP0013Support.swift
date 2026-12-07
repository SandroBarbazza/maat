import Foundation
import MaatCore
import MaatFakes
import MaatUI

/// Synthetischer Planungsstand für die Tests von WP_0013. Nur erfundene, generische Inhalte.
enum WP0013Fixtures {
    // MARK: Ziele

    static let listPrivate = "wp0013-liste-privat"
    static let listUni = "wp0013-liste-uni"
    static let listShared = "wp0013-liste-geteilt"
    static let calendarPrivate = "wp0013-kalender-privat"
    static let calendarUni = "wp0013-kalender-uni"
    static let calendarHolidays = "wp0013-kalender-feiertage"

    static let listPrivateTitle = "Privat"
    static let listUniTitle = "Uni"
    static let listSharedTitle = "Geteilt"
    static let calendarPrivateTitle = "Kalender Privat"
    static let calendarUniTitle = "Kalender Uni"
    static let calendarHolidaysTitle = "Feiertage"

    static var calendars: [AppleCalendar] {
        [
            UIFixtures.calendar(listPrivate, title: listPrivateTitle, entity: .reminder),
            UIFixtures.calendar(listUni, title: listUniTitle, entity: .reminder),
            UIFixtures.calendar(listShared, title: listSharedTitle, entity: .reminder, allowsModifications: false),
            UIFixtures.calendar(calendarPrivate, title: calendarPrivateTitle, entity: .event),
            UIFixtures.calendar(calendarUni, title: calendarUniTitle, entity: .event),
            UIFixtures.calendar(calendarHolidays, title: calendarHolidaysTitle, entity: .event, allowsModifications: false),
        ]
    }

    // MARK: Bereiche

    /// Bereich ohne Zielliste und ohne Zielkalender.
    static let areaWithoutTarget = Area(id: MaatID(), name: "Databases", sortIndex: 0)
    /// Bereich mit Zielliste `listUni` und Zielkalender `calendarUni`.
    static let areaWithTarget = Area(
        id: MaatID(), name: "Statistik", targetListID: listUni, targetCalendarID: calendarUni, sortIndex: 1
    )
    /// Weiterer Bereich ohne Ziele.
    static let areaHousehold = Area(id: MaatID(), name: "Haushalt", sortIndex: 2)

    static var areas: [Area] { [areaWithoutTarget, areaWithTarget, areaHousehold] }

    // MARK: Zeiten

    /// Dienstag, 8. Dezember 2026 (Europe/Zurich).
    static func dec8(_ hour: Int, _ minute: Int = 0) -> Date {
        UIFixtures.date(2026, 12, 8, hour, minute)
    }

    static func day(_ day: Int) -> DayKey {
        DayKey(year: 2026, month: 12, day: day)
    }

    /// Fälligkeit ohne Uhrzeit am Tag `day` im Dezember 2026.
    static func dueDay(_ day: Int) -> DueDate {
        DueDate(date: UIFixtures.date(2026, 12, day), hasTime: false)
    }

    // MARK: Einträge

    /// Aufgabe mit Apple-Wert und maat-Identität (`.record`).
    static func task(
        _ title: String,
        id: PlanItemID = .record(MaatID()),
        listID: String = listPrivate,
        due: DueDate? = dueDay(10),
        priority: Int = 5,
        notes: String? = "Aufgaben 1 bis 4",
        recurrence: RecurrenceRule? = nil,
        isCompleted: Bool = false,
        isReadOnly: Bool = false,
        areaIDs: Set<MaatID> = [],
        isDeadline: Bool = false,
        parent: PlanItemID? = nil,
        children: [PlanItemID] = [],
        deadline: PlanItemID? = nil,
        blockers: [Blocker] = [],
        earmarks: [DayKey] = [],
        estimateMinutes: Int? = nil,
        series: SeriesInfo? = nil
    ) -> PlanItem {
        let key = UIFixtures.appleKey(.reminder, calendarID: listID)
        var item = UIFixtures.planItem(
            title, id: id, entity: .reminder, calendarID: listID, isReadOnly: isReadOnly, areaIDs: areaIDs,
            isDeadline: isDeadline, kanban: isCompleted ? .done : .open, earmarks: earmarks,
            estimateMinutes: estimateMinutes
        )
        item.reminder = AppleReminder(
            key: key, title: title, due: due, priority: priority, isCompleted: isCompleted,
            completionDate: isCompleted ? UIFixtures.referenceDate : nil, notes: notes,
            recurrence: recurrence, hasAlarms: true
        )
        item.parent = parent
        item.children = children
        item.deadline = deadline
        item.blockers = blockers
        item.series = series
        return item
    }

    /// Termin mit Apple-Wert und maat-Identität (`.record`).
    static func event(
        _ title: String,
        id: PlanItemID = .record(MaatID()),
        calendarID: String = calendarPrivate,
        start: Date = dec8(10),
        end: Date = dec8(11),
        isAllDay: Bool = false,
        location: String? = "Raum 2",
        notes: String? = "Unterlagen mitnehmen",
        isReadOnly: Bool = false,
        areaIDs: Set<MaatID> = [],
        isWorkBlock: Bool = false,
        isDeadline: Bool = false,
        checklist: [PlanItemID] = [],
        seriesOccurrence: Date? = nil
    ) -> PlanItem {
        var key = UIFixtures.appleKey(.event, calendarID: calendarID)
        key.occurrenceDate = seriesOccurrence
        var item = UIFixtures.planItem(
            title, id: id, entity: .event, calendarID: calendarID, isReadOnly: isReadOnly, areaIDs: areaIDs,
            isWorkBlock: isWorkBlock, isDeadline: isDeadline
        )
        item.event = MaatCore.AppleEvent(
            key: key, title: title, start: start, end: end, isAllDay: isAllDay, location: location, notes: notes,
            recurrence: seriesOccurrence == nil ? nil : RecurrenceRule(frequency: .weekly, interval: 1),
            isDetached: false, hasAlarms: true
        )
        item.checklist = checklist
        return item
    }

    static func snapshot(items: [PlanItem] = []) -> PlanningSnapshot {
        UIFixtures.snapshot(calendars: calendars, areas: areas, items: items)
    }

    // MARK: Vorschläge

    static func taskDraft(_ title: String = "Übung 5") -> TaskDraft {
        TaskDraft(title: title, due: dueDay(11), priority: 1, notes: "Kapitel 4 lesen", isDeadline: false)
    }

    static func eventDraft(_ title: String = "Lernblock Statistik") -> EventPlanDraft {
        EventPlanDraft(
            title: title, start: dec8(14), end: dec8(15, 30), isAllDay: false, notes: "Skript Kapitel 2",
            isWorkBlock: false, tasks: []
        )
    }

    static func review(
        _ proposal: Proposal,
        token: String,
        current: ItemValues? = nil,
        isStale: Bool = false
    ) -> ProposalReview {
        ProposalReview(
            proposal: proposal,
            actions: proposal.actions.map {
                ActionReview(
                    actionID: $0.id, current: current ?? $0.original, isStale: isStale, conflicts: [],
                    isExecutable: true
                )
            },
            reviewToken: token
        )
    }
}

/// Testumgebung aus Doubles, Navigation mit offenem Editor-Sheet und dem Modell.
@MainActor
struct WP0013Harness {
    let world: UITestEnvironment
    let navigation: NavigationModel
    let model: EditorModel
    let request: EditorRequest
    /// Das Sheet, das beim Erzeugen geöffnet wurde.
    let openSheet: SheetRequest

    var writing: PlanningWritingDouble { world.writing }
    var reading: PlanningReadingDouble { world.reading }
    var proposals: ProposalReviewingDouble { world.proposals }

    init(_ request: EditorRequest, snapshot: PlanningSnapshot = WP0013Fixtures.snapshot(), proposals: [Proposal] = []) {
        let world = UITestEnvironment(
            reading: PlanningReadingDouble(snapshot: snapshot),
            proposals: ProposalReviewingDouble(pending: proposals)
        )
        let navigation = world.makeNavigation()
        let sheet = SheetRequest.editor(request)
        navigation.present(sheet)
        self.world = world
        self.navigation = navigation
        self.request = request
        self.openSheet = sheet
        self.model = EditorModel(request: request, environment: world.environment, navigation: navigation)
    }

    /// Ob das Editor-Sheet noch offen ist.
    var isSheetOpen: Bool { navigation.sheet == openSheet }

    // MARK: Aufrufe von `writing`

    var createdTasks: [TaskDraft] {
        writing.calls.compactMap { if case .createTask(let draft) = $0 { return draft } else { return nil } }
    }

    var createdEvents: [EventPlanDraft] {
        writing.calls.compactMap { if case .createEvent(let draft) = $0 { return draft } else { return nil } }
    }

    var taskUpdates: [(id: PlanItemID, patch: TaskPatch)] {
        writing.calls.compactMap { if case .updateTask(let id, let patch) = $0 { return (id, patch) } else { return nil } }
    }

    var eventUpdates: [(id: PlanItemID, patch: EventPatch, span: SeriesSpan)] {
        writing.calls.compactMap {
            if case .updateEvent(let id, let patch, let span) = $0 { return (id, patch, span) } else { return nil }
        }
    }

    /// Methoden aller Aufrufe von `writing` als Menge.
    var writingMethods: Set<PlanningWritingDouble.Call.Method> { Set(writing.calledMethods) }

    /// Position des ersten Aufrufs der Methode, sonst `nil`.
    func firstIndex(of method: PlanningWritingDouble.Call.Method) -> Int? {
        writing.calls.firstIndex { $0.method == method }
    }

    // MARK: Aufrufe von `proposals`

    var confirmCalls: [(id: MaatID, selected: Set<MaatID>, replacing: [MaatID: ActionPayload], token: String)] {
        proposals.calls.compactMap {
            if case .confirm(let id, let selected, let replacing, let token) = $0 {
                return (id, selected, replacing, token)
            }
            return nil
        }
    }
}
