import Foundation

/// Lesende Fassade der Planung für Oberfläche, Chat und MCP.
public protocol PlanningReading: Sendable {
    func snapshot() async -> PlanningSnapshot
    func refresh() async throws -> PlanningSnapshot
    func setWindow(_ interval: DateInterval) async throws -> PlanningSnapshot
    func updates() async -> AsyncStream<PlanningSnapshot>
    func requestAccess(_ entity: AppleEntity) async throws -> AccessState
}
