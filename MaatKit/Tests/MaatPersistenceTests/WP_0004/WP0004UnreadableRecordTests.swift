import Foundation
import SwiftData
import Testing
import MaatCore
import MaatFakes
@testable import MaatPersistence

/// v1/WP_0004, Punkt 12: Ein nicht lesbarer Datensatz wird übersprungen.
/// Die beschädigten Zeilen werden über `StoredRecord` direkt in den In-Memory-Container geschrieben.
@Suite("WP_0004 Nicht lesbarer Datensatz", .timeLimit(.minutes(1)))
struct WP0004UnreadableRecordTests {
    @Test("Punkt 12: Ein Datensatz mit nicht lesbarer Nutzlast blockiert all für die übrigen derselben Art nicht")
    func unreadablePayloadIsSkipped() async throws {
        let container = try SwiftDataMaatStore.makeContainer(storeURL: nil)
        let context = ModelContext(container)
        context.insert(StoredRecord(
            kind: RecordKind.area.rawValue,
            recordID: UUID(),
            payload: Data("kein JSON".utf8),
            updatedAt: WP0004Env.base,
            logicalTime: 1
        ))
        context.insert(StoredRecord(
            kind: RecordKind.area.rawValue,
            recordID: UUID(),
            payload: Data("{\"unbekannt\":true}".utf8),
            updatedAt: WP0004Env.base,
            logicalTime: 2
        ))
        try context.save()

        let store = try SwiftDataMaatStore(container: container, clock: WP0004Env.clock())
        let first = WP0004Env.area("Lesbar eins")
        let second = WP0004Env.area("Lesbar zwei", sortIndex: 1)
        try await store.apply([.upsert(first), .upsert(second)])

        let areas = try await store.all(Area.self)
        #expect(WP0004Env.sortedByID(areas) == WP0004Env.sortedByID([first, second]))
        #expect(try await store.get(Area.self, id: second.id) == second)
    }
}
