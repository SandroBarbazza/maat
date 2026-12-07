import Foundation
import MaatCore
import Observation

/// Bearbeiten eines Bereichs: Name, verknüpfte Quellen, Zielliste und Zielkalender.
/// Name und Ziele schreibt erst `save`; eine Quelle schreibt `setSource` sofort.
/// Entfernen löscht nur den Bereich, nie Termine oder Aufgaben.
@MainActor @Observable public final class AreaEditorModel {
    public var name: String
    public var targetListID: String?
    public var targetCalendarID: String?
    /// Alle Kalender des Stands, auch schreibgeschützte (als Quelle verknüpfbar).
    public private(set) var calendars: [AppleCalendar]
    /// Alle Erinnerungslisten des Stands, auch schreibgeschützte.
    public private(set) var lists: [AppleCalendar]
    public private(set) var linkedSourceIDs: Set<String>
    public private(set) var errorMessage: String?

    /// Quellen, deren Schreibvorgang läuft; die Ansicht sperrt deren Schalter.
    private(set) var pendingSourceIDs: Set<String>

    @ObservationIgnored private let areaID: MaatID
    @ObservationIgnored private let environment: AppEnvironment
    /// Zuletzt geladener bzw. gespeicherter Bereich; `nil`, wenn er nicht existiert.
    @ObservationIgnored private var loaded: Area?

    public init(areaID: MaatID, environment: AppEnvironment) {
        self.areaID = areaID
        self.environment = environment
        self.name = ""
        self.targetListID = nil
        self.targetCalendarID = nil
        self.calendars = []
        self.lists = []
        self.linkedSourceIDs = []
        self.errorMessage = nil
        self.pendingSourceIDs = []
        self.loaded = nil
    }

    public func load() async {
        errorMessage = nil
        let snapshot = await environment.reading.snapshot()
        calendars = snapshot.calendars.filter { $0.entity == .event }
        lists = snapshot.calendars.filter { $0.entity == .reminder }
        linkedSourceIDs = Set(snapshot.areaSources.filter { $0.areaID == areaID }.map(\.calendarID))
        guard let area = snapshot.areas.first(where: { $0.id == areaID }) else {
            loaded = nil
            errorMessage = "Der Bereich existiert nicht mehr."
            return
        }
        loaded = area
        name = area.name
        targetListID = area.targetListID
        targetCalendarID = area.targetCalendarID
    }

    /// Schreibt Name (ohne führende und folgende Leerzeichen) und Ziele mit genau einem
    /// `saveArea`; ID, Farbe, Sortierung und Archivierung bleiben. Ohne Änderung kein Aufruf.
    public func save() async -> Bool {
        errorMessage = nil
        guard let loaded else {
            errorMessage = "Der Bereich existiert nicht mehr."
            return false
        }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorMessage = "Der Bereich braucht einen Namen."
            return false
        }
        var updated = loaded
        updated.name = trimmed
        updated.targetListID = targetListID
        updated.targetCalendarID = targetCalendarID
        guard updated != loaded else {
            name = trimmed
            return true
        }
        do {
            try await environment.writing.saveArea(updated)
            self.loaded = updated
            name = trimmed
            return true
        } catch {
            errorMessage = MaatText.failure("Der Bereich konnte nicht gespeichert werden.", error)
            return false
        }
    }

    /// Verknüpft oder löst eine ganze Quelle sofort; ohne Änderung des Stands kein Aufruf.
    public func setSource(_ calendar: AppleCalendar, linked: Bool) async {
        errorMessage = nil
        guard linkedSourceIDs.contains(calendar.id) != linked,
              !pendingSourceIDs.contains(calendar.id) else {
            return
        }
        pendingSourceIDs.insert(calendar.id)
        defer {
            pendingSourceIDs.remove(calendar.id)
        }
        do {
            try await environment.writing.setSource(
                calendarID: calendar.id,
                entity: calendar.entity,
                areaID: areaID,
                linked: linked
            )
            if linked {
                linkedSourceIDs.insert(calendar.id)
            } else {
                linkedSourceIDs.remove(calendar.id)
            }
        } catch {
            errorMessage = MaatText.failure(
                linked ? "Die Quelle konnte nicht verknüpft werden." : "Die Quelle konnte nicht gelöst werden.",
                error
            )
        }
    }

    /// Entfernt nur den Bereich; die Rückfrage stellt die Ansicht.
    public func remove() async -> Bool {
        errorMessage = nil
        guard loaded != nil else {
            errorMessage = "Der Bereich existiert nicht mehr."
            return false
        }
        do {
            try await environment.writing.removeArea(areaID)
            return true
        } catch {
            errorMessage = MaatText.failure("Der Bereich konnte nicht gelöscht werden.", error)
            return false
        }
    }

    // MARK: - Hilfen der Ansicht

    /// Als Zielliste wählbar: nur beschreibbare Listen.
    var writableLists: [AppleCalendar] {
        lists.filter(\.allowsModifications)
    }

    /// Als Zielkalender wählbar: nur beschreibbare Kalender.
    var writableCalendars: [AppleCalendar] {
        calendars.filter(\.allowsModifications)
    }
}
