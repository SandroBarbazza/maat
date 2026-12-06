import Foundation
import MaatCore
import Observation

/// Zugriffsstand auf Kalender und Erinnerungen mit Anfrage.
@MainActor @Observable public final class AccessStatusModel {
    /// Eine fehlende Angabe gilt als `.notDetermined`; der Stand führt jede `AppleEntity`.
    public private(set) var states: [AppleEntity: AccessState]
    public private(set) var errorMessage: String?

    @ObservationIgnored private let reading: any PlanningReading

    public init(reading: any PlanningReading) {
        self.reading = reading
        self.states = Self.complete([:])
        self.errorMessage = nil
    }

    /// Übernimmt den Stand aus `reading.snapshot().access`.
    public func load() async {
        let snapshot = await reading.snapshot()
        states = Self.complete(snapshot.access)
    }

    /// Fragt über `reading.requestAccess` an; ein Fehler erscheint in `errorMessage`.
    public func request(_ entity: AppleEntity) async {
        do {
            let state = try await reading.requestAccess(entity)
            states[entity] = state
            errorMessage = nil
        } catch {
            errorMessage = "Der Zugriff auf \(Self.name(of: entity)) konnte nicht angefragt werden."
        }
    }

    private static func complete(_ access: [AppleEntity: AccessState]) -> [AppleEntity: AccessState] {
        var result: [AppleEntity: AccessState] = [:]
        for entity in AppleEntity.allCases {
            result[entity] = access[entity] ?? .notDetermined
        }
        return result
    }

    static func name(of entity: AppleEntity) -> String {
        switch entity {
        case .event:
            return "Kalender"
        case .reminder:
            return "Erinnerungen"
        }
    }
}
