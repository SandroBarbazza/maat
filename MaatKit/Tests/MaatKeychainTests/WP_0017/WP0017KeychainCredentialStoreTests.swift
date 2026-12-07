import Foundation
import Testing
import MaatCore
import MaatKeychain

/// Double für `KeychainAPI`: Schlüsselbund im Speicher mit optional geskripteten Statuswerten.
/// Kein Test erzeugt `SecItemKeychainAPI`.
private final class WP0017KeychainDouble: KeychainAPI, @unchecked Sendable {
    struct Call: Equatable {
        var operation: String
        var service: String
        var account: String
        var data: Data?
    }

    static let success: Int32 = 0
    static let notFound: Int32 = -25_300
    static let duplicate: Int32 = -25_299

    private let lock = NSLock()
    private var items: [String: Data] = [:]
    private var recorded: [Call] = []

    var readStatus: Int32?
    var readData: Data?
    var addStatus: Int32?
    var updateStatus: Int32?
    var deleteStatus: Int32?

    init() {}

    private static func key(_ service: String, _ account: String) -> String { service + "\u{0}" + account }

    var calls: [Call] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    func calls(_ operation: String) -> [Call] { calls.filter { $0.operation == operation } }

    func stored(service: String, account: String) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return items[Self.key(service, account)]
    }

    func preset(_ data: Data, service: String, account: String) {
        lock.lock()
        items[Self.key(service, account)] = data
        lock.unlock()
    }

    func read(service: String, account: String) -> (status: Int32, data: Data?) {
        lock.lock()
        defer { lock.unlock() }
        recorded.append(Call(operation: "read", service: service, account: account, data: nil))
        if let readStatus { return (readStatus, readData) }
        if let data = items[Self.key(service, account)] { return (Self.success, data) }
        return (Self.notFound, nil)
    }

    func add(service: String, account: String, data: Data) -> Int32 {
        lock.lock()
        defer { lock.unlock() }
        recorded.append(Call(operation: "add", service: service, account: account, data: data))
        if let addStatus { return addStatus }
        let key = Self.key(service, account)
        if items[key] != nil { return Self.duplicate }
        items[key] = data
        return Self.success
    }

    func update(service: String, account: String, data: Data) -> Int32 {
        lock.lock()
        defer { lock.unlock() }
        recorded.append(Call(operation: "update", service: service, account: account, data: data))
        if let updateStatus { return updateStatus }
        let key = Self.key(service, account)
        guard items[key] != nil else { return Self.notFound }
        items[key] = data
        return Self.success
    }

    func delete(service: String, account: String) -> Int32 {
        lock.lock()
        defer { lock.unlock() }
        recorded.append(Call(operation: "delete", service: service, account: account, data: nil))
        if let deleteStatus { return deleteStatus }
        return items.removeValue(forKey: Self.key(service, account)) == nil ? Self.notFound : Self.success
    }
}

/// WP_0017, Zu testendes Verhalten 18–21: `KeychainCredentialStore` über die Brücke `KeychainAPI`.
@Suite("WP_0017 Schlüsselspeicher", .timeLimit(.minutes(1)))
struct WP0017KeychainCredentialStoreTests {
    private static let service = "wp0017.test.dienst"
    private static let account = "wp0017.konto"
    /// Erfundenes Geheimnis.
    private static let secret = "wp0017-test-key-geheim"

    private func store(_ api: WP0017KeychainDouble, service: String = Self.service) -> KeychainCredentialStore {
        KeychainCredentialStore(service: service, api: api)
    }

    /// Prüft `MaatError.unavailable` mit Statusnummer und ohne Geheimnis.
    private func expectUnavailable(
        _ error: (any Error)?, status: Int32, secret: String = Self.secret,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        guard case .unavailable(let text)? = error as? MaatError else {
            Issue.record("erwartet MaatError.unavailable, erhalten \(error.map { "\(type(of: $0))" } ?? "kein Fehler")",
                         sourceLocation: sourceLocation)
            return
        }
        #expect(text.contains(String(status)), "Statusnummer fehlt", sourceLocation: sourceLocation)
        expectNoSecret(error, secret, sourceLocation: sourceLocation)
    }

    private func expectNoSecret(_ error: (any Error)?, _ secret: String = Self.secret,
                                sourceLocation: SourceLocation = #_sourceLocation) {
        guard let error else { return }
        let nsError = error as NSError
        let texts = [String(describing: error), String(reflecting: error), "\(error)", error.localizedDescription,
                     nsError.description, "\(nsError.userInfo)"]
        #expect(texts.filter { $0.contains(secret) }.isEmpty, "Fehlertext enthält das Geheimnis",
                sourceLocation: sourceLocation)
    }

    private func failure(_ body: () async throws -> Void) async -> (any Error)? {
        do {
            try await body()
            return nil
        } catch {
            return error
        }
    }

    // MARK: 18 Lesen

    @Test("18: Status 0 liefert den Text")
    func readSuccess() async throws {
        let api = WP0017KeychainDouble()
        api.preset(Data(Self.secret.utf8), service: Self.service, account: Self.account)
        #expect(try await store(api).secret(for: Self.account) == Self.secret)
        #expect(api.calls("read").count == 1)
    }

    @Test("18: «nicht gefunden» liefert nil")
    func readNotFound() async throws {
        let api = WP0017KeychainDouble()
        #expect(try await store(api).secret(for: Self.account) == nil)
    }

    @Test("18: Anderer Status wirft unavailable mit Statusnummer und ohne Geheimnis", arguments: [Int32(-25_293), -128, -4, -50])
    func readFailure(_ status: Int32) async {
        let api = WP0017KeychainDouble()
        api.readStatus = status
        api.readData = Data(Self.secret.utf8)
        let error = await failure { _ = try await store(api).secret(for: Self.account) }
        expectUnavailable(error, status: status)
        #expect(api.calls("read").count == 1)
    }

    // MARK: 19 Schreiben

    @Test("19: Neu → hinzufügen, nicht aktualisieren")
    func setNew() async throws {
        let api = WP0017KeychainDouble()
        try await store(api).setSecret(Self.secret, for: Self.account)
        #expect(api.calls("add").count == 1)
        #expect(api.calls("add").first?.data == Data(Self.secret.utf8))
        #expect(api.calls("update").isEmpty)
        #expect(api.stored(service: Self.service, account: Self.account) == Data(Self.secret.utf8))
    }

    @Test("19: Vorhanden → aktualisieren")
    func setExisting() async throws {
        let api = WP0017KeychainDouble()
        api.preset(Data("wp0017-alt".utf8), service: Self.service, account: Self.account)
        try await store(api).setSecret(Self.secret, for: Self.account)
        #expect(api.calls("update").count == 1)
        #expect(api.calls("update").first?.data == Data(Self.secret.utf8))
        #expect(api.stored(service: Self.service, account: Self.account) == Data(Self.secret.utf8))
    }

    @Test("19: Fehler beim Hinzufügen → unavailable mit Statusnummer und ohne Geheimnis", arguments: [Int32(-25_293), -61, -4])
    func setAddFailure(_ status: Int32) async {
        let api = WP0017KeychainDouble()
        api.addStatus = status
        let error = await failure { try await store(api).setSecret(Self.secret, for: Self.account) }
        expectUnavailable(error, status: status)
    }

    @Test("19: Fehler beim Aktualisieren → unavailable mit Statusnummer und ohne Geheimnis", arguments: [Int32(-25_308), -61])
    func setUpdateFailure(_ status: Int32) async {
        let api = WP0017KeychainDouble()
        api.preset(Data("wp0017-alt".utf8), service: Self.service, account: Self.account)
        api.updateStatus = status
        let error = await failure { try await store(api).setSecret(Self.secret, for: Self.account) }
        expectUnavailable(error, status: status)
    }

    // MARK: 20 Entfernen

    @Test("20: Entfernen eines vorhandenen Eintrags ohne Fehler")
    func removeExisting() async throws {
        let api = WP0017KeychainDouble()
        api.preset(Data(Self.secret.utf8), service: Self.service, account: Self.account)
        try await store(api).removeSecret(for: Self.account)
        #expect(api.calls("delete").count == 1)
        #expect(api.stored(service: Self.service, account: Self.account) == nil)
    }

    @Test("20: «nicht gefunden» beim Entfernen ist kein Fehler")
    func removeNotFound() async throws {
        let api = WP0017KeychainDouble()
        try await store(api).removeSecret(for: Self.account)
        #expect(api.calls("delete").count == 1)
    }

    @Test("Entfernen mit anderem Status → unavailable mit Statusnummer", arguments: [Int32(-25_293), -61])
    func removeFailure(_ status: Int32) async {
        let api = WP0017KeychainDouble()
        api.deleteStatus = status
        let error = await failure { try await store(api).removeSecret(for: Self.account) }
        expectUnavailable(error, status: status)
    }

    // MARK: 21 Dienst, Konto, Umlaute

    @Test("21: Dienst und Konto gehen unverändert an die Brücke")
    func serviceAndAccountUnchanged() async throws {
        let service = "ch.wp0017.dienst-ä"
        let account = "anbieter/WP0017 Konto ü ✓"
        let api = WP0017KeychainDouble()
        let store = store(api, service: service)
        try await store.setSecret(Self.secret, for: account)     // add
        try await store.setSecret("wp0017-neu", for: account)    // add → vorhanden → update
        _ = try await store.secret(for: account)                  // read
        try await store.removeSecret(for: account)                // delete
        let calls = api.calls
        #expect(Set(calls.map(\.operation)) == ["add", "update", "read", "delete"])
        for call in calls {
            #expect(call.service == service, "\(call.operation): Dienst verändert")
            #expect(call.account == account, "\(call.operation): Konto verändert")
        }
    }

    @Test("21: Text mit Umlauten übersteht den Rundlauf als UTF-8")
    func umlautRoundTrip() async throws {
        let text = "wp0017-Schlüssel-äöü-ÄÖÜ-éàè-€-✓"
        let api = WP0017KeychainDouble()
        let store = store(api)
        try await store.setSecret(text, for: Self.account)
        #expect(api.stored(service: Self.service, account: Self.account) == Data(text.utf8))
        #expect(try await store.secret(for: Self.account) == text)
    }
}
