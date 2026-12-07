import Foundation
@_spi(UserInterface) import MaatCore
import Observation

/// Prüfung eines Vorschlags im Vorschlagsfenster. Bestätigt oder verwirft nur auf ausdrücklichen
/// Aufruf von `confirm` bzw. `cancel` (Klick des Nutzers); `load` prüft nur.
/// Eine Bestätigung geht höchstens einmal hinaus, mit genau der Auswahl und dem Prüfschlüssel
/// der gezeigten Prüfung. Eine veraltete Prüfung wird nie stillschweigend bestätigt.
@MainActor @Observable public final class ProposalModel {
    public private(set) var review: ProposalReview?
    /// Vorgabe nach `load`: alle ausführbaren Aktionen.
    public private(set) var selected: Set<MaatID>
    public private(set) var originLabel: String
    public private(set) var staleNotice: String?
    public private(set) var errorMessage: String?
    /// Antwort von `confirm`, mit dem Ergebnis je Aktion.
    public private(set) var outcome: Proposal?
    /// Eine Bestätigung oder ein Verwerfen läuft.
    public private(set) var isWorking: Bool
    /// Bestätigt; ein weiteres `confirm` ruft nichts mehr auf.
    public private(set) var isConfirmed: Bool
    public private(set) var isCancelled: Bool

    @ObservationIgnored private let proposalID: MaatID
    @ObservationIgnored private let environment: AppEnvironment
    @ObservationIgnored private let navigation: NavigationModel
    @ObservationIgnored private var calendarNames: [String: String]

    public init(proposalID: MaatID, environment: AppEnvironment, navigation: NavigationModel) {
        self.proposalID = proposalID
        self.environment = environment
        self.navigation = navigation
        self.review = nil
        self.selected = []
        self.originLabel = ""
        self.staleNotice = nil
        self.errorMessage = nil
        self.outcome = nil
        self.isWorking = false
        self.isConfirmed = false
        self.isCancelled = false
        self.calendarNames = [:]
    }

    /// Aktionen in Vorschlagsreihenfolge; nach der Bestätigung mit Ergebnis.
    public var actions: [ProposedAction] {
        outcome?.actions ?? review?.proposal.actions ?? []
    }

    /// Ausstehend und noch nicht entschieden: Bestätigen und Verwerfen sind möglich.
    public var isOpen: Bool {
        guard let review, !isConfirmed, !isCancelled else {
            return false
        }
        switch review.proposal.status {
        case .pending, .partiallyConfirmed:
            return true
        case .confirmed, .cancelled:
            return false
        }
    }

    public var canConfirm: Bool {
        isOpen && !isWorking && !selected.isEmpty
    }

    /// Liest die Prüfung; wählt alle ausführbaren Aktionen. Bestätigt und verwirft nichts.
    public func load() async {
        guard !isWorking else {
            return
        }
        errorMessage = nil
        await loadCalendarNames()
        do {
            let loaded = try await environment.proposals.review(proposalID)
            apply(loaded)
            selected = Set(loaded.actions.filter(\.isExecutable).map(\.actionID))
            if !isOpen, !isConfirmed, !isCancelled {
                errorMessage = "Über diesen Vorschlag ist bereits entschieden."
            }
        } catch {
            errorMessage = MaatText.failure("Der Vorschlag konnte nicht geladen werden.", error)
        }
    }

    /// Wählt eine ausführbare Aktion an oder ab; ändert sonst nichts.
    public func toggle(_ actionID: MaatID) {
        guard isOpen, !isWorking, isExecutable(actionID) else {
            return
        }
        if selected.contains(actionID) {
            selected.remove(actionID)
        } else {
            selected.insert(actionID)
        }
    }

    public func isExecutable(_ actionID: MaatID) -> Bool {
        actionReview(actionID)?.isExecutable ?? false
    }

    public func actionReview(_ actionID: MaatID) -> ActionReview? {
        review?.actions.first { $0.actionID == actionID }
    }

    /// Aktion, Ziel, ursprüngliche und vorgeschlagene Werte, bei Serien die Reichweite.
    public func actionText(_ action: ProposedAction) -> String {
        ProposalText.describe(
            action,
            current: actionReview(action.id)?.current,
            calendarNames: calendarNames,
            calendar: environment.clock.calendar
        )
    }

    /// Tatsächlicher Stand des Ziels, wenn er sich seit dem Vorschlag geändert hat.
    public func currentText(_ action: ProposedAction) -> String? {
        guard let review = actionReview(action.id), let current = review.current else {
            return nil
        }
        guard review.isStale || (action.original != nil && action.original != current) else {
            return nil
        }
        return ProposalText.current(current, calendarNames: calendarNames, calendar: environment.clock.calendar)
    }

    public func conflictTexts(_ action: ProposedAction) -> [String] {
        (actionReview(action.id)?.conflicts ?? []).map {
            ProposalText.conflict($0, calendar: environment.clock.calendar)
        }
    }

    /// Ergebnis der Aktion nach der Bestätigung.
    public func resultText(_ action: ProposedAction) -> String? {
        guard outcome != nil, let result = action.outcome else {
            return nil
        }
        return ProposalText.outcome(result)
    }

    public func isFailed(_ action: ProposedAction) -> Bool {
        if case .failed? = action.outcome {
            return true
        }
        return false
    }

    /// Bestätigt genau die gewählten Aktionen mit dem Prüfschlüssel der gezeigten Prüfung.
    /// Ohne Fehler schliesst das Fenster; bei `stale` wird neu geprüft und nichts bestätigt.
    public func confirm() async {
        guard let review, canConfirm else {
            return
        }
        let chosen = selected
        let token = review.reviewToken
        isWorking = true
        defer { isWorking = false }
        errorMessage = nil

        let confirmed: Proposal
        do {
            confirmed = try await environment.proposals.confirm(
                proposalID,
                selected: chosen,
                replacing: [:],
                reviewToken: token,
                by: UserConfirmation()
            )
        } catch {
            if case .stale? = error as? MaatError {
                staleNotice = "Ein Eintrag hat sich seit der Prüfung geändert. Unten steht der aktuelle Stand; bitte erneut prüfen und bestätigen."
                await reloadAfterStale()
            } else {
                errorMessage = MaatText.failure("Der Vorschlag konnte nicht bestätigt werden.", error)
            }
            return
        }

        isConfirmed = true
        outcome = confirmed
        staleNotice = nil
        if confirmed.actions.contains(where: isFailed) {
            errorMessage = "Nicht alle Aktionen konnten ausgeführt werden. Das Ergebnis steht bei jeder Aktion."
        } else {
            navigation.dismissSheet()
        }
    }

    /// Verwirft den Vorschlag; führt nichts aus. Nach einer Entscheidung schliesst es nur.
    public func cancel() async {
        guard !isWorking else {
            return
        }
        guard !isConfirmed, !isCancelled else {
            navigation.dismissSheet()
            return
        }
        isWorking = true
        defer { isWorking = false }
        errorMessage = nil
        do {
            try await environment.proposals.cancel(proposalID, by: UserConfirmation())
        } catch {
            errorMessage = MaatText.failure("Der Vorschlag konnte nicht verworfen werden.", error)
            return
        }
        isCancelled = true
        navigation.dismissSheet()
    }

    /// Schliesst das Fenster ohne Entscheidung; der Vorschlag bleibt ausstehend.
    public func close() {
        navigation.dismissSheet()
    }

    // MARK: Intern

    private func apply(_ loaded: ProposalReview) {
        review = loaded
        originLabel = ProposalRouting.originLabel(loaded.proposal.origin)
    }

    /// Neue Prüfung nach `stale`; die Auswahl bleibt für weiterhin ausführbare Aktionen.
    private func reloadAfterStale() async {
        do {
            let loaded = try await environment.proposals.review(proposalID)
            let executable = Set(loaded.actions.filter(\.isExecutable).map(\.actionID))
            apply(loaded)
            selected = selected.intersection(executable)
        } catch {
            review = nil
            selected = []
            errorMessage = MaatText.failure("Der aktuelle Stand konnte nicht geladen werden.", error)
        }
    }

    private func loadCalendarNames() async {
        let snapshot = await environment.reading.snapshot()
        var names: [String: String] = [:]
        for calendar in snapshot.calendars {
            names[calendar.id] = calendar.title
        }
        calendarNames = names
    }
}
