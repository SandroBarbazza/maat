import Foundation
import MaatCore
import Observation

/// Lokaler MCP-Dienst: Schalter, Port, Adresse, Zugangstoken. Das Token wird nur auf
/// ausdrückliches «Anzeigen» gelesen und nach «Verbergen» nicht mehr gehalten.
@MainActor @Observable public final class MCPSettingsModel {
    /// Vorgabeport des Dienstes (L30), bis der Stand einen anderen nennt.
    public static let defaultPort = 8787

    public private(set) var status: MCPStatus
    public private(set) var port: Int
    /// Nur nach ausdrücklichem «Anzeigen».
    public private(set) var tokenVisible: String?
    public private(set) var errorMessage: String?
    /// Ruhiger Hinweis, z. B. nach dem Erneuern eines verborgenen Tokens.
    public private(set) var notice: String?
    public private(set) var isWorking: Bool

    @ObservationIgnored private let environment: AppEnvironment

    public init(environment: AppEnvironment) {
        self.environment = environment
        self.status = .disabled
        self.port = Self.defaultPort
        self.tokenVisible = nil
        self.errorMessage = nil
        self.notice = nil
        self.isWorking = false
    }

    public var isEnabled: Bool {
        switch status {
        case .disabled:
            return false
        case .running, .failed:
            return true
        }
    }

    /// Liest den Stand; liest das Token nicht.
    public func load() async {
        await refreshStatus()
    }

    public func setEnabled(_ enabled: Bool) async {
        guard !isWorking else {
            return
        }
        isWorking = true
        defer { isWorking = false }
        clearMessages()
        do {
            try await environment.mcp.setEnabled(enabled)
            await refreshStatus()
        } catch {
            await fail(MaatText.failure(
                enabled ? "Der MCP-Dienst konnte nicht gestartet werden." : "Der MCP-Dienst konnte nicht beendet werden.",
                error
            ))
        }
    }

    public func setPort(_ port: Int) async {
        guard !isWorking else {
            return
        }
        clearMessages()
        guard (1024...65535).contains(port) else {
            errorMessage = "Der Port muss zwischen 1024 und 65535 liegen."
            return
        }
        isWorking = true
        defer { isWorking = false }
        do {
            try await environment.mcp.setPort(port)
            self.port = port
            status = await environment.mcp.status()
        } catch {
            await fail(MaatText.failure("Der Port konnte nicht geändert werden.", error))
        }
    }

    public func revealToken() async {
        clearMessages()
        do {
            tokenVisible = try await environment.mcp.accessToken()
        } catch {
            tokenVisible = nil
            errorMessage = MaatText.failure("Das Token konnte nicht gelesen werden.", error)
        }
    }

    public func hideToken() {
        tokenVisible = nil
    }

    /// Erzeugt ein neues Token; ein angezeigtes wird ersetzt, ein verborgenes bleibt verborgen.
    public func regenerateToken() async {
        guard !isWorking else {
            return
        }
        isWorking = true
        defer { isWorking = false }
        clearMessages()
        do {
            let renewed = try await environment.mcp.regenerateToken()
            if tokenVisible != nil {
                tokenVisible = renewed
            } else {
                notice = "Das Token wurde erneuert. Verbundene Clients brauchen das neue Token."
            }
        } catch {
            errorMessage = MaatText.failure("Das Token konnte nicht erneuert werden.", error)
        }
    }

    public func endpoint() -> String {
        "http://127.0.0.1:\(port)/mcp"
    }

    public func statusText() -> String {
        switch status {
        case .disabled:
            return "Aus"
        case .running(let port):
            return "Läuft auf Port \(port)"
        case .failed:
            return "Gestört"
        }
    }

    // MARK: Intern

    private func clearMessages() {
        errorMessage = nil
        notice = nil
    }

    private func refreshStatus() async {
        status = await environment.mcp.status()
        if case .running(let running) = status {
            port = running
        }
    }

    /// Nach einem Fehler: Stand neu lesen; meldet der Dienst keinen Fehler, zeigt das Modell
    /// selbst `.failed`.
    private func fail(_ message: String) async {
        errorMessage = message
        let current = await environment.mcp.status()
        if case .failed = current {
            status = current
        } else {
            status = .failed(message)
        }
    }
}
