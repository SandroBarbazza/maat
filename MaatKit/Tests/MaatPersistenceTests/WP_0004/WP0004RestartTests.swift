import Foundation
import SwiftData
import Testing
import MaatCore
import MaatFakes
import MaatPersistence

/// v1/WP_0004, Punkte 8 und 9: «Neustart» über demselben In-Memory-Container und getrennte Stores.
@Suite("WP_0004 Neustart und getrennte Stores", .timeLimit(.minutes(1)))
struct WP0004RestartTests {
    private struct FirstRun {
        let deviceID: String
        let journal: [ChangeEntry]
    }

    /// Öffnet einen ersten Store, schreibt und gibt ihn beim Verlassen wieder frei.
    private static func firstRun(
        container: ModelContainer,
        clock: TestClock,
        area: Area,
        event: SessionEvent,
        setting: AppSetting
    ) async throws -> FirstRun {
        let store = try SwiftDataMaatStore(container: container, clock: clock)
        try await store.apply([.upsert(area), .upsert(event)])
        clock.advance(30)
        try await store.apply([.upsert(setting)])
        return FirstRun(deviceID: await store.deviceID(), journal: try await store.journal(after: -1))
    }

    @Test("Punkt 8: Ein zweiter Store über demselben Container sieht alles und setzt das Journal fort")
    func restartOnSameContainer() async throws {
        let clock = WP0004Env.clock()
        let container = try SwiftDataMaatStore.makeContainer(storeURL: nil)
        let area = WP0004Env.area("Vor dem Neustart")
        let event = WP0004Env.sessionEvent(.start)
        let setting = WP0004Env.appSetting("synth.neustart", value: "ja")
        let first = try await Self.firstRun(container: container, clock: clock, area: area, event: event, setting: setting)
        #expect(!first.deviceID.isEmpty)
        try #require(first.journal.count == 3)
        let last = try #require(first.journal.last)
        let maxLogicalTime = try #require(first.journal.map(\.logicalTime).max())

        let second = try SwiftDataMaatStore(container: container, clock: clock)
        #expect(await second.deviceID() == first.deviceID)
        #expect(try await second.journal(after: -1) == first.journal)
        #expect(try await second.get(Area.self, id: area.id) == area)
        #expect(try await second.all(SessionEvent.self) == [event])
        #expect(try await second.all(AppSetting.self) == [setting])

        clock.advance(60)
        let stop = WP0004Env.sessionEvent(.stop, offset: 60)
        var renamed = area
        renamed.name = "Nach dem Neustart"
        try await second.apply([.upsert(stop), .upsert(renamed)])

        let continued = try await second.journal(after: last.sequence)
        try #require(continued.count == 2)
        #expect(continued[0].sequence == last.sequence + 1)
        #expect(continued[0].logicalTime > maxLogicalTime)
        #expect(continued.allSatisfy { $0.deviceID == first.deviceID })
        #expect(continued.allSatisfy { $0.changedAt == clock.now() })
        let whole = try await second.journal(after: -1)
        #expect(whole.count == 5)
        WP0004Env.expectGapless(whole)
        WP0004Env.expectStrictlyIncreasingLogicalTime(whole)
        #expect(try await second.get(Area.self, id: area.id) == renamed)

        // Ein dritter Store sieht auch die Einträge des zweiten.
        let third = try SwiftDataMaatStore(container: container, clock: clock)
        #expect(await third.deviceID() == first.deviceID)
        #expect(try await third.journal(after: -1) == whole)
    }

    @Test("Punkt 9: Zwei getrennte Stores mit storeURL nil sind unabhängig und haben verschiedene Geräte-IDs")
    func separateStoresAreIndependent() async throws {
        let one = try SwiftDataMaatStore(storeURL: nil, clock: WP0004Env.clock())
        let two = try SwiftDataMaatStore(storeURL: nil, clock: WP0004Env.clock())
        let area = WP0004Env.area("Nur im ersten")
        try await one.apply([.upsert(area)])

        #expect(try await one.get(Area.self, id: area.id) == area)
        #expect(try await two.get(Area.self, id: area.id) == nil)
        #expect(try await two.all(Area.self).isEmpty)
        #expect(try await two.journal(after: -1).isEmpty)
        #expect(try await one.journal(after: -1).count == 1)

        let deviceOne = await one.deviceID()
        let deviceTwo = await two.deviceID()
        #expect(!deviceOne.isEmpty)
        #expect(!deviceTwo.isEmpty)
        #expect(deviceOne != deviceTwo)
    }

    @Test("Punkt 9: Stores über zwei getrennten Containern haben verschiedene Geräte-IDs")
    func separateContainersHaveDistinctDeviceIDs() async throws {
        let one = try WP0004Env.freshStore(clock: WP0004Env.clock())
        let two = try WP0004Env.freshStore(clock: WP0004Env.clock())
        let deviceOne = await one.deviceID()
        let deviceTwo = await two.deviceID()
        #expect(!deviceOne.isEmpty)
        #expect(deviceOne != deviceTwo)
    }
}
