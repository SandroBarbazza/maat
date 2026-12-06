import Foundation

/// Ablage für Geheimnisse (Keychain). Kein Geheimnis steht je in einem Datensatz.
public protocol CredentialStore: Sendable {
    func secret(for account: String) async throws -> String?
    func setSecret(_ secret: String, for account: String) async throws
    func removeSecret(for account: String) async throws
}
