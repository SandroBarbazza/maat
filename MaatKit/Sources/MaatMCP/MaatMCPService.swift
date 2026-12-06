import Foundation
import MaatCore

/// Lokaler MCP-Dienst, Endpunkt `POST /mcp` (C13, L30).
/// Stub (WP_0001): `status()` liefert `.disabled`, `startIfEnabled()` tut nichts, `handle`
/// antwortet mit 503; alles Übrige wirft `MaatError.notImplemented`. Umsetzung WP_0019.
public actor MaatMCPService: MCPControlling {
    private let tools: any ModelToolHandling
    private let credentials: any CredentialStore
    private let store: any MaatStore
    private let listener: any HTTPListening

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

    public func startIfEnabled() async {}

    /// Endpunkt `POST /mcp`.
    public func handle(_ request: HTTPExchangeRequest) async -> HTTPExchangeResponse {
        HTTPExchangeResponse(
            status: 503,
            headers: ["Content-Type": "application/json"],
            body: Data(#"{"error":{"code":"unavailable","message":"Der MCP-Dienst ist noch nicht verfügbar."}}"#.utf8)
        )
    }

    public func status() async -> MCPStatus {
        .disabled
    }

    public func setEnabled(_ enabled: Bool) async throws {
        throw MaatError.notImplemented("MaatMCPService.setEnabled")
    }

    public func setPort(_ port: Int) async throws {
        throw MaatError.notImplemented("MaatMCPService.setPort")
    }

    public func accessToken() async throws -> String {
        throw MaatError.notImplemented("MaatMCPService.accessToken")
    }

    public func regenerateToken() async throws -> String {
        throw MaatError.notImplemented("MaatMCPService.regenerateToken")
    }
}
