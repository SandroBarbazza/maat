import Foundation
import Testing
import MaatCore
import MaatFakes
import MaatPersistence

/// v1/WP_0021, Punkt 14: `SwiftDataMaatStore` und `InMemoryMaatStore` liefern für dieselben Eingaben
/// denselben `MergeReport` und denselben Endstand. Der In-Memory-Speicher übernimmt dafür die Geräte-ID
/// des SwiftData-Speichers; beide erhalten dieselbe lokale Vorgeschichte mit gleich gestellten Uhren.
@Suite("WP_0021 Gleichwertigkeit der Speicher", .timeLimit(.minutes(1)))
struct WP0021EquivalenceTests {
    private struct Stores {
        let swiftData: WP0021Store
        let memory: WP0021Store
        let device: String
    }

    private static func makeStores() async throws -> Stores {
        let clockS = TestClock(WP0021Env.base)
        let clockM = TestClock(WP0021Env.base)
        let swiftData = try WP0021Env.swiftDataStore(clock: clockS)
        let device = await swiftData.deviceID()
        let memory = InMemoryMaatStore(deviceID: device, clock: clockM)
        return Stores(swiftData: swiftData, memory: memory, device: device)
    }

    private static func localHistory(_ store: WP0021Store, device: String) async throws {
        try await store.apply([
            .upsert(WP0021Env.area(1, name: "Lokal eins")),
            .upsert(WP0021Env.area(2, name: "Lokal zwei")),
            .upsert(WP0021Env.area(3, name: "Lokal drei")),
        ])
        try await store.apply([.upsert(WP0021Env.item(4, localID: "lokal-l-4", title: "Titel lokal"))])
        try await store.apply([.upsert(WP0021Env.narrowPolicy())])
        try await store.apply([
            .upsert(WP0021Env.workSession(1)),
            .upsert(WP0021Env.event(1, session: 1, .start, at: 0, device: device)),
        ])
        try await store.apply([.delete(.area, WP0021Env.id(3, group: 0xA0))])
    }

    private static func remote(localJournal: [ChangeEntry]) throws -> [ChangeEntry] {
        let large = WP0021Env.largeDevice
        let small = WP0021Env.smallDevice
        let areaOne = WP0021Env.id(1, group: 0xA0)
        let areaTwo = WP0021Env.id(2, group: 0xA0)
        let timeOne = try #require(localJournal.last { $0.recordID == areaOne }?.logicalTime)
        let timeTwo = try #require(localJournal.last { $0.recordID == areaTwo }?.logicalTime)
        let echo = try #require(localJournal.first)
        var remoteItem = WP0021Env.item(4, localID: "lokal-r-4", title: "Titel fremd", externalID: "extern-neu", isWorkBlock: true)
        remoteItem.isDeadline = true
        return [
            WP0021Env.upsertEntry(WP0021Env.area(1, name: "Fremd gewinnt"), device: large, time: timeOne),
            WP0021Env.upsertEntry(WP0021Env.area(2, name: "Fremd unterliegt"), device: small, time: timeTwo),
            WP0021Env.upsertEntry(WP0021Env.area(9, name: "Fremd neu"), device: small, time: 3),
            WP0021Env.upsertEntry(remoteItem, device: large, time: 50),
            WP0021Env.upsertEntry(WP0021Env.item(5, localID: "lokal-r-5", title: "Fremd fehlt lokal"), device: large, time: 51),
            WP0021Env.upsertEntry(WP0021Env.widePolicy(), device: large, time: 60),
            WP0021Env.upsertEntry(WP0021Env.proposal(1), device: large, time: 61),
            WP0021Env.upsertEntry(WP0021Env.event(2, session: 1, .stop, at: WP0021Env.minutes(30), device: large), device: large, time: 62),
            WP0021Env.deleteEntry(.sessionEvent, WP0021Env.id(1, group: 0xE0), device: large, time: 63),
            WP0021Env.deleteEntry(.workSession, WP0021Env.id(1, group: 0x5E), device: large, time: 64),
            WP0021Env.rawEntry(.area, WP0021Env.id(7, group: 0xA0), payload: nil, device: small, time: 65),
            WP0021Env.rawEntry(.estimate, WP0021Env.id(8, group: 0xE5), payload: Data("{\"kaputt\":1}".utf8), device: small, time: 66),
            WP0021Env.upsertEntry(WP0021Env.earmark(6), device: large, time: 67),
            echo,
        ]
    }

    @Test("Punkt 14: Gleiche Eingaben ergeben in beiden Speichern denselben Bericht und denselben Endstand")
    func sameReportAndState() async throws {
        let stores = try await Self.makeStores()
        try await Self.localHistory(stores.swiftData, device: stores.device)
        try await Self.localHistory(stores.memory, device: stores.device)
        let localS = try await WP0021Env.fullJournal(stores.swiftData)
        let localM = try await WP0021Env.fullJournal(stores.memory)
        try #require(WP0021JournalLine.lines(localS) == WP0021JournalLine.lines(localM))
        let remote = try Self.remote(localJournal: localS)

        let reportS = try await stores.swiftData.merge(remote)
        let reportM = try await stores.memory.merge(remote)

        #expect(reportS == reportM)
        #expect(reportS.applied > 0)
        #expect(try await WP0021Snapshot.of(stores.swiftData) == WP0021Snapshot.of(stores.memory))
        let journalS = try await WP0021Env.fullJournal(stores.swiftData)
        let journalM = try await WP0021Env.fullJournal(stores.memory)
        #expect(WP0021JournalLine.sortedLines(journalS) == WP0021JournalLine.sortedLines(journalM))
        #expect(journalS.count == journalM.count)

        let againS = try await stores.swiftData.merge(remote)
        let againM = try await stores.memory.merge(remote)
        #expect(againS == againM)
        #expect(againS.applied == 0)

        let nextS = try #require(try await WP0021Env.applyOne(stores.swiftData, .upsert(WP0021Env.area(20, name: "Danach"))))
        let nextM = try #require(try await WP0021Env.applyOne(stores.memory, .upsert(WP0021Env.area(20, name: "Danach"))))
        #expect(nextS.logicalTime == nextM.logicalTime)
        #expect(try await WP0021Snapshot.of(stores.swiftData) == WP0021Snapshot.of(stores.memory))
    }

    @Test("Punkt 14: Eine leere fremde Liste ergibt in beiden Speichern einen leeren Bericht ohne Änderung")
    func emptyRemote() async throws {
        let stores = try await Self.makeStores()
        try await Self.localHistory(stores.swiftData, device: stores.device)
        try await Self.localHistory(stores.memory, device: stores.device)
        let beforeS = try await WP0021Env.fullJournal(stores.swiftData)
        let beforeM = try await WP0021Env.fullJournal(stores.memory)

        let reportS = try await stores.swiftData.merge([])
        let reportM = try await stores.memory.merge([])

        #expect(reportS == MergeReport(applied: 0, skipped: 0, conflicts: 0))
        #expect(reportM == reportS)
        #expect(try await WP0021Env.fullJournal(stores.swiftData) == beforeS)
        #expect(try await WP0021Env.fullJournal(stores.memory) == beforeM)
    }
}
