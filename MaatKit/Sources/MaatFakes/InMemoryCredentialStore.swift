import Foundation
import MaatCore

/// In-Memory-Umsetzung von `CredentialStore` für Tests und den Demo-Modus.
public actor InMemoryCredentialStore: CredentialStore {
    private var secrets: [String: String] = [:]

    public init() {}

    /// Die gespeicherten Konten, sortiert.
    public func accounts() -> [String] {
        secrets.keys.sorted()
    }

    public func secret(for account: String) async throws -> String? {
        secrets[account]
    }

    /// Setzt oder ersetzt das Geheimnis.
    public func setSecret(_ secret: String, for account: String) async throws {
        secrets[account] = secret
    }

    /// Ein fehlendes Konto ist ohne Wirkung.
    public func removeSecret(for account: String) async throws {
        secrets[account] = nil
    }
}
