import Foundation

/// Verbindet Plan-Einträge mit maat-Datensätzen und aktuellen Apple-Referenzen.
/// Stub (WP_0001): jede Methode wirft `MaatError.notImplemented`; Umsetzung WP_0005.
public struct ItemRegistry: Sendable {
    private let apple: any AppleDataPort
    private let store: any MaatStore
    private let clock: any MaatClock
    private let ids: any IDGenerating

    public init(apple: any AppleDataPort, store: any MaatStore, clock: any MaatClock, ids: any IDGenerating) {
        self.apple = apple
        self.store = store
        self.clock = clock
        self.ids = ids
    }

    /// Legt bei Bedarf an (L11).
    public func ensureRecord(for id: PlanItemID) async throws -> ItemRecord {
        throw MaatError.notImplemented("ItemRegistry.ensureRecord")
    }

    /// Aufgelöste, aktuelle Referenz.
    public func key(for id: PlanItemID) async throws -> AppleItemKey {
        throw MaatError.notImplemented("ItemRegistry.key")
    }

    public func record(for key: AppleItemKey) async throws -> ItemRecord? {
        throw MaatError.notImplemented("ItemRegistry.record")
    }
}
