import Foundation
import MaatCore
import Observation

/// Freigaben für alle Modelle und MCP-Clients (L22). Vorgabe: nichts freigegeben.
/// Zeigt immer den gespeicherten Stand, nach jedem Schreiben neu gelesen, nie einen
/// vorweggenommenen.
@MainActor @Observable public final class AccessPolicyModel {
    /// Kalender und Erinnerungslisten aus dem Planungsstand.
    public private(set) var calendars: [AppleCalendar]
    public private(set) var allowedCalendarIDs: Set<String>
    public private(set) var allowedActions: Set<ModelAction>
    public private(set) var errorMessage: String?
    public private(set) var isSaving: Bool

    @ObservationIgnored private let environment: AppEnvironment

    public init(environment: AppEnvironment) {
        self.environment = environment
        self.calendars = []
        self.allowedCalendarIDs = []
        self.allowedActions = []
        self.errorMessage = nil
        self.isSaving = false
    }

    /// Liest Quellen und gespeicherte Freigabe; schreibt nichts.
    public func load() async {
        let snapshot = await environment.reading.snapshot()
        calendars = snapshot.calendars.sorted { lhs, rhs in
            if lhs.entity != rhs.entity {
                return lhs.entity == .event
            }
            if lhs.title != rhs.title {
                return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
            }
            return lhs.id < rhs.id
        }
        do {
            try await refresh()
            errorMessage = nil
        } catch {
            errorMessage = MaatText.failure("Die Freigaben konnten nicht gelesen werden.", error)
        }
    }

    public func setCalendar(_ id: String, allowed: Bool) async {
        await update { policy in
            if allowed {
                policy.allowedCalendarIDs.insert(id)
            } else {
                policy.allowedCalendarIDs.remove(id)
            }
        }
    }

    public func setAction(_ action: ModelAction, allowed: Bool) async {
        await update { policy in
            if allowed {
                policy.allowedActions.insert(action)
            } else {
                policy.allowedActions.remove(action)
            }
        }
    }

    public func actionTitle(_ action: ModelAction) -> String {
        switch action {
        case .readEvents:
            return "Termine lesen"
        case .readReminders:
            return "Erinnerungen lesen"
        case .readFreeBusy:
            return "Freie Zeiten lesen (ohne Titel)"
        case .readAreas:
            return "Bereiche lesen"
        case .readTime:
            return "Zeitbuchungen lesen"
        case .proposeCreate:
            return "Anlegen vorschlagen"
        case .proposeUpdate:
            return "Ändern vorschlagen"
        case .proposeComplete:
            return "Erledigen vorschlagen"
        case .proposeMove:
            return "Verschieben vorschlagen"
        }
    }

    // MARK: Intern

    /// Liest die gespeicherte Freigabe, ändert genau eine Menge, schreibt sie und liest danach
    /// den gespeicherten Stand neu.
    private func update(_ change: (inout ModelAccessPolicy) -> Void) async {
        guard !isSaving else {
            return
        }
        isSaving = true
        defer { isSaving = false }
        errorMessage = nil
        do {
            let stored = try await environment.policy.policy()
            var next = ModelAccessPolicy(
                id: ModelAccessPolicy.singletonID,
                allowedCalendarIDs: stored.allowedCalendarIDs,
                allowedActions: stored.allowedActions,
                updatedAt: environment.clock.now()
            )
            change(&next)
            try await environment.policy.setPolicy(next)
        } catch {
            errorMessage = MaatText.failure("Die Freigabe konnte nicht gespeichert werden.", error)
        }
        do {
            try await refresh()
        } catch {
            if errorMessage == nil {
                errorMessage = MaatText.failure("Die Freigaben konnten nicht gelesen werden.", error)
            }
        }
    }

    private func refresh() async throws {
        let stored = try await environment.policy.policy()
        allowedCalendarIDs = stored.allowedCalendarIDs
        allowedActions = stored.allowedActions
    }
}
