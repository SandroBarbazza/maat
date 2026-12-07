import Foundation
import Testing
import MaatCore
import MaatFakes
import MaatPersistence

/// v1/WP_0021, Punkte 10–12: logische Uhr, Journal, Meldungen und nicht lesbare Nutzlasten, beide Speicher.
@Suite("WP_0021 Journal und logische Uhr", .timeLimit(.minutes(1)))
struct WP0021JournalMergeTests {
    @Test("Punkt 10: Die nächste lokale Änderung liegt über allen übernommenen logischen Zeiten", arguments: WP0021Setup.all)
    func nextLocalChangeAboveAdoptedTimes(setup: WP0021Setup) async throws {
        let pair = try setup.pair()
        try await pair.a.apply([.upsert(WP0021Env.area(1, name: "A eins"))])
        for number in UInt8(10)...UInt8(15) {
            try await pair.b.apply([.upsert(WP0021Env.area(number, name: "B \(number)"))])
        }
        let journalB = try await WP0021Env.fullJournal(pair.b)
        let report = try await pair.a.merge(journalB)
        #expect(report.applied == 6)
        let maxAdopted = try #require(journalB.map(\.logicalTime).max())

        let next = try #require(try await WP0021Env.applyOne(pair.a, .upsert(WP0021Env.area(2, name: "A zwei"))))
        #expect(next.logicalTime > maxAdopted)

        let far = WP0021Env.upsertEntry(WP0021Env.area(30, name: "Fern"), device: WP0021Env.largeDevice, time: 1_000)
        let farReport = try await pair.a.merge([far])
        #expect(farReport.applied == 1)
        let afterFar = try #require(try await WP0021Env.applyOne(pair.a, .upsert(WP0021Env.area(3, name: "A drei"))))
        #expect(afterFar.logicalTime > 1_000)
    }

    @Test("Punkt 11: Übernommene Einträge behalten Geräte-ID, logische Zeit und changedAt, erhalten neue Folgenummern; changes() meldet die Arten", arguments: WP0021Setup.all)
    func adoptedEntriesInJournal(setup: WP0021Setup) async throws {
        let pair = try setup.pair()
        let deviceB = await pair.b.deviceID()
        let shared = WP0021Env.area(1, name: "Gemeinsam")
        try await pair.a.apply([.upsert(shared)])
        _ = try await pair.b.merge(try await WP0021Env.fullJournal(pair.a))

        pair.clockB.advance(300)
        try await pair.b.apply([.upsert(WP0021Env.area(2, name: "Neu auf B"))])
        pair.clockB.advance(45)
        try await pair.b.apply([.upsert(WP0021Env.earmark(3))])
        pair.clockB.advance(45)
        try await pair.b.apply([.delete(.area, shared.id)])
        pair.clockA.advance(3_600)

        let journalB = try await WP0021Env.fullJournal(pair.b)
        let fromB = journalB.filter { $0.deviceID == deviceB }
        try #require(fromB.count == 3)
        let sequenceBefore = try await WP0021Env.lastSequence(pair.a)
        let stream = await pair.a.changes()
        var updates = stream.makeAsyncIterator()

        let report = try await pair.a.merge(journalB)

        #expect(report.applied == 3)
        let adopted = try await pair.a.journal(after: sequenceBefore)
        #expect(adopted.count == 3)
        #expect(WP0021JournalLine.sortedLines(adopted) == WP0021JournalLine.sortedLines(fromB))
        #expect(adopted.allSatisfy { $0.sequence > sequenceBefore })
        let fullA = try await WP0021Env.fullJournal(pair.a)
        #expect(Set(fullA.map(\.sequence)).count == fullA.count)
        WP0021Env.expectGapless(fullA)
        #expect(try await pair.a.get(Area.self, id: shared.id) == nil)

        let first = await updates.next()
        #expect(first == [.area, .earmark])
    }

    @Test("Punkt 11: Eine Zusammenführung ohne Wirkung meldet nichts über changes()", arguments: WP0021Setup.all)
    func noUpdateWithoutEffect(setup: WP0021Setup) async throws {
        let pair = try setup.pair()
        try await pair.b.apply([.upsert(WP0021Env.area(1, name: "B"))])
        let journalB = try await WP0021Env.fullJournal(pair.b)
        _ = try await pair.a.merge(journalB)

        let stream = await pair.a.changes()
        var updates = stream.makeAsyncIterator()
        let again = try await pair.a.merge(journalB)
        #expect(again.applied == 0)
        try await pair.a.apply([.upsert(WP0021Env.estimate(2, minutes: 30))])

        let first = await updates.next()
        #expect(first == [.estimate])
    }

    @Test("Punkt 12: Fremde Upserts ohne oder mit unlesbarer Nutzlast werden übersprungen und gezählt; der Rest wird angewendet", arguments: WP0021Setup.all)
    func unreadablePayloadsAreSkipped(setup: WP0021Setup) async throws {
        let (store, _) = try setup.single()
        let device = WP0021Env.largeDevice
        let missing = WP0021Env.id(1, group: 0xA0)
        let garbage = WP0021Env.id(2, group: 0xA0)
        let wrongKind = WP0021Env.id(3, group: 0xA0)
        let eventWithoutPayload = WP0021Env.id(4, group: 0xE0)
        let valid = WP0021Env.area(5, name: "Gültig")
        let validEvent = WP0021Env.event(6, session: 1, .start, at: 0, device: device)
        let remote = [
            WP0021Env.rawEntry(.area, missing, payload: nil, device: device, time: 1),
            WP0021Env.rawEntry(.area, garbage, payload: Data("kein json".utf8), device: device, time: 2),
            WP0021Env.rawEntry(.area, wrongKind, payload: WP0021Env.encode(WP0021Env.earmark(3)), device: device, time: 3),
            WP0021Env.rawEntry(.sessionEvent, eventWithoutPayload, payload: nil, device: device, time: 4),
            WP0021Env.upsertEntry(valid, device: device, time: 5),
            WP0021Env.upsertEntry(validEvent, device: device, time: 6),
        ]

        let report = try await store.merge(remote)

        #expect(report == MergeReport(applied: 2, skipped: 4, conflicts: 0))
        #expect(try await store.all(Area.self) == [valid])
        #expect(try await store.get(Area.self, id: missing) == nil)
        #expect(try await store.get(Area.self, id: garbage) == nil)
        #expect(try await store.get(Area.self, id: wrongKind) == nil)
        #expect(try await store.get(SessionEvent.self, id: eventWithoutPayload) == nil)
        #expect(try await store.get(SessionEvent.self, id: validEvent.id) == validEvent)
        let journal = try await WP0021Env.fullJournal(store)
        #expect(WP0021JournalLine.sortedLines(journal) == WP0021JournalLine.sortedLines([remote[4], remote[5]]))
    }
}
