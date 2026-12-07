import Foundation
import MaatCore
import MCP
import Security

/// Lokaler MCP-Dienst, Endpunkt `POST /mcp` (C13, L30, WP_0019).
///
/// Die Tür: `handle` prüft in fester Reihenfolge Pfad (404), Methode (405), Betriebszustand
/// (503), Bearer-Token (401), `Origin` (403) und Grösse (413); erst danach erreicht eine Anfrage
/// das SDK und über `ModelToolHandling` die Werkzeuge mit Herkunft `.mcp(clientName:)`. Der Dienst
/// fügt keine Rechte hinzu; Freigaben und Vorschläge setzt das Modell-Gateway durch.
///
/// Gespeichert werden nur `AppSetting`-Datensätze (`mcp.enabled`, `mcp.port`) und das Token im
/// Schlüsselspeicher (`mcp.bearer`). Das Token steht in keiner Antwort, keinem Status und keinem Fehler.
public actor MaatMCPService: MCPControlling {
    static let enabledKey = "mcp.enabled"
    static let portKey = "mcp.port"
    static let tokenAccount = "mcp.bearer"
    static let defaultPort = 8787
    static let portRange = 1024...65535
    static let tokenByteCount = 32

    static let enabledRecordID = MaatID(UUID(uuid: (
        0x6D, 0x63, 0x70, 0x2E, 0x65, 0x6E, 0x41, 0x62,
        0x8C, 0x01, 0x4D, 0x41, 0x41, 0x54, 0x00, 0x01
    )))
    static let portRecordID = MaatID(UUID(uuid: (
        0x6D, 0x63, 0x70, 0x2E, 0x70, 0x6F, 0x42, 0x72,
        0x8C, 0x01, 0x4D, 0x41, 0x41, 0x54, 0x00, 0x02
    )))

    private let tools: any ModelToolHandling
    private let credentials: any CredentialStore
    private let store: any MaatStore
    private let listener: any HTTPListening

    private var currentStatus: MCPStatus = .disabled
    /// Port des laufenden Listeners; `nil`, solange keiner läuft.
    private var runningPort: Int?
    /// Zählt Startversuche; ein Ausfallbericht gilt nur für den aktuellen Versuch.
    private var listenerGeneration = 0
    /// Versuch, für den ein Ausfall nach dem Start gemeldet wurde.
    private var failedGeneration: Int?

    /// Reihenfolge für Betrieb und Token: immer nur ein Vorgang zugleich.
    private var operationInProgress = false
    private var operationWaiters: [CheckedContinuation<Void, Never>] = []

    public init(
        tools: any ModelToolHandling,
        credentials: any CredentialStore,
        store: any MaatStore,
        listener: any HTTPListening
    ) {
        self.tools = tools
        self.credentials = credentials
        self.store = store
        self.listener = listener
    }

    // MARK: - Endpunkt

    /// Endpunkt `POST /mcp`. Jeder Ablehnungspfad endet vor dem SDK und vor jedem Werkzeugaufruf.
    public func handle(_ request: HTTPExchangeRequest) async -> HTTPExchangeResponse {
        // 1. Pfad (ohne Abfrageteil) und Methode, ohne Anmeldung.
        guard RequestGate.path(of: request.path) == RequestGate.endpointPath else {
            return Self.emptyResponse(404)
        }
        guard request.method == "POST" else {
            return Self.emptyResponse(405, headers: ["Allow": "POST"])
        }
        // 2. Ausgeschalteter Dienst verarbeitet nichts.
        guard runningPort != nil else {
            return Self.emptyResponse(503)
        }
        // 3. Bearer-Token gegen das jetzt gespeicherte Token, ohne Zwischenspeicher.
        let storedToken: String?
        do {
            storedToken = try await credentials.secret(for: Self.tokenAccount)
        } catch {
            return Self.emptyResponse(503)
        }
        guard RequestGate.isAuthorized(headers: request.headers, expectedToken: storedToken) else {
            return Self.emptyResponse(401, headers: ["WWW-Authenticate": "Bearer"])
        }
        // 4. Origin fremder Webseiten.
        guard RequestGate.isOriginAllowed(headers: request.headers) else {
            return Self.emptyResponse(403)
        }
        // 5. Grösse.
        guard request.body.count <= RequestGate.maxBodyBytes else {
            return Self.emptyResponse(413)
        }
        // 6. SDK; das Token wird nicht weitergegeben.
        let sdkRequest = HTTPRequest(
            method: "POST",
            headers: RequestGate.forwardableHeaders(request.headers),
            body: request.body,
            path: RequestGate.endpointPath
        )
        let response = await MCPEndpoint.respond(to: sdkRequest, tools: tools)
        return HTTPExchangeResponse(
            status: response.statusCode,
            headers: response.headers,
            body: response.bodyData ?? Data()
        )
    }

    private static func emptyResponse(_ status: Int, headers: [String: String] = [:]) -> HTTPExchangeResponse {
        HTTPExchangeResponse(status: status, headers: headers, body: Data())
    }

    // MARK: - Betrieb

    public func status() async -> MCPStatus {
        currentStatus
    }

    public func startIfEnabled() async {
        await beginOperation()
        defer { endOperation() }
        let settings: (enabled: Bool, port: Int)
        do {
            settings = try await loadSettings()
        } catch {
            currentStatus = .failed("Die Einstellungen des MCP-Dienstes konnten nicht gelesen werden.")
            return
        }
        guard settings.enabled else {
            return
        }
        await startListener(port: settings.port)
    }

    public func setEnabled(_ enabled: Bool) async throws {
        await beginOperation()
        defer { endOperation() }
        if enabled {
            try await saveSetting(key: Self.enabledKey, id: Self.enabledRecordID, value: "true")
            let port = try await loadSettings().port
            await startListener(port: port)
        } else {
            // Erst die Tür schliessen, dann speichern; scheitert das Speichern, bleibt sie zu.
            await stopListener()
            try await saveSetting(key: Self.enabledKey, id: Self.enabledRecordID, value: "false")
        }
    }

    public func setPort(_ port: Int) async throws {
        guard Self.portRange.contains(port) else {
            throw MaatError.invalidInput("Der Port muss zwischen 1024 und 65535 liegen.")
        }
        await beginOperation()
        defer { endOperation() }
        try await saveSetting(key: Self.portKey, id: Self.portRecordID, value: String(port))
        guard try await loadSettings().enabled else {
            return
        }
        await startListener(port: port)
    }

    /// Startet den Listener auf `port`; läuft er schon dort, geschieht nichts. Ein Fehlschlag
    /// wirft nicht, sondern setzt `.failed` mit neutralem Text.
    private func startListener(port: Int) async {
        if let runningPort {
            if runningPort == port {
                currentStatus = .running(port: port)
                return
            }
            await listener.stop()
            self.runningPort = nil
        }
        listenerGeneration += 1
        let generation = listenerGeneration
        // Der Listener erhält genau diese Tür: dieselben Prüfungen wie `handle`.
        let handler: @Sendable (HTTPExchangeRequest) async -> HTTPExchangeResponse = { request in
            await self.handle(request)
        }
        do {
            if let reporting = listener as? any HTTPListenerFailureReporting {
                try await reporting.start(port: port, handler: handler) {
                    await self.listenerDidFail(generation: generation)
                }
            } else {
                try await listener.start(port: port, handler: handler)
            }
            guard failedGeneration != generation else {
                // Ausfall zwischen Bereitschaft und Rückkehr aus `start`.
                runningPort = nil
                currentStatus = .failed(Self.unexpectedStopText(port: port))
                return
            }
            runningPort = port
            currentStatus = .running(port: port)
        } catch {
            runningPort = nil
            currentStatus = .failed(
                "Der MCP-Dienst konnte auf Port \(port) nicht gestartet werden. Ist der Port belegt?"
            )
        }
    }

    /// Ausfall des Listeners nach erfolgreichem Start; ein späteres `setEnabled(true)`,
    /// `setPort` oder `startIfEnabled` startet erneut.
    private func listenerDidFail(generation: Int) {
        guard generation == listenerGeneration else {
            return
        }
        failedGeneration = generation
        if let port = runningPort {
            runningPort = nil
            currentStatus = .failed(Self.unexpectedStopText(port: port))
        }
    }

    private static func unexpectedStopText(port: Int) -> String {
        "Der MCP-Dienst auf Port \(port) wurde unerwartet beendet."
    }

    private func stopListener() async {
        if runningPort != nil {
            await listener.stop()
            runningPort = nil
        }
        currentStatus = .disabled
    }

    // MARK: - Einstellungen

    private func loadSettings() async throws -> (enabled: Bool, port: Int) {
        let settings: [AppSetting]
        do {
            settings = try await store.all(AppSetting.self)
        } catch let error as MaatError {
            throw error
        } catch {
            throw MaatError.persistence("Die Einstellungen des MCP-Dienstes konnten nicht gelesen werden.")
        }
        let enabled = Self.setting(Self.enabledKey, id: Self.enabledRecordID, in: settings)?.value == "true"
        var port = Self.defaultPort
        if let text = Self.setting(Self.portKey, id: Self.portRecordID, in: settings)?.value,
           let stored = Int(text), Self.portRange.contains(stored) {
            port = stored
        }
        return (enabled, port)
    }

    private func saveSetting(key: String, id: MaatID, value: String) async throws {
        do {
            let existing = Self.setting(key, id: id, in: try await store.all(AppSetting.self))
            let record = AppSetting(id: existing?.id ?? id, key: key, value: value)
            try await store.apply([.upsert(record)])
        } catch let error as MaatError {
            throw error
        } catch {
            throw MaatError.persistence("Die Einstellung des MCP-Dienstes konnte nicht gespeichert werden.")
        }
    }

    private static func setting(_ key: String, id: MaatID, in settings: [AppSetting]) -> AppSetting? {
        let matching = settings.filter { $0.key == key }
        return matching.first(where: { $0.id == id }) ?? matching.first
    }

    // MARK: - Token

    /// Nur zur Anzeige und Kopie in den Einstellungen; erzeugt das Token beim ersten Bedarf.
    public func accessToken() async throws -> String {
        await beginOperation()
        defer { endOperation() }
        if let existing = try await readToken(), !existing.isEmpty {
            return existing
        }
        let token = try Self.makeToken()
        try await writeToken(token)
        return token
    }

    /// Ersetzt das Token; das alte gilt ab sofort nicht mehr, weil `handle` jedes Mal liest.
    public func regenerateToken() async throws -> String {
        await beginOperation()
        defer { endOperation() }
        let token = try Self.makeToken()
        try await writeToken(token)
        return token
    }

    private func readToken() async throws -> String? {
        do {
            return try await credentials.secret(for: Self.tokenAccount)
        } catch let error as MaatError {
            throw error
        } catch {
            throw MaatError.unavailable("Der Schlüsselbund ist nicht verfügbar.")
        }
    }

    private func writeToken(_ token: String) async throws {
        do {
            try await credentials.setSecret(token, for: Self.tokenAccount)
        } catch let error as MaatError {
            throw error
        } catch {
            throw MaatError.unavailable("Der Schlüsselbund ist nicht verfügbar.")
        }
    }

    /// 32 Bytes aus der Zufallsquelle des Systems, Base64-URL ohne Füllzeichen (43 Zeichen).
    /// Scheitert die Zufallsquelle, wird geworfen; es gibt keinen schwächeren Ersatz.
    static func makeToken() throws -> String {
        var bytes = [UInt8](repeating: 0, count: tokenByteCount)
        let result = bytes.withUnsafeMutableBytes { buffer -> OSStatus in
            guard let base = buffer.baseAddress else {
                return errSecAllocate
            }
            return SecRandomCopyBytes(kSecRandomDefault, buffer.count, base)
        }
        guard result == errSecSuccess else {
            throw MaatError.unavailable("Die Zufallsquelle des Systems ist nicht verfügbar.")
        }
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    // MARK: - Reihenfolge

    private func beginOperation() async {
        while operationInProgress {
            await withCheckedContinuation { continuation in
                operationWaiters.append(continuation)
            }
        }
        operationInProgress = true
    }

    private func endOperation() {
        operationInProgress = false
        if !operationWaiters.isEmpty {
            operationWaiters.removeFirst().resume()
        }
    }
}
