import Foundation
import MaatCore

/// Dünne Brücke zum Schlüsselbund. Status wie `OSStatus`; 0 = Erfolg.
public protocol KeychainAPI: Sendable {
    func read(service: String, account: String) -> (status: Int32, data: Data?)
    func add(service: String, account: String, data: Data) -> Int32
    func update(service: String, account: String, data: Data) -> Int32
    func delete(service: String, account: String) -> Int32
}

/// Zugangsdaten als generische Passwörter im Anmeldeschlüsselbund (L29).
///
/// Dienst und Konto gehen unverändert an die `KeychainAPI`. Fehlertexte nennen nur den
/// Schritt und die Statusnummer, nie das Geheimnis; es gibt keine Ausgabe.
public struct KeychainCredentialStore: CredentialStore {
    static let success: Int32 = 0
    static let itemNotFound: Int32 = -25300  // errSecItemNotFound
    static let duplicateItem: Int32 = -25299  // errSecDuplicateItem

    private let service: String
    private let api: any KeychainAPI

    public init(service: String, api: any KeychainAPI = SecItemKeychainAPI()) {
        self.service = service
        self.api = api
    }

    /// 0 mit UTF-8-Daten → Text; «nicht gefunden» → `nil`; sonst `MaatError.unavailable`.
    public func secret(for account: String) async throws -> String? {
        let result = api.read(service: service, account: account)
        switch result.status {
        case Self.success:
            guard let data = result.data, let text = String(data: data, encoding: .utf8) else {
                throw MaatError.unavailable("Schlüsselbund: Eintrag ohne lesbaren Inhalt")
            }
            return text
        case Self.itemNotFound:
            return nil
        default:
            throw Self.failure("Lesen", status: result.status)
        }
    }

    /// Hinzufügen; ist der Eintrag schon vorhanden, wird er aktualisiert.
    public func setSecret(_ secret: String, for account: String) async throws {
        let data = Data(secret.utf8)
        let addStatus = api.add(service: service, account: account, data: data)
        switch addStatus {
        case Self.success:
            return
        case Self.duplicateItem:
            let updateStatus = api.update(service: service, account: account, data: data)
            guard updateStatus == Self.success else {
                throw Self.failure("Aktualisieren", status: updateStatus)
            }
        default:
            throw Self.failure("Hinzufügen", status: addStatus)
        }
    }

    /// Löschen; «nicht gefunden» ist kein Fehler.
    public func removeSecret(for account: String) async throws {
        let status = api.delete(service: service, account: account)
        guard status == Self.success || status == Self.itemNotFound else {
            throw Self.failure("Löschen", status: status)
        }
    }

    private static func failure(_ step: String, status: Int32) -> MaatError {
        .unavailable("Schlüsselbund nicht verfügbar (\(step), Status \(status))")
    }
}
