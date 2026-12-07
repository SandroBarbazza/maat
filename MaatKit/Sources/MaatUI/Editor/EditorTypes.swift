import Foundation
import MaatCore

/// Art des Eintrags im Editor.
public enum EditorKind: Sendable, Equatable {
    case task
    case event
}

/// Anlass des Editors: Anlegen, Bearbeiten oder Vorschlag eines Modells bzw. MCP-Clients.
public enum EditorMode: Sendable, Equatable {
    case create
    case edit
    case proposal(ToolOrigin)
}

/// Wiederholung einer Aufgabe im Formular: «Keine», «nach Kalender» oder «ab Erledigung»,
/// je mit Häufigkeit und Intervall (S9, L15).
public struct RecurrenceChoice: Sendable, Equatable {
    public enum Mode: Sendable, Equatable {
        case none
        case calendar
        case afterCompletion
    }

    public var mode: Mode
    public var frequency: RecurrenceRule.Frequency
    public var interval: Int
    public var weekdays: [Int]?
}

extension RecurrenceChoice {
    /// Vorgabe für eine neue Aufgabe: keine Wiederholung.
    static let noRecurrence = RecurrenceChoice(mode: .none, frequency: .weekly, interval: 1, weekdays: nil)

    init(_ recurrence: TaskRecurrence?) {
        switch recurrence {
        case .calendar(let rule)?:
            self.init(mode: .calendar, frequency: rule.frequency, interval: rule.interval, weekdays: rule.weekdays)
        case .afterCompletion(let step)?:
            self.init(mode: .afterCompletion, frequency: step.unit, interval: step.value, weekdays: nil)
        case nil:
            self = .noRecurrence
        }
    }

    /// Vergleichswert: Angaben, die in der gewählten Art keine Bedeutung haben, zählen nicht.
    var normalized: RecurrenceChoice {
        switch mode {
        case .none:
            return .noRecurrence
        case .calendar:
            var copy = self
            if copy.weekdays?.isEmpty == true {
                copy.weekdays = nil
            }
            return copy
        case .afterCompletion:
            var copy = self
            copy.weekdays = nil
            return copy
        }
    }

    /// Wert für den Fachkern. Ende und Anzahl einer bestehenden Kalenderregel bleiben erhalten.
    func taskRecurrence(preserving base: TaskRecurrence?) -> TaskRecurrence? {
        let choice = normalized
        let step = max(1, choice.interval)
        switch choice.mode {
        case .none:
            return nil
        case .calendar:
            var rule = RecurrenceRule(frequency: choice.frequency, interval: step, weekdays: choice.weekdays)
            if case .calendar(let old)? = base {
                rule.endDate = old.endDate
                rule.occurrenceCount = old.occurrenceCount
            }
            return .calendar(rule)
        case .afterCompletion:
            return .afterCompletion(RecurrenceInterval(value: step, unit: choice.frequency))
        }
    }
}

/// Alle Formularwerte als ein Wert: Ausgangsstand und aktueller Stand werden damit verglichen.
struct EditorValues: Equatable {
    var title: String
    var notes: String
    var targetID: String?
    var areaIDs: Set<MaatID>
    var due: DueDate?
    var priority: Int
    var earmark: DayKey?
    var estimateMinutes: Int?
    var isDeadline: Bool
    var recurrence: RecurrenceChoice
    var parent: PlanItemID?
    var deadline: PlanItemID?
    var prerequisites: [PlanItemID]
    var start: Date?
    var end: Date?
    var isAllDay: Bool
    var location: String
    var isWorkBlock: Bool
    var checklist: [PlanItemID]
    var span: SeriesSpan

    static let empty = EditorValues(
        title: "",
        notes: "",
        targetID: nil,
        areaIDs: [],
        due: nil,
        priority: 0,
        earmark: nil,
        estimateMinutes: nil,
        isDeadline: false,
        recurrence: .noRecurrence,
        parent: nil,
        deadline: nil,
        prerequisites: [],
        start: nil,
        end: nil,
        isAllDay: false,
        location: "",
        isWorkBlock: false,
        checklist: [],
        span: .thisOccurrence
    )
}

/// Felder ausserhalb der Apple-Grunddaten. Im Vorschlagsmodus ist nur änderbar, was die
/// vorgeschlagene Aktion tragen kann.
enum EditorField: Sendable, Equatable {
    case areas
    case earmark
    case estimate
    case deadlineFlag
    case deadline
    case parent
    case prerequisites
    case checklist
    case workBlock
    case recurrence
    case span
    case subtasks
}

enum EditorText {
    static let missingTitle = "Bitte einen Titel eingeben."
    static let missingTimes = "Bitte Beginn und Ende festlegen."
    static let endBeforeStart = "Das Ende liegt vor dem Beginn."
    static let recurrenceNeedsDue = "Eine Wiederholung braucht eine Fälligkeit als Ausgangspunkt."
    static let invalidInterval = "Das Intervall muss mindestens 1 sein."
    static let negativeEstimate = "Die Schätzung darf nicht negativ sein."
    static let proposalSingleArea = "Ein Vorschlag trägt höchstens einen Bereich. Weitere Bereiche lassen sich nach der Bestätigung im Editor zuordnen."
    static let proposalUnsupported = "Diese Angabe lässt sich in diesem Vorschlag nicht ändern. Bitte nach der Bestätigung im Editor anpassen."
    static let stale = "Der Eintrag hat sich seit der Vorschau geändert. Die Felder zeigen jetzt den aktuellen Stand; bitte prüfen und erneut bestätigen."
    static let notFound = "Der Eintrag ist nicht mehr vorhanden. Er wurde vielleicht in Apple gelöscht oder ist nicht erreichbar."
    static let proposalDone = "Dieser Vorschlag ist nicht mehr ausstehend und lässt sich nicht erneut bestätigen."
    static let proposalActionMissing = "Die Aktion ist in diesem Vorschlag nicht vorhanden."
    static let proposalUnsupportedAction = "Diese Art von Vorschlag lässt sich im Editor nicht zeigen."
    static let readOnlyDelete = "Der Eintrag stammt aus einer schreibgeschützten Quelle und lässt sich nicht löschen."
    static let freshState = "Die Felder zeigen den aktuellen Stand."
    static let defaultList = "Apple-Standardliste"
    static let defaultCalendar = "Apple-Standardkalender"
    static let unknownItem = "Unbekannter Eintrag"
}
