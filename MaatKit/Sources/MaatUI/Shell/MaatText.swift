import Foundation
import MaatCore

/// Kurze deutsche Texte für Zustände und Fehler, gemeinsam für alle Ansichten.
/// Fehlertexte nennen nie rohe Fehlerinhalte.
public enum MaatText {
    /// «Kalender» bzw. «Erinnerungen».
    public static func entityName(_ entity: AppleEntity) -> String {
        switch entity {
        case .event:
            return "Kalender"
        case .reminder:
            return "Erinnerungen"
        }
    }

    public static func accessState(_ state: AccessState) -> String {
        switch state {
        case .notDetermined:
            return "Nicht festgelegt"
        case .denied:
            return "Verweigert"
        case .restricted:
            return "Eingeschränkt"
        case .writeOnly:
            return "Nur Schreiben"
        case .fullAccess:
            return "Vollzugriff"
        }
    }

    /// Lesbarer Grund für einen Fehler, als ganzer Satz.
    public static func reason(for error: any Error) -> String {
        guard let error = error as? MaatError else {
            return "Ein unerwarteter Fehler ist aufgetreten."
        }
        switch error {
        case .notImplemented:
            return "Diese Funktion ist noch nicht verfügbar."
        case .accessDenied(let entity):
            return "maat hat keinen Zugriff auf \(entityName(entity)). Der Zugriff lässt sich in den Einstellungen anfragen."
        case .readOnly:
            return "Der Kalender ist schreibgeschützt."
        case .notFound:
            return "Der Eintrag wurde nicht gefunden."
        case .ambiguous:
            return "Der Eintrag lässt sich nicht eindeutig zuordnen."
        case .saveFailed:
            return "Das Speichern wurde abgelehnt."
        case .invalidInput:
            return "Die Eingabe ist ungültig."
        case .policyDenied:
            return "Diese Aktion ist nicht freigegeben."
        case .stale:
            return "Die Daten haben sich inzwischen geändert. Bitte erneut versuchen."
        case .persistence:
            return "Die maat-Daten konnten nicht gespeichert werden."
        case .unavailable:
            return "Der Dienst ist zurzeit nicht verfügbar."
        }
    }

    /// Fehlertext mit Handlung, z. B. «Der Bereich konnte nicht angelegt werden. Grund …».
    public static func failure(_ action: String, _ error: any Error) -> String {
        action + " " + reason(for: error)
    }

    /// Hinweistext für ein Problem beim Laden der Planung.
    public static func issue(_ issue: PlanningIssue) -> String {
        switch issue {
        case .accessMissing(let entity):
            return "Kein Zugriff auf \(entityName(entity)). In den Einstellungen lässt sich der Zugriff anfragen."
        case .sourceUnavailable:
            return "Ein Kalender oder eine Liste ist zurzeit nicht erreichbar."
        case .ambiguousLink:
            return "Ein Eintrag lässt sich nicht eindeutig zuordnen."
        case .loadFailed:
            return "Die Planung konnte nicht vollständig geladen werden."
        }
    }
}
