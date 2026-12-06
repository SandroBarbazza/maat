import Foundation
import Testing
import MaatCore
import MaatKeychain

/// Test-Double für `KeychainAPI`: feste Statuswerte, kein Zugriff auf den Schlüsselbund.
private struct WP0001KeychainDouble: KeychainAPI {
    var readStatus: Int32
    var readData: Data?
    var writeStatus: Int32

    func read(service: String, account: String) -> (status: Int32, data: Data?) { (readStatus, readData) }
    func add(service: String, account: String, data: Data) -> Int32 { writeStatus }
    func update(service: String, account: String, data: Data) -> Int32 { writeStatus }
    func delete(service: String, account: String) -> Int32 { writeStatus }
}

/// Punkt 13 «Kein Abbruch» für `KeychainCredentialStore` mit Test-Double; `SecItemKeychainAPI` wird nie erzeugt.
@Suite("WP_0001 Kein Abbruch: KeychainCredentialStore", .timeLimit(.minutes(1)))
struct WP0001KeychainStoreNoTrapTests {
    private static let doubles: [WP0001KeychainDouble] = [
        WP0001KeychainDouble(readStatus: -25_300, readData: nil, writeStatus: 0),                 // nicht gefunden, Schreiben gelingt
        WP0001KeychainDouble(readStatus: 0, readData: Data("wp0001-dummy".utf8), writeStatus: 0),  // vorhanden
        WP0001KeychainDouble(readStatus: 0, readData: nil, writeStatus: 0),                       // Erfolg ohne Daten
        WP0001KeychainDouble(readStatus: -4, readData: nil, writeStatus: -4),                     // nicht umgesetzt
        WP0001KeychainDouble(readStatus: -25_291, readData: nil, writeStatus: -25_299),           // Fehlerstatus
    ]

    @Test("Alle öffentlichen Aufrufe kehren zurück", arguments: 0..<5)
    func credentialStore(_ index: Int) async {
        let store = KeychainCredentialStore(service: "wp0001.test", api: Self.doubles[index])
        await WP0001Probe.returns("secret") { try await store.secret(for: "wp0001.account") }
        await WP0001Probe.returns("setSecret") { try await store.setSecret("wp0001-dummy", for: "wp0001.account") }
        await WP0001Probe.returns("removeSecret") { try await store.removeSecret(for: "wp0001.account") }
    }
}
