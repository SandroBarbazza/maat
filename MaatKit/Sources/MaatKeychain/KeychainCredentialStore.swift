import Foundation
import MaatCore

/// Dünne Brücke zum Schlüsselbund. Status wie `OSStatus`; 0 = Erfolg.
public protocol KeychainAPI: Sendable {
    func read(service: String, account: String) -> (status: Int32, data: Data?)
    func add(service: String, account: String, data: Data) -> Int32
    func update(service: String, account: String, data: Data) -> Int32
    func delete(service: String, account: String) -> Int32
}

/// Ungetestete Brücke zu `SecItem`.
/// Stub (WP_0001): meldet «nicht umgesetzt» (Status -4); Umsetzung WP_0017.
public struct SecItemKeychainAPI: KeychainAPI {
    private static let notImplementedStatus: Int32 = -4

    public init() {}

    public func read(service: String, account: String) -> (status: Int32, data: Data?) {
        (status: Self.notImplementedStatus, data: nil)
    }

    public func add(service: String, account: String, data: Data) -> Int32 {
        Self.notImplementedStatus
    }

    public func update(service: String, account: String, data: Data) -> Int32 {
        Self.notImplementedStatus
    }

    public func delete(service: String, account: String) -> Int32 {
        Self.notImplementedStatus
    }
}

/// Zugangsdaten als generische Passwörter im Anmeldeschlüsselbund (L29).
/// Stub (WP_0001): liest `nil`, Schreiben und Entfernen werfen `MaatError.notImplemented`;
/// die `KeychainAPI` wird noch nicht aufgerufen. Umsetzung WP_0017.
public struct KeychainCredentialStore: CredentialStore {
    private let service: String
    private let api: any KeychainAPI

    public init(service: String, api: any KeychainAPI = SecItemKeychainAPI()) {
        self.service = service
        self.api = api
    }

    public func secret(for account: String) async throws -> String? {
        nil
    }

    public func setSecret(_ secret: String, for account: String) async throws {
        throw MaatError.notImplemented("KeychainCredentialStore.setSecret")
    }

    public func removeSecret(for account: String) async throws {
        throw MaatError.notImplemented("KeychainCredentialStore.removeSecret")
    }
}
