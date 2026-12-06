import Foundation
import MaatCore

/// In-Memory-Umsetzung von `MaatStore`.
/// Stub (WP_0001): Lesen liefert leere Ergebnisse, `apply` wirft `MaatError.notImplemented`,
/// `setNextApplyError` tut nichts. Umsetzung WP_0002.
public actor InMemoryMaatStore: MaatStore {
    private let storedDeviceID: String
    private let clock: any MaatClock

    public init(deviceID: String, clock: any MaatClock) {
        self.storedDeviceID = deviceID
        self.clock = clock
    }

    /// Das nächste `apply` wirft `persistence`.
    public func setNextApplyError(_ message: String?) {}

    public func all<R: MaatRecord>(_ type: R.Type) async throws -> [R] {
        []
    }

    public func get<R: MaatRecord>(_ type: R.Type, id: MaatID) async throws -> R? {
        nil
    }

    public func apply(_ changes: [RecordChange]) async throws {
        throw MaatError.notImplemented("InMemoryMaatStore.apply")
    }

    public func journal(after sequence: Int64) async throws -> [ChangeEntry] {
        []
    }

    public func changes() async -> AsyncStream<Set<RecordKind>> {
        AsyncStream { continuation in
            continuation.finish()
        }
    }

    public func deviceID() async -> String {
        storedDeviceID
    }
}
