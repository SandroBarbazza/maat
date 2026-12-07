import Foundation
import MaatCore
import Observation

/// Umplanungsfenster: Konflikte, Kette der vorgeschlagenen Änderungen, Einzelauswahl und
/// gemeinsame Bestätigung (S14, S15).
///
/// Sicherheitseigenschaften liegen im Modell, nicht in der Ansicht:
/// - Vor `confirm()` wird nie geschrieben; `load`, `toggle` und die Textfunktionen lesen nur.
/// - `confirm()` sendet genau die ausgewählten, noch nicht übernommenen Änderungen des Plans.
/// - Übernommene Änderungen merkt sich das Modell für seine ganze Lebensdauer und sendet sie nie
///   erneut; ein zweiter Aufruf während einer laufenden Bestätigung sendet nichts.
@MainActor @Observable public final class RescheduleModel {
    public private(set) var plan: ReschedulePlan?
    /// Vorgabe: alle Änderungen des Plans.
    public private(set) var selected: Set<MaatID>
    public private(set) var isApplying: Bool
    /// Zusammengeführte Sicht über alle Bestätigungen: alle bisher übernommenen IDs in
    /// Reihenfolge, für fehlgeschlagene IDs der jeweils letzte Fehler.
    public private(set) var result: ApplyResult?
    public private(set) var errorMessage: String?

    /// Bisher übernommene Änderungen in Reihenfolge; werden nie erneut gesendet.
    private var appliedOrder: [MaatID]
    private var appliedIDs: Set<MaatID>
    /// Letzter Fehler je fehlgeschlagener, noch nicht übernommener Änderung.
    private var failures: [MaatID: MaatError]

    @ObservationIgnored private let request: MoveRequest?
    @ObservationIgnored private let environment: AppEnvironment
    @ObservationIgnored private let navigation: NavigationModel
    @ObservationIgnored private var hasStartedLoading: Bool

    /// Plan wird erst mit `load()` über `rescheduling.plan(_:)` berechnet.
    public init(request: MoveRequest, environment: AppEnvironment, navigation: NavigationModel) {
        self.request = request
        self.environment = environment
        self.navigation = navigation
        self.plan = nil
        self.selected = []
        self.isApplying = false
        self.result = nil
        self.errorMessage = nil
        self.appliedOrder = []
        self.appliedIDs = []
        self.failures = [:]
        self.hasStartedLoading = false
    }

    /// Fertiger Plan, z. B. vom Timer oder aus einem Vorschlag; `load()` ruft nichts auf.
    public init(plan: ReschedulePlan, environment: AppEnvironment, navigation: NavigationModel) {
        self.request = nil
        self.environment = environment
        self.navigation = navigation
        self.plan = plan
        self.selected = Set(plan.changes.map(\.id))
        self.isApplying = false
        self.result = nil
        self.errorMessage = nil
        self.appliedOrder = []
        self.appliedIDs = []
        self.failures = [:]
        self.hasStartedLoading = true
    }

    /// Berechnet den Plan genau einmal je Modell; weitere Aufrufe tun nichts.
    public func load() async {
        guard !hasStartedLoading, let request else {
            return
        }
        hasStartedLoading = true
        do {
            let loaded = try await environment.rescheduling.plan(request)
            plan = loaded
            selected = Set(loaded.changes.map(\.id))
            errorMessage = nil
        } catch {
            plan = nil
            selected = []
            errorMessage = MaatText.failure("Die Umplanung konnte nicht berechnet werden.", error)
        }
    }

    /// Wählt eine Änderung des Plans ab oder an. Fremde und bereits übernommene IDs bleiben
    /// unbeachtet.
    public func toggle(_ id: MaatID) {
        guard let plan,
              plan.changes.contains(where: { $0.id == id }),
              !appliedIDs.contains(id) else {
            return
        }
        if selected.contains(id) {
            selected.remove(id)
        } else {
            selected.insert(id)
        }
    }

    /// Übernimmt die ausgewählten, noch nicht übernommenen Änderungen in einem Aufruf.
    public func confirm() async {
        guard !isApplying else {
            return
        }
        let toSend = idsToSend
        guard let plan, !toSend.isEmpty else {
            navigation.dismissSheet()
            return
        }
        isApplying = true
        defer { isApplying = false }

        let outcome: ApplyResult
        do {
            outcome = try await environment.rescheduling.apply(plan, selected: toSend)
        } catch {
            errorMessage = MaatText.failure("Die Änderungen konnten nicht übernommen werden.", error)
            return
        }

        let planIDs = Set(plan.changes.map(\.id))
        var appliedNow: Set<MaatID> = []
        for id in outcome.applied where planIDs.contains(id) && !appliedIDs.contains(id) {
            appliedIDs.insert(id)
            appliedOrder.append(id)
            appliedNow.insert(id)
        }
        var failedNow: Set<MaatID> = []
        for (id, error) in outcome.failed where planIDs.contains(id) && !appliedIDs.contains(id) {
            failures[id] = error
            failedNow.insert(id)
        }
        for id in appliedIDs {
            failures.removeValue(forKey: id)
        }
        selected.subtract(appliedIDs)
        selected.subtract(failedNow)
        result = ApplyResult(applied: appliedOrder, failed: failures)
        errorMessage = nil

        if failedNow.isEmpty && toSend.isSubset(of: appliedNow) {
            navigation.dismissSheet()
        }
    }

    /// Schliesst, ohne zu schreiben.
    public func cancel() {
        navigation.dismissSheet()
    }

    // MARK: Texte

    public func conflictText(_ conflict: Conflict) -> String {
        switch conflict {
        case .overlap(let title, let interval, let isFixed):
            let base = "Überschneidung mit «\(title)», \(intervalText(interval))"
            return isFixed ? base + ": fester Kalender, wird nicht verschoben" : base
        case .deadline(let taskTitle, let due):
            return "Frist: «\(taskTitle)» ist fällig am \(dateTimeText(due))"
        case .dependency(let blockedTitle, let prerequisiteTitle):
            return "Abhängigkeit: «\(blockedTitle)» wartet auf «\(prerequisiteTitle)»"
        case .readOnly(let title):
            return "«\(title)» ist schreibgeschützt"
        case .noSlot(let title):
            return "«\(title)»: kein freies Fenster gefunden"
        }
    }

    public func warningText(_ warning: MoveWarning) -> String {
        switch warning {
        case .tightTransition(let neighborTitle, let gapMinutes):
            return "Knapper Übergang zu «\(neighborTitle)»: \(gapMinutes) Min."
        case .afterDeadline(let title, let due):
            return "Nach der Frist von «\(title)», fällig am \(dateTimeText(due))"
        case .beforePrerequisite(let title):
            return "Vor der Voraussetzung «\(title)»"
        case .outsideDayWindow:
            return "Die Zeit liegt ausserhalb des Tagesfensters."
        }
    }

    public func causeText(_ cause: MoveCause) -> String {
        switch cause {
        case .requested:
            return "gewünscht"
        case .displaced(let byTitle):
            return "verdrängt durch \(byTitle)"
        }
    }

    // MARK: Für die Ansicht

    /// IDs, die `confirm()` jetzt senden würde: Auswahl ∩ Plan − bereits übernommen.
    var idsToSend: Set<MaatID> {
        guard let plan else {
            return []
        }
        return selected
            .intersection(plan.changes.map(\.id))
            .subtracting(appliedIDs)
    }

    func isApplied(_ id: MaatID) -> Bool {
        appliedIDs.contains(id)
    }

    /// Grund, warum eine Änderung nicht übernommen wurde, z. B. «inzwischen geändert».
    func failureReason(for id: MaatID) -> String? {
        guard let error = failures[id] else {
            return nil
        }
        return "Nicht übernommen. " + MaatText.reason(for: error)
    }

    /// Zeitspanne, z. B. «Mo., 7. Dez., 14:00–15:00»; über Mitternacht mit beiden Tagen.
    func intervalText(_ interval: DateInterval) -> String {
        let calendar = displayCalendar
        let start = interval.start
        let end = interval.end
        if calendar.isDate(start, inSameDayAs: end) {
            return "\(dayText(start, calendar)), \(timeText(start, calendar))–\(timeText(end, calendar))"
        }
        return "\(dateTimeText(start)) – \(dateTimeText(end))"
    }

    /// Zeitpunkt, z. B. «Mo., 7. Dez., 14:00».
    func dateTimeText(_ date: Date) -> String {
        let calendar = displayCalendar
        return "\(dayText(date, calendar)), \(timeText(date, calendar))"
    }

    // MARK: Formatierung

    private static let locale = Locale(identifier: "de_CH")

    /// Kalender und Zeitzone der Uhr der Umgebung, Sprache de_CH; nie die Systemeinstellung.
    private var displayCalendar: Calendar {
        var calendar = environment.clock.calendar
        calendar.locale = Self.locale
        return calendar
    }

    private func dayText(_ date: Date, _ calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.locale = Self.locale
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "EEE, d. MMM"
        return formatter.string(from: date)
    }

    /// 24-Stunden-Zeit aus den Kalenderkomponenten, unabhängig von Spracheinstellungen.
    private func timeText(_ date: Date, _ calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        let hour = parts.hour ?? 0
        let minute = parts.minute ?? 0
        return (hour < 10 ? "0" : "") + String(hour) + ":" + (minute < 10 ? "0" : "") + String(minute)
    }
}
