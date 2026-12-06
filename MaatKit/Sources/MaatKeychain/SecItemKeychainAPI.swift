import Foundation
import Security

/// Ungetestete Brücke zu `SecItem` (L29): generische Passwörter (`kSecClassGenericPassword`),
/// erkannt an Dienst (`kSecAttrService`) und Konto (`kSecAttrAccount`), im dateibasierten
/// Anmeldeschlüsselbund — bewusst ohne `kSecUseDataProtectionKeychain` und ohne
/// Zugriffsgruppe, weil der Daten-Schutz-Keychain ein Provisioning-Profil verlangt (F15).
/// Gibt den `OSStatus` unverändert zurück; keine Ausgabe, keine Zwischenspeicherung.
public struct SecItemKeychainAPI: KeychainAPI {
    public init() {}

    public func read(service: String, account: String) -> (status: Int32, data: Data?) {
        var query = Self.itemQuery(service: service, account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        return (status: status, data: result as? Data)
    }

    public func add(service: String, account: String, data: Data) -> Int32 {
        var attributes = Self.itemQuery(service: service, account: account)
        attributes[kSecValueData as String] = data
        return SecItemAdd(attributes as CFDictionary, nil)
    }

    public func update(service: String, account: String, data: Data) -> Int32 {
        let query = Self.itemQuery(service: service, account: account)
        let changes: [String: Any] = [kSecValueData as String: data]
        return SecItemUpdate(query as CFDictionary, changes as CFDictionary)
    }

    public func delete(service: String, account: String) -> Int32 {
        let query = Self.itemQuery(service: service, account: account)
        return SecItemDelete(query as CFDictionary)
    }

    /// Kennzeichnet genau einen Eintrag: Klasse, Dienst, Konto.
    private static func itemQuery(service: String, account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }
}
