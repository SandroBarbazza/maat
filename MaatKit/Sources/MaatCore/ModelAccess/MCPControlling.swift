import Foundation

public enum MCPStatus: Sendable, Equatable {
    case disabled
    case running(port: Int)
    case failed(String)
}

/// Steuerung des lokalen MCP-Dienstes aus den Einstellungen.
public protocol MCPControlling: Sendable {
    func status() async -> MCPStatus
    func setEnabled(_ enabled: Bool) async throws
    func setPort(_ port: Int) async throws
    /// Nur zur Anzeige und Kopie in den Einstellungen.
    func accessToken() async throws -> String
    func regenerateToken() async throws -> String
}
