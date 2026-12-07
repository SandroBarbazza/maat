import Foundation
import Testing
import MaatCore
import MaatFakes
import MaatPersistence

/// v1/WP_0021, Punkte 1–4 und 9: gewöhnliche Datensätze, beide Speicher.
@Suite("WP_0021 Zusammenführung gewöhnlicher Datensätze", .timeLimit(.minutes(1)))
struct WP0021RecordMergeTests {
    @Test("Punkt 1: Unabhängige Änderungen beider Geräte bleiben auf beiden erhalten", arguments: WP0021Setup.all)
    func independentChanges(setup: WP0021Setup) async throws {
        let pair = try setup.pair()
        let area = WP0021Env.area(1, name: "Bereich")
        try await pair.a.apply([.upsert(area)])

        let initial = try await pair.b.merge(try await WP0021Env.fullJournal(pair.a))
        #expect(initial == MergeReport(applied: 1, skipped: 0, conflicts: 0))
        #expect(try await pair.b.get(Area.self, id: area.id) == area)

        pair.advance(60)
        var renamed = area
        renamed.name = "Bereich umbenannt"
        renamed.sortIndex = 4
        try await pair.a.apply([.upsert(renamed)])
        let earmark = WP0021Env.earmark(2)
        try await pair.b.apply([.upsert(earmark)])

        let (intoA, intoB) = try await WP0021Env.exchange(pair.a, pair.b)

        #expect(intoA == MergeReport(applied: 1, skipped: 1, conflicts: 0))
        #expect(intoB.applied == 1)
        #expect(intoB.skipped == 1)
        for store in [pair.a, pair.b] {
            #expect(try await store.get(Area.self, id: area.id) == renamed)
            #expect(try await store.get(Earmark.self, id: earmark.id) == earmark)
        }
        #expect(try await WP0021Snapshot.of(pair.a) == WP0021Snapshot.of(pair.b))
    }

    @Test("Punkt 2: Die höhere logische Zeit gewinnt auf beiden Geräten gleich; je Seite ein Konflikt", arguments: WP0021Setup.all)
    func higherLogicalTimeWins(setup: WP0021Setup) async throws {
        let pair = try setup.pair()
        let shared = WP0021Env.area(1, name: "Gemeinsam")
        try await pair.a.apply([.upsert(shared)])
        _ = try await pair.b.merge(try await WP0021Env.fullJournal(pair.a))

        pair.advance(60)
        try await pair.a.apply([.upsert(WP0021Env.area(2, name: "Nur A, erste"))])
        try await pair.a.apply([.upsert(WP0021Env.area(3, name: "Nur A, zweite"))])
        var fromA = shared
        fromA.name = "Von A"
        fromA.sortIndex = 1
        let entryA = try #require(try await WP0021Env.applyOne(pair.a, .upsert(fromA)))
        var fromB = shared
        fromB.name = "Von B"
        fromB.sortIndex = 2
        let entryB = try #require(try await WP0021Env.applyOne(pair.b, .upsert(fromB)))
        try #require(entryA.logicalTime > entryB.logicalTime)

        let (intoA, intoB) = try await WP0021Env.exchange(pair.a, pair.b)

        #expect(intoA == MergeReport(applied: 0, skipped: 2, conflicts: 1))
        #expect(intoB == MergeReport(applied: 3, skipped: 1, conflicts: 1))
        #expect(try await pair.a.get(Area.self, id: shared.id) == fromA)
        #expect(try await pair.b.get(Area.self, id: shared.id) == fromA)
        #expect(try await WP0021Snapshot.of(pair.a) == WP0021Snapshot.of(pair.b))
    }

    @Test("Punkt 2: Konkurrierende Änderungen enden auf beiden Geräten gleich (Gleichstand: grössere Geräte-ID)", arguments: WP0021Setup.all)
    func competingChangesSameOnBoth(setup: WP0021Setup) async throws {
        let pair = try setup.pair()
        let shared = WP0021Env.area(1, name: "Gemeinsam")
        try await pair.a.apply([.upsert(shared)])
        _ = try await pair.b.merge(try await WP0021Env.fullJournal(pair.a))

        pair.advance(60)
        var fromA = shared
        fromA.name = "Von A"
        var fromB = shared
        fromB.name = "Von B"
        let entryA = try #require(try await WP0021Env.applyOne(pair.a, .upsert(fromA)))
        let entryB = try #require(try await WP0021Env.applyOne(pair.b, .upsert(fromB)))
        let aWins: Bool
        if entryA.logicalTime != entryB.logicalTime {
            aWins = entryA.logicalTime > entryB.logicalTime
        } else {
            aWins = entryA.deviceID > entryB.deviceID
        }

        let (intoA, intoB) = try await WP0021Env.exchange(pair.a, pair.b)

        let winner = aWins ? fromA : fromB
        #expect(try await pair.a.get(Area.self, id: shared.id) == winner)
        #expect(try await pair.b.get(Area.self, id: shared.id) == winner)
        #expect(intoA.conflicts == 1)
        #expect(intoB.conflicts == 1)
        #expect((aWins ? intoA : intoB) == MergeReport(applied: 0, skipped: 2, conflicts: 1))
        #expect((aWins ? intoB : intoA) == MergeReport(applied: 1, skipped: 1, conflicts: 1))
        #expect(try await WP0021Snapshot.of(pair.a) == WP0021Snapshot.of(pair.b))
    }

    @Test("Punkt 2: Gleichstand der logischen Zeit – die grössere Geräte-ID gewinnt; beides zählt als Konflikt", arguments: WP0021Setup.all)
    func tieBreakByDeviceID(setup: WP0021Setup) async throws {
        let (store, _) = try setup.single()
        let first = WP0021Env.area(1, name: "Lokal eins")
        let second = WP0021Env.area(2, name: "Lokal zwei")
        let entryFirst = try #require(try await WP0021Env.applyOne(store, .upsert(first)))
        let entrySecond = try #require(try await WP0021Env.applyOne(store, .upsert(second)))

        var fromLarge = first
        fromLarge.name = "Fremd, grosse Geräte-ID"
        var fromSmall = second
        fromSmall.name = "Fremd, kleine Geräte-ID"
        let remote = [
            WP0021Env.upsertEntry(fromLarge, device: WP0021Env.largeDevice, time: entryFirst.logicalTime),
            WP0021Env.upsertEntry(fromSmall, device: WP0021Env.smallDevice, time: entrySecond.logicalTime),
        ]

        let report = try await store.merge(remote)

        #expect(report == MergeReport(applied: 1, skipped: 1, conflicts: 2))
        #expect(try await store.get(Area.self, id: first.id) == fromLarge)
        #expect(try await store.get(Area.self, id: second.id) == second)
    }

    @Test("Punkt 3: Eine spätere Änderung gewinnt gegen eine frühere Löschung", arguments: WP0021Setup.all)
    func laterChangeBeatsEarlierDelete(setup: WP0021Setup) async throws {
        let pair = try setup.pair()
        let shared = WP0021Env.area(1, name: "Gemeinsam")
        try await pair.a.apply([.upsert(shared)])
        _ = try await pair.b.merge(try await WP0021Env.fullJournal(pair.a))

        pair.advance(60)
        let deletion = try #require(try await WP0021Env.applyOne(pair.b, .delete(.area, shared.id)))
        let onlyA = WP0021Env.area(2, name: "Nur A")
        try await pair.a.apply([.upsert(onlyA)])
        var changed = shared
        changed.name = "Später geändert"
        let change = try #require(try await WP0021Env.applyOne(pair.a, .upsert(changed)))
        try #require(change.logicalTime > deletion.logicalTime)

        let (intoA, intoB) = try await WP0021Env.exchange(pair.a, pair.b)

        #expect(intoA == MergeReport(applied: 0, skipped: 2, conflicts: 1))
        #expect(intoB == MergeReport(applied: 2, skipped: 1, conflicts: 1))
        for store in [pair.a, pair.b] {
            #expect(try await store.get(Area.self, id: shared.id) == changed)
            #expect(try await store.get(Area.self, id: onlyA.id) == onlyA)
        }
        #expect(try await WP0021Snapshot.of(pair.a) == WP0021Snapshot.of(pair.b))
    }

    @Test("Punkt 3: Eine spätere Löschung gewinnt gegen eine frühere Änderung", arguments: WP0021Setup.all)
    func laterDeleteBeatsEarlierChange(setup: WP0021Setup) async throws {
        let pair = try setup.pair()
        let shared = WP0021Env.area(1, name: "Gemeinsam")
        try await pair.a.apply([.upsert(shared)])
        _ = try await pair.b.merge(try await WP0021Env.fullJournal(pair.a))

        pair.advance(60)
        var changed = shared
        changed.name = "Früher geändert"
        let change = try #require(try await WP0021Env.applyOne(pair.a, .upsert(changed)))
        let onlyB = WP0021Env.area(2, name: "Nur B")
        try await pair.b.apply([.upsert(onlyB)])
        let deletion = try #require(try await WP0021Env.applyOne(pair.b, .delete(.area, shared.id)))
        try #require(deletion.logicalTime > change.logicalTime)

        let (intoA, intoB) = try await WP0021Env.exchange(pair.a, pair.b)

        #expect(intoA == MergeReport(applied: 2, skipped: 1, conflicts: 1))
        #expect(intoB == MergeReport(applied: 0, skipped: 2, conflicts: 1))
        for store in [pair.a, pair.b] {
            #expect(try await store.get(Area.self, id: shared.id) == nil)
            #expect(try await store.get(Area.self, id: onlyB.id) == onlyB)
        }
        #expect(try await WP0021Snapshot.of(pair.a) == WP0021Snapshot.of(pair.b))
    }

    @Test("Punkt 4: Wiederholte Zusammenführung derselben Einträge ändert nichts", arguments: WP0021Setup.all)
    func repeatedMergeChangesNothing(setup: WP0021Setup) async throws {
        let pair = try setup.pair()
        let area = WP0021Env.area(1, name: "Bereich")
        try await pair.a.apply([.upsert(area)])
        let firstJournalA = try await WP0021Env.fullJournal(pair.a)
        _ = try await pair.b.merge(firstJournalA)
        let again = try await pair.b.merge(firstJournalA)
        #expect(again == MergeReport(applied: 0, skipped: firstJournalA.count, conflicts: 0))

        pair.advance(60)
        var renamed = area
        renamed.name = "Umbenannt"
        try await pair.a.apply([.upsert(renamed), .upsert(WP0021Env.estimate(3, minutes: 45))])
        try await pair.b.apply([.upsert(WP0021Env.earmark(2)), .upsert(WP0021Env.workSession(4))])
        _ = try await WP0021Env.exchange(pair.a, pair.b)

        let journalA = try await WP0021Env.fullJournal(pair.a)
        let journalB = try await WP0021Env.fullJournal(pair.b)
        let snapshotA = try await WP0021Snapshot.of(pair.a)
        let snapshotB = try await WP0021Snapshot.of(pair.b)

        let (intoA, intoB) = try await WP0021Env.exchange(pair.a, pair.b)
        #expect(intoA == MergeReport(applied: 0, skipped: journalB.count, conflicts: 0))
        #expect(intoB == MergeReport(applied: 0, skipped: journalA.count, conflicts: 0))
        let ownA = try await pair.a.merge(journalA)
        #expect(ownA.applied == 0)

        #expect(try await WP0021Env.fullJournal(pair.a) == journalA)
        #expect(try await WP0021Env.fullJournal(pair.b) == journalB)
        #expect(try await WP0021Snapshot.of(pair.a) == snapshotA)
        #expect(try await WP0021Snapshot.of(pair.b) == snapshotB)
        #expect(snapshotA == snapshotB)
    }

    @Test("Punkt 9: ItemRecord – lokale Kennung und lastKnown bleiben, übrige Felder folgen der Regel; ein fehlender Datensatz wird ganz übernommen", arguments: WP0021Setup.all)
    func itemRecordKeepsDeviceHints(setup: WP0021Setup) async throws {
        let pair = try setup.pair()
        let local = WP0021Env.item(1, localID: "lokal-a-1", title: "Titel auf A")
        try await pair.a.apply([.upsert(local)])
        _ = try await pair.b.merge(try await WP0021Env.fullJournal(pair.a))

        pair.advance(60)
        var onB = local
        onB.ref.localID = "lokal-b-1"
        onB.ref.externalID = "extern-synth-neu"
        onB.ref.calendarID = "kal-synth-2"
        onB.lastKnown = ItemFingerprint(
            title: "Titel auf B",
            calendarID: "kal-synth-2",
            date: WP0021Env.base.addingTimeInterval(172_800),
            isCompleted: true,
            completionDate: WP0021Env.base.addingTimeInterval(600)
        )
        onB.state = .unavailable(since: WP0021Env.base.addingTimeInterval(60))
        onB.isWorkBlock = true
        onB.isDeadline = true
        onB.parentID = WP0021Env.id(9, group: 0x17)
        onB.startedAt = WP0021Env.base.addingTimeInterval(120)
        let entryB = try #require(try await WP0021Env.applyOne(pair.b, .upsert(onB)))
        let entryA = try #require(try await WP0021Env.fullJournal(pair.a).last)
        try #require(entryB.logicalTime > entryA.logicalTime)
        let onlyB = WP0021Env.item(2, localID: "lokal-b-2", title: "Nur auf B", externalID: "extern-synth-2", isWorkBlock: true)
        try await pair.b.apply([.upsert(onlyB)])

        let report = try await pair.a.merge(try await WP0021Env.fullJournal(pair.b))

        #expect(report.applied == 2)
        var expected = onB
        expected.ref.localID = local.ref.localID
        expected.lastKnown = local.lastKnown
        #expect(try await pair.a.get(ItemRecord.self, id: local.id) == expected)
        #expect(try await pair.a.get(ItemRecord.self, id: onlyB.id) == onlyB)
    }
}
