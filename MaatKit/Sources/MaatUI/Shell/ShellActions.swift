import Foundation
import MaatCore

/// Gemeinsame Handgriffe von Fenster, Symbolleiste und Menübefehlen.
@MainActor enum ShellActions {
    /// Der heutige Tag nach der Uhr der Umgebung.
    static func today(in environment: AppEnvironment) -> DayKey {
        DayKey(environment.clock.now(), calendar: environment.clock.calendar)
    }

    /// Neue Aufgabe; in einem Bereich mit diesem Bereich vorbelegt.
    static func newTaskRequest(for route: AppRoute) -> SheetRequest {
        .editor(.newTask(NewTaskSeed(areaID: areaID(of: route))))
    }

    /// Neuer Termin ohne vorgewählte Zeit; in einem Bereich mit diesem Bereich vorbelegt.
    static func newEventRequest(for route: AppRoute) -> SheetRequest {
        .editor(.newEvent(NewEventSeed(areaID: areaID(of: route), isWorkBlock: false, tasks: [])))
    }

    static func title(for route: AppRoute, areas: [Area]) -> String {
        switch route {
        case .today:
            return "Heute"
        case .week:
            return "Woche"
        case .kanban:
            return "Kanban"
        case .area(let areaID):
            let name = areas.first { $0.id == areaID }?.name ?? ""
            return name.isEmpty ? "Bereich" : name
        case .settings:
            return "Einstellungen"
        }
    }

    private static func areaID(of route: AppRoute) -> MaatID? {
        if case .area(let areaID) = route {
            return areaID
        }
        return nil
    }
}
