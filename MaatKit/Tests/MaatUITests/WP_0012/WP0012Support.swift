import Foundation
import MaatCore
import MaatFakes
import MaatUI

/// Synthetische Bereiche, Aufgaben und Quellen für die Tests von WP_0012. Nur erfundene, generische Inhalte.
enum WP0012Fixtures {
    static let t0 = UIFixtures.referenceDate

    /// Aufgabe mit fester Spalte; `blockers` nennt offene Voraussetzungen.
    static func task(
        _ title: String,
        column: KanbanColumn,
        areas: Set<MaatID> = [],
        booked: Int = 0,
        blockers: [Blocker] = [],
        listID: String = "liste-1"
    ) -> PlanItem {
        var item = UIFixtures.taskItem(
            title, listID: listID, isCompleted: column == .done, areaIDs: areas, kanban: column
        )
        item.bookedSeconds = booked
        item.blockers = blockers
        return item
    }

    /// Gelöschte Aufgabe für den Verlauf.
    static func deletedTask(_ title: String, areas: Set<MaatID>, booked: Int) -> PlanItem {
        var item = UIFixtures.taskItem(title, areaIDs: areas, kanban: .open)
        item.linkState = .deleted(at: t0.addingTimeInterval(-3_600))
        item.bookedSeconds = booked
        return item
    }

    /// Alle Karten eines Bretts in Spaltenreihenfolge.
    static func cards(_ board: KanbanBoard) -> [PlanItem] {
        board.open + board.inProgress + board.blocked + board.done
    }

    /// Spalte, in der die Karte mit `id` liegt (`nil`: nicht auf dem Brett).
    static func column(of id: PlanItemID, in board: KanbanBoard) -> KanbanColumn? {
        if board.open.contains(where: { $0.id == id }) { return .open }
        if board.inProgress.contains(where: { $0.id == id }) { return .inProgress }
        if board.blocked.contains(where: { $0.id == id }) { return .blocked }
        if board.done.contains(where: { $0.id == id }) { return .done }
        return nil
    }
}

/// Planungsstand mit zwei Bereichen und Aufgaben in allen vier Spalten.
struct WP0012Plan {
    var areaA: Area
    var areaB: Area
    /// Offen, nur Bereich A, 10 Minuten gebucht.
    var openTask: PlanItem
    /// In Arbeit, Bereiche A und B, 35 Minuten gebucht.
    var sharedTask: PlanItem
    /// Geblockt durch zwei offene Voraussetzungen, Bereich B.
    var blockedTask: PlanItem
    /// Voraussetzungen der geblockten Aufgabe.
    var prerequisiteOne: PlanItem
    var prerequisiteTwo: PlanItem
    /// Begonnen, weiterhin mit offener Voraussetzung (P9), Bereich A.
    var startedBlocked: PlanItem
    /// Erledigt, Bereich A.
    var doneTask: PlanItem
    /// Ohne Bereich.
    var unassigned: PlanItem
    /// Frist und Termin in Bereich A (nicht auf dem Brett).
    var deadline: PlanItem
    var event: PlanItem
    /// Gelöschte Aufgabe mit 35 Minuten im Verlauf von Bereich A.
    var deleted: PlanItem

    init() {
        areaA = UIFixtures.area("Bereich Alpha", sortIndex: 0)
        areaB = UIFixtures.area("Bereich Beta", sortIndex: 1)
        let a = areaA.id
        let b = areaB.id
        prerequisiteOne = WP0012Fixtures.task("Daten sammeln", column: .open, areas: [b])
        prerequisiteTwo = WP0012Fixtures.task("Vorlage holen", column: .open)
        openTask = WP0012Fixtures.task("Skript lesen", column: .open, areas: [a], booked: 600)
        sharedTask = WP0012Fixtures.task("Übung 2 lösen", column: .inProgress, areas: [a, b], booked: 2_100)
        blockedTask = WP0012Fixtures.task(
            "Bericht schreiben", column: .blocked, areas: [b],
            blockers: [
                Blocker(prerequisite: prerequisiteOne.id, title: prerequisiteOne.title),
                Blocker(prerequisite: prerequisiteTwo.id, title: prerequisiteTwo.title),
            ]
        )
        startedBlocked = WP0012Fixtures.task(
            "Folien entwerfen", column: .inProgress, areas: [a],
            blockers: [Blocker(prerequisite: prerequisiteOne.id, title: prerequisiteOne.title)]
        )
        doneTask = WP0012Fixtures.task("Anmeldung abschicken", column: .done, areas: [a], booked: 300)
        unassigned = WP0012Fixtures.task("Einkauf planen", column: .open)
        deadline = UIFixtures.taskItem("Abgabe Projekt", areaIDs: [a], isDeadline: true)
        let start = UIFixtures.date(2026, 12, 8, 10)
        event = UIFixtures.eventItem("Vorlesung", start: start, end: start.addingTimeInterval(5_400), areaIDs: [a])
        deleted = WP0012Fixtures.deletedTask("Altes Protokoll", areas: [a], booked: 2_100)
    }

    var items: [PlanItem] {
        [openTask, sharedTask, blockedTask, prerequisiteOne, prerequisiteTwo, startedBlocked, doneTask, unassigned, deadline, event]
    }

    var snapshot: PlanningSnapshot {
        UIFixtures.snapshot(areas: [areaA, areaB], items: items, history: [deleted])
    }
}

/// Umgebung aus Doubles plus `KanbanModel`.
@MainActor
struct WP0012KanbanHarness {
    let world: UITestEnvironment
    let navigation: NavigationModel
    let model: KanbanModel
    let plan: WP0012Plan

    init(applySnapshot: Bool = true) {
        world = UITestEnvironment()
        navigation = world.makeNavigation()
        plan = WP0012Plan()
        world.reading.snapshotValue = plan.snapshot
        model = KanbanModel(environment: world.environment, navigation: navigation)
        if applySnapshot {
            model.apply(plan.snapshot)
        }
    }
}

/// Eine Kanban-Bewegung von `from` nach `to` mit erwartetem Ergebnis.
struct WP0012Move: Sendable, CustomStringConvertible {
    var from: KanbanColumn
    var to: KanbanColumn

    var description: String { "\(from.rawValue) → \(to.rawValue)" }

    /// Erlaubte Züge laut WP «Enthalten». `done → done` bleibt ungeprüft.
    static let allowed: [WP0012Move] = [
        WP0012Move(from: .open, to: .inProgress),
        WP0012Move(from: .blocked, to: .inProgress),
        WP0012Move(from: .open, to: .done),
        WP0012Move(from: .inProgress, to: .done),
        WP0012Move(from: .blocked, to: .done),
        WP0012Move(from: .done, to: .open),
        WP0012Move(from: .done, to: .inProgress),
    ]

    static let forbidden: [WP0012Move] = [
        WP0012Move(from: .open, to: .open),
        WP0012Move(from: .open, to: .blocked),
        WP0012Move(from: .inProgress, to: .open),
        WP0012Move(from: .inProgress, to: .inProgress),
        WP0012Move(from: .inProgress, to: .blocked),
        WP0012Move(from: .blocked, to: .open),
        WP0012Move(from: .blocked, to: .blocked),
        WP0012Move(from: .done, to: .blocked),
    ]
}

/// Ein Planungsstand mit genau einer Aufgabe je Spalte, für Zugtests.
struct WP0012ColumnPlan {
    var area: Area
    var byColumn: [KanbanColumn: PlanItem]

    init() {
        area = UIFixtures.area("Bereich Alpha", sortIndex: 0)
        let prerequisite = WP0012Fixtures.task("Voraussetzung", column: .open)
        var map: [KanbanColumn: PlanItem] = [:]
        map[.open] = WP0012Fixtures.task("Karte offen", column: .open, areas: [area.id])
        map[.inProgress] = WP0012Fixtures.task("Karte in Arbeit", column: .inProgress, areas: [area.id])
        map[.blocked] = WP0012Fixtures.task(
            "Karte geblockt", column: .blocked, areas: [area.id],
            blockers: [Blocker(prerequisite: prerequisite.id, title: prerequisite.title)]
        )
        map[.done] = WP0012Fixtures.task("Karte erledigt", column: .done, areas: [area.id])
        byColumn = map
        self.prerequisite = prerequisite
    }

    var prerequisite: PlanItem

    var snapshot: PlanningSnapshot {
        let cards = KanbanColumn.allCases.compactMap { byColumn[$0] }
        return UIFixtures.snapshot(areas: [area], items: cards + [prerequisite])
    }
}

/// Bereich mit Quellen und Kalendern für `AreaModel` und `AreaEditorModel`.
struct WP0012AreaPlan {
    var area: Area
    var other: Area
    var calendars: [AppleCalendar]
    var sources: [AreaSource]
    var event: PlanItem
    var task: PlanItem
    var sharedTask: PlanItem
    var deadline: PlanItem
    var otherOnly: PlanItem
    var deleted: PlanItem

    init() {
        area = Area(
            id: MaatID(), name: "Bereich Alpha", colorName: "blau", targetListID: "liste-a",
            targetCalendarID: nil, sortIndex: 0, archivedAt: nil
        )
        other = UIFixtures.area("Bereich Beta", sortIndex: 1)
        calendars = [
            UIFixtures.calendar("kal-a", title: "Kalender A"),
            UIFixtures.calendar("kal-b", title: "Kalender B"),
            UIFixtures.calendar("kal-ro", title: "Feiertage", allowsModifications: false),
            UIFixtures.calendar("liste-a", title: "Liste A", entity: .reminder),
            UIFixtures.calendar("liste-b", title: "Liste B", entity: .reminder),
            UIFixtures.calendar("liste-ro", title: "Geteilt", entity: .reminder, allowsModifications: false),
        ]
        sources = [
            AreaSource(id: MaatID(), areaID: area.id, calendarID: "kal-a", entity: .event),
            AreaSource(id: MaatID(), areaID: area.id, calendarID: "liste-b", entity: .reminder),
            AreaSource(id: MaatID(), areaID: other.id, calendarID: "liste-a", entity: .reminder),
        ]
        let x = area.id
        let start = UIFixtures.date(2026, 12, 8, 10)
        event = UIFixtures.eventItem("Seminar", start: start, end: start.addingTimeInterval(3_600), calendarID: "kal-a", areaIDs: [x])
        task = WP0012Fixtures.task("Kapitel lesen", column: .open, areas: [x], booked: 600, listID: "liste-b")
        sharedTask = WP0012Fixtures.task("Übung 2 lösen", column: .inProgress, areas: [x, other.id], booked: 2_100)
        deadline = UIFixtures.taskItem("Abgabe Projekt", areaIDs: [x], isDeadline: true)
        otherOnly = WP0012Fixtures.task("Fremde Aufgabe", column: .open, areas: [other.id], booked: 900)
        deleted = WP0012Fixtures.deletedTask("Altes Protokoll", areas: [x], booked: 2_100)
    }

    var snapshot: PlanningSnapshot {
        UIFixtures.snapshot(
            calendars: calendars,
            areas: [area, other],
            areaSources: sources,
            items: [event, task, sharedTask, deadline, otherOnly],
            history: [deleted]
        )
    }

    /// Kalender mit `id`; fehlt er, ein Ersatz mit dieser ID (macht den Test rot statt abzubrechen).
    func calendar(_ id: String) -> AppleCalendar {
        calendars.first { $0.id == id } ?? UIFixtures.calendar(id)
    }
}
