import Foundation
import MaatCore

/// Lesbare Texte zu Fehlern von Modellanbietern. Nennt nie mitgelieferte Fehlerinhalte:
/// Diese könnten Adressen mit Zugangsdaten, Schlüssel oder Antworten des Anbieters enthalten.
enum ModelText {
    static let notConfigured = "Kein Modell verbunden. Anbieter und Modell lassen sich in den Einstellungen festlegen."

    /// Grund als ganzer Satz.
    static func reason(for error: any Error) -> String {
        guard let error = error as? ModelProviderError else {
            return MaatText.reason(for: error)
        }
        switch error {
        case .notConfigured:
            return notConfigured
        case .unauthorized:
            return "Der Anbieter hat den Zugang abgelehnt. Bitte den Schlüssel in den Einstellungen prüfen."
        case .unreachable:
            return "Der Anbieter ist nicht erreichbar. Bitte Adresse und Netzwerk prüfen; die manuelle Planung funktioniert weiterhin."
        case .rateLimited:
            return "Der Anbieter lässt im Moment keine weiteren Anfragen zu. Bitte später erneut versuchen."
        case .badRequest:
            return "Der Anbieter hat die Anfrage abgelehnt."
        case .server(let status):
            return "Der Anbieter meldet einen Serverfehler (\(status))."
        case .invalidResponse:
            return "Die Antwort des Anbieters war nicht lesbar."
        case .cancelled:
            return "Die Anfrage wurde abgebrochen."
        }
    }

    static func isCancellation(_ error: any Error) -> Bool {
        if error is CancellationError {
            return true
        }
        if case .cancelled? = error as? ModelProviderError {
            return true
        }
        return false
    }
}
