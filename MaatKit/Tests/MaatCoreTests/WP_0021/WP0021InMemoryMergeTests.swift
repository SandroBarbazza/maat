import Foundation
import Testing
import MaatCore
import MaatFakes

/// v1/WP_0021, Punkt 13 und Grundfall am `InMemoryMaatStore`.
@Suite("WP_0021 Zusammenführung im In-Memory-Speicher", .timeLimit(.minutes(1)))
struct WP0021InMemoryMergeTests {
    private typealias C = WP0021Core

    private static func remote() -> [ChangeEntry] {
        var changed = C.area(1, name: "Lokal")
        changed.name = "Fremd geändert"
        return [
            C.upsert(changed, device: C.deviceB, time: 50),
            C.upsert(C.area(2, name: "Fremd neu"), device: C.deviceB, time: 51),
            C.upsert(C.event(1, .start, minute: 0, device: C.deviceB), device: C.deviceB, time: 52),
        ]
    }

    @Test("InMemoryMaatStore ist ChangeMerging und wendet fremde Einträge an")
    func mergesIntoInMemoryStore() async throws {
        let store = InMemoryMaatStore(deviceID: C.deviceA, clock: TestClock(C.base))
        let merging: any ChangeMerging = store
        try await store.apply([.upsert(C.area(1, name: "Lokal"))])

        let report = try await merging.merge(Self.remote())

        #expect(report.applied == 3)
        #expect(report.skipped == 0)
        #expect(try await store.get(Area.self, id: C.id(1, group: 0xA0))?.name == "Fremd geändert")
        #expect(try await store.get(Area.self, id: C.id(2, group: 0xA0)) == C.area(2, name: "Fremd neu"))
        #expect(try await store.all(SessionEvent.self).count == 1)
    }

    @Test("Punkt 13: Scheitert das Anwenden, bleiben Datensätze, Journal und logische Uhr unverändert")
    func failedMergeLeavesStoreUnchanged() async throws {
        let store = InMemoryMaatStore(deviceID: C.deviceA, clock: TestClock(C.base))
        try await store.apply([.upsert(C.area(1, name: "Lokal"))])
        let journalBefore = try await store.journal(after: 0)
        let areasBefore = try await store.all(Area.self)

        await store.setNextApplyError("synthetischer Fehler")
        await #expect(throws: (any Error).self) {
            _ = try await store.merge(Self.remote())
        }

        #expect(try await store.journal(after: 0) == journalBefore)
        #expect(try await store.all(Area.self) == areasBefore)
        #expect(try await store.all(SessionEvent.self).isEmpty)

        await store.setNextApplyError(nil)
        try await store.apply([.upsert(C.earmark(3))])
        let next = try #require(try await store.journal(after: journalBefore.last?.sequence ?? 0).last)
        #expect(next.logicalTime < 50)

        let retry = try await store.merge(Self.remote())
        #expect(retry.applied == 3)
    }
}
