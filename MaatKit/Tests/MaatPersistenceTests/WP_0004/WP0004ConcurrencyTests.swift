import Foundation
import Testing
import MaatCore
import MaatFakes
import MaatPersistence

/// v1/WP_0004, Punkt 11: 50 gleichzeitige `apply`-Aufrufe.
@Suite("WP_0004 Gleichzeitige Änderungen", .timeLimit(.minutes(1)))
struct WP0004ConcurrencyTests {
    @Test("Punkt 11: 50 gleichzeitige apply-Aufrufe: alle Datensätze vorhanden, Folgenummern eindeutig")
    func fiftyConcurrentApplies() async throws {
        let store = try WP0004Env.freshStore(clock: WP0004Env.clock())
        let areas = (0..<50).map { WP0004Env.area("Bereich \($0)", sortIndex: $0) }
        let events = (0..<50).map { WP0004Env.sessionEvent(.start, offset: TimeInterval($0)) }

        try await withThrowingTaskGroup(of: Void.self) { group in
            for (area, event) in zip(areas, events) {
                group.addTask {
                    try await store.apply([.upsert(area), .upsert(event)])
                }
            }
            try await group.waitForAll()
        }

        let storedAreas = try await store.all(Area.self)
        #expect(WP0004Env.sortedByID(storedAreas) == WP0004Env.sortedByID(areas))
        let storedEvents = try await store.all(SessionEvent.self)
        #expect(WP0004Env.sortedByID(storedEvents) == WP0004Env.sortedByID(events))

        let journal = try await WP0004Env.fullJournal(store)
        #expect(journal.count == 100)
        let sequences = journal.map(\.sequence)
        #expect(Set(sequences).count == journal.count)
        #expect(sequences == sequences.sorted())
        WP0004Env.expectGapless(journal)
        WP0004Env.expectStrictlyIncreasingLogicalTime(journal)
        let expectedIDs = Set(areas.map(\.id)).union(events.map(\.id))
        #expect(Set(journal.map(\.recordID)) == expectedIDs)
        let deviceID = await store.deviceID()
        #expect(journal.allSatisfy { $0.deviceID == deviceID })
    }
}
