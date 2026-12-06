import Foundation
import MaatCore
import Observation

/// Zugriff auf Apple-Daten und fixe Kalender (L20) für die Einstellungen.
@MainActor @Observable public final class SettingsModel {
    public private(set) var access: [AppleEntity: AccessState]
    /// Alle Kalender und Listen in der Reihenfolge des Snapshots.
    public private(set) var calendars: [AppleCalendar]
    public private(set) var fixedCalendarIDs: Set<String>
    public private(set) var errorMessage: String?

    @ObservationIgnored private let environment: AppEnvironment

    public init(environment: AppEnvironment) {
        self.environment = environment
        self.access = [:]
        self.calendars = []
        self.fixedCalendarIDs = []
        self.errorMessage = nil
    }

    public func apply(_ snapshot: PlanningSnapshot) {
        access = snapshot.access
        calendars = snapshot.calendars
        fixedCalendarIDs = snapshot.fixedCalendarIDs
    }

    /// Liest den aktuellen Snapshot und übernimmt ihn.
    public func load() async {
        apply(await environment.reading.snapshot())
    }

    /// Fragt den Zugriff an und übernimmt den gelieferten Stand; bei Fehler bleibt der Stand.
    public func requestAccess(_ entity: AppleEntity) async {
        do {
            let state = try await environment.reading.requestAccess(entity)
            access[entity] = state
            errorMessage = nil
        } catch {
            errorMessage = MaatText.failure(
                "Der Zugriff auf \(MaatText.entityName(entity)) konnte nicht angefragt werden.",
                error
            )
        }
    }

    /// Setzt einen Kalender fix oder beweglich. Die Anzeige ändert sich erst nach Erfolg.
    public func setFixed(calendarID: String, _ fixed: Bool) async {
        do {
            try await environment.writing.setCalendarFixed(calendarID: calendarID, fixed)
            if fixed {
                fixedCalendarIDs.insert(calendarID)
            } else {
                fixedCalendarIDs.remove(calendarID)
            }
            errorMessage = nil
        } catch {
            errorMessage = MaatText.failure("Die Einstellung «fix» konnte nicht gespeichert werden.", error)
        }
    }

    /// Folgt neuen Snapshots, bis der Task abgebrochen wird oder der Strom endet.
    func follow() async {
        let snapshots = await environment.reading.updates()
        for await snapshot in snapshots {
            apply(snapshot)
        }
    }
}
