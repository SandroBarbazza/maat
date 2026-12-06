import Foundation
import MaatCore

/// In-Memory-Umsetzung von `CredentialStore`.
/// Stub (WP_0001): Lesen liefert `nil` bzw. `[]`, Schreiben und Entfernen werfen
/// `MaatError.notImplemented`. Umsetzung WP_0002.
public actor InMemoryCredentialStore: CredentialStore {
    public init() {}

    public func accounts() -> [String] {
        []
    }

    public func secret(for account: String) async throws -> String? {
        nil
    }

    public func setSecret(_ secret: String, for account: String) async throws {
        throw MaatError.notImplemented("InMemoryCredentialStore.setSecret")
    }

    public func removeSecret(for account: String) async throws {
        throw MaatError.notImplemented("InMemoryCredentialStore.removeSecret")
    }
}
