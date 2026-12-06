import Foundation

/// Fachlicher Fehler an der öffentlichen Oberfläche von Diensten und Adaptern.
public enum MaatError: Error, Equatable, Sendable {
    case notImplemented(String)
    case accessDenied(AppleEntity)
    case readOnly(calendarID: String)
    case notFound(String)
    case ambiguous(String)
    case saveFailed(String)
    case invalidInput(String)
    case policyDenied(String)
    case stale(String)
    case persistence(String)
    case unavailable(String)
}
