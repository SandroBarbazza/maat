import Foundation
import Testing
import MaatCore
import MaatFakes

/// Zu testendes Verhalten 18: InMemoryMaatStore mit Journal.
@Suite("WP_0002 InMemoryMaatStore", .timeLimit(.minutes(1)))
struct WP0002StoreTests {

    private static let start = Date(timeIntervalSince1970: 1_796_626_800)   // 2026-12-07 07:00 UTC

    private static func sortedByID<R: MaatRecord>(_ records: [R]) -> [R] {
        records.sorted { $0.id.raw.uuidString < $1.id.raw.uuidString }
    }

    private static func area(_ id: MaatID, _ name: String, sortIndex: Int = 0) -> Area {
        Area(id: id, name: name, colorName: "blau", targetListID: nil, targetCalendarID: nil, sortIndex: sortIndex, archivedAt: nil)
    }

    @Test("all, get, Ersetzen und Löschen")
    func crud() async throws {
        let ids = SequentialIDGenerator()
        let store = InMemoryMaatStore(deviceID: "geraet-1", clock: TestClock(Self.start))
        let first = Self.area(ids.next(), "Studium", sortIndex: 0)
        let second = Self.area(ids.next(), "Sport", sortIndex: 1)
        let setting = AppSetting(id: ids.next(), key: "ansicht.start", value: "heute")
        try await store.apply([.upsert(first), .upsert(second), .upsert(setting)])

        #expect(Self.sortedByID(try await store.all(Area.self)) == Self.sortedByID([first, second]))
        #expect(try await store.all(AppSetting.self) == [setting])
        #expect(try await store.all(Estimate.self).isEmpty)
        #expect(try await store.get(Area.self, id: first.id) == first)
        #expect(try await store.get(AppSetting.self, id: setting.id) == setting)
        #expect(try await store.get(Area.self, id: ids.next()) == nil)

        var renamed = first
        renamed.name = "Studium HS"
        renamed.archivedAt = Self.start
        try await store.apply([.upsert(renamed)])
        #expect(try await store.get(Area.self, id: first.id) == renamed)
        #expect(try await store.all(Area.self).count == 2)

        try await store.apply([.delete(.area, second.id)])
        #expect(try await store.get(Area.self, id: second.id) == nil)
        #expect(try await store.all(Area.self) == [renamed])
        #expect(try await store.all(AppSetting.self) == [setting])
    }

    @Test("Zusammengesetzte Datensätze kommen dekodiert unverändert zurück")
    func roundTripsNestedRecords() async throws {
        let ids = SequentialIDGenerator()
        let clock = TestClock(Self.start)
        let store = InMemoryMaatStore(deviceID: "geraet-1", clock: clock)
        let key = AppleItemKey(entity: .event, localID: "L7", externalID: "X7", calendarID: "kal-a", sourceID: "quelle-a",
                               occurrenceDate: Self.start)
        let item = ItemRecord(id: ids.next(), ref: key, state: .unavailable(since: Self.start),
                              lastKnown: ItemFingerprint(title: "Lerngruppe", calendarID: "kal-a", date: Self.start,
                                                         isCompleted: false, completionDate: nil),
                              isWorkBlock: true, isDeadline: false, parentID: nil, seriesID: ids.next(),
                              startedAt: nil, createdAt: Self.start)
        let series = RecurringSeries(id: ids.next(), recurrence: .afterCompletion(RecurrenceInterval(value: 2, unit: .weekly)),
                                     currentItemID: item.id, currentDue: DueDate(date: Self.start, hasTime: false),
                                     pendingFollowUp: nil)
        try await store.apply([.upsert(item), .upsert(series)])
        #expect(try await store.get(ItemRecord.self, id: item.id) == item)
        #expect(try await store.get(RecurringSeries.self, id: series.id) == series)
    }

    @Test("apply schreibt je Änderung einen Journaleintrag mit fortlaufender Folge, Zeit, Gerät und Nutzlast")
    func journalEntries() async throws {
        let ids = SequentialIDGenerator()
        let clock = TestClock(Self.start)
        let store = InMemoryMaatStore(deviceID: "geraet-7", clock: clock)
        #expect(await store.deviceID() == "geraet-7")

        let area = Self.area(ids.next(), "Studium")
        let setting = AppSetting(id: ids.next(), key: "ansicht.start", value: "woche")
        let estimate = Estimate(id: ids.next(), itemID: ids.next(), totalMinutes: 90)
        try await store.apply([.upsert(area), .upsert(setting), .upsert(estimate)])

        let firstBatch = try await store.journal(after: 0)
        #expect(firstBatch.map(\.sequence) == [1, 2, 3])
        #expect(firstBatch.map(\.kind) == [.area, .appSetting, .estimate])
        #expect(firstBatch.map(\.recordID) == [area.id, setting.id, estimate.id])
        #expect(firstBatch.allSatisfy { $0.isDelete == false })
        #expect(firstBatch.allSatisfy { $0.changedAt == Self.start })
        #expect(firstBatch.allSatisfy { $0.deviceID == "geraet-7" })
        if firstBatch.count == 3 {
            let decoder = JSONDecoder()
            let areaPayload = try #require(firstBatch[0].payload)
            let settingPayload = try #require(firstBatch[1].payload)
            let estimatePayload = try #require(firstBatch[2].payload)
            #expect(try decoder.decode(Area.self, from: areaPayload) == area)
            #expect(try decoder.decode(AppSetting.self, from: settingPayload) == setting)
            #expect(try decoder.decode(Estimate.self, from: estimatePayload) == estimate)
        }

        clock.advance(60)
        var renamed = area
        renamed.name = "Studium HS"
        try await store.apply([.upsert(renamed), .delete(.appSetting, setting.id)])

        let all = try await store.journal(after: 0)
        #expect(all.map(\.sequence) == [1, 2, 3, 4, 5])
        let times = all.map(\.logicalTime)
        #expect(zip(times, times.dropFirst()).allSatisfy { $0 < $1 })
        let later = try await store.journal(after: 3)
        #expect(later.map(\.sequence) == [4, 5])
        if later.count == 2 {
            #expect(later[0].kind == .area)
            #expect(later[0].recordID == area.id)
            #expect(later[0].isDelete == false)
            let renamedPayload = try #require(later[0].payload)
            #expect(try JSONDecoder().decode(Area.self, from: renamedPayload) == renamed)
            #expect(later[1].kind == .appSetting)
            #expect(later[1].recordID == setting.id)
            #expect(later[1].isDelete)
            #expect(later[1].payload == nil)
            #expect(later.allSatisfy { $0.changedAt == Self.start.addingTimeInterval(60) })
            #expect(later.allSatisfy { $0.deviceID == "geraet-7" })
        }
        #expect(try await store.journal(after: 5).isEmpty)
        #expect(try await store.journal(after: 4).map(\.sequence) == [5])
    }

    @Test("Löschen eines fehlenden Datensatzes ist ohne Wirkung und ohne Journaleintrag")
    func deletingMissingRecordIsNoOp() async throws {
        let ids = SequentialIDGenerator()
        let store = InMemoryMaatStore(deviceID: "geraet-1", clock: TestClock(Self.start))
        let area = Self.area(ids.next(), "Studium")
        try await store.apply([.upsert(area)])
        try await store.apply([.delete(.area, ids.next())])
        #expect(try await store.journal(after: 0).map(\.sequence) == [1])
        #expect(try await store.all(Area.self) == [area])

        let setting = AppSetting(id: ids.next(), key: "k", value: "v")
        try await store.apply([.upsert(setting)])
        #expect(try await store.journal(after: 0).map(\.sequence) == [1, 2])
    }

    @Test("setNextApplyError: apply wirft persistence, nichts ändert sich; das nächste apply gelingt mit fortlaufender Folge")
    func nextApplyErrorIsAtomic() async throws {
        let ids = SequentialIDGenerator()
        let store = InMemoryMaatStore(deviceID: "geraet-1", clock: TestClock(Self.start))
        let area = Self.area(ids.next(), "Studium")
        try await store.apply([.upsert(area)])
        let journalBefore = try await store.journal(after: 0)

        await store.setNextApplyError("Datenträger voll")
        let other = Self.area(ids.next(), "Sport")
        var renamed = area
        renamed.name = "Studium HS"
        let error = await wp0002Error {
            try await store.apply([.upsert(other), .upsert(renamed), .delete(.area, area.id)])
        }
        #expect(wp0002Case(error) == "persistence")
        #expect(try await store.all(Area.self) == [area])
        #expect(try await store.get(Area.self, id: other.id) == nil)
        #expect(try await store.journal(after: 0) == journalBefore)

        try await store.apply([.upsert(other)])
        #expect(Self.sortedByID(try await store.all(Area.self)) == Self.sortedByID([area, other]))
        #expect(try await store.journal(after: 0).map(\.sequence) == [1, 2])
    }

    @Test("changes() nennt die betroffenen Arten")
    func changesNameKinds() async throws {
        let ids = SequentialIDGenerator()
        let store = InMemoryMaatStore(deviceID: "geraet-1", clock: TestClock(Self.start))
        let probe = WP0002StreamProbe(await store.changes())
        try await store.apply([.upsert(Self.area(ids.next(), "Studium")),
                               .upsert(AppSetting(id: ids.next(), key: "k", value: "v"))])

        let expected: Set<RecordKind> = [.area, .appSetting]
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(10))
        var union: Set<RecordKind> = []
        while clock.now < deadline {
            union = (await probe.items()).reduce(into: Set<RecordKind>()) { $0.formUnion($1) }
            let finished = await probe.collector.finished
            if union.isSuperset(of: expected) || finished { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(union == expected)

        // Mehrere Abonnenten erhalten dasselbe Signal.
        let second = WP0002StreamProbe(await store.changes())
        let third = WP0002StreamProbe(await store.changes())
        try await store.apply([.upsert(Estimate(id: ids.next(), itemID: ids.next(), totalMinutes: 30))])
        #expect(await second.waitFor(count: 1))
        #expect(await third.waitFor(count: 1))
        #expect((await second.items()).first == [.estimate])
        #expect((await third.items()).first == [.estimate])
        probe.cancel()
        second.cancel()
        third.cancel()
    }
}
