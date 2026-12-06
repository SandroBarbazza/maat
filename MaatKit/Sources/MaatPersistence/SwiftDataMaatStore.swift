import Foundation
import MaatCore

/// SwiftData-Speicher der maat-Daten mit Journal (L4). `storeURL` `nil` = nur im Speicher.
/// Stub (WP_0001): legt nichts an, liest leer und wirft beim Schreiben
/// `MaatError.notImplemented`. Umsetzung WP_0004.
public actor SwiftDataMaatStore: MaatStore {
    private let storeURL: URL?
    private let clock: any MaatClock

    public init(storeURL: URL?, clock: any MaatClock) throws {
        self.storeURL = storeURL
        self.clock = clock
    }

    public func all<R: MaatRecord>(_ type: R.Type) async throws -> [R] {
        []
    }

    public func get<R: MaatRecord>(_ type: R.Type, id: MaatID) async throws -> R? {
        nil
    }

    public func apply(_ changes: [RecordChange]) async throws {
        throw MaatError.notImplemented("SwiftDataMaatStore.apply")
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
        ""
    }
}
