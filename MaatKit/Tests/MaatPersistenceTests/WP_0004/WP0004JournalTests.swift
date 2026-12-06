import Foundation
import Testing
import MaatCore
import MaatFakes
import MaatPersistence

/// v1/WP_0004, Punkte 5–7 und die Atomarität von `apply` (Umfang, Punkt 2).
@Suite("WP_0004 Änderungsjournal", .timeLimit(.minutes(1)))
struct WP0004JournalTests {
    @Test("Punkt 5: apply mit mehreren Arten schreibt je Änderung einen fortlaufenden Journaleintrag")
    func applyWritesOneEntryPerChange() async throws {
        let clock = WP0004Env.clock()
        let store = try WP0004Env.freshStore(clock: clock)
        let seed = WP0004Env.area("Vorhanden")
        try await store.apply([.upsert(seed)])
        let before = try await WP0004Env.fullJournal(store)
        try #require(before.count == 1)
        #expect(before[0].changedAt == WP0004Env.base)

        clock.advance(90)
        let changedAt = clock.now()
        let area = WP0004Env.area("Neu", sortIndex: 2)
        let setting = WP0004Env.appSetting("synth.modus", value: "fokus")
        let event = WP0004Env.sessionEvent(.start)
        try await store.apply([.upsert(area), .upsert(setting), .upsert(event), .delete(.area, seed.id)])

        #expect(try await store.get(Area.self, id: area.id) == area)
        #expect(try await store.get(AppSetting.self, id: setting.id) == setting)
        #expect(try await store.get(SessionEvent.self, id: event.id) == event)
        #expect(try await store.get(Area.self, id: seed.id) == nil)

        let journal = try await WP0004Env.fullJournal(store)
        try #require(journal.count == 5)
        #expect(Array(journal.prefix(1)) == before)
        let added = Array(journal.dropFirst())
        #expect(added.map(\.kind) == [.area, .appSetting, .sessionEvent, .area])
        #expect(added.map(\.recordID) == [area.id, setting.id, event.id, seed.id])
        #expect(added.map(\.isDelete) == [false, false, false, true])
        #expect(added.allSatisfy { $0.changedAt == changedAt })

        #expect(journal.allSatisfy { $0.sequence >= 0 })
        WP0004Env.expectGapless(journal)
        WP0004Env.expectStrictlyIncreasingLogicalTime(journal)

        let deviceID = await store.deviceID()
        #expect(!deviceID.isEmpty)
        #expect(UUID(uuidString: deviceID) != nil)
        #expect(journal.allSatisfy { $0.deviceID == deviceID })
        #expect(await store.deviceID() == deviceID)
    }

    @Test("Punkt 6: Die Nutzlast eines Upserts dekodiert zum gespeicherten Datensatz; Löscheinträge haben keine")
    func payloads() async throws {
        let store = try WP0004Env.freshStore(clock: WP0004Env.clock())
        let area = WP0004Env.area("Nutzlast")
        var renamed = area
        renamed.name = "Nutzlast neu"
        let message = WP0004Env.chatMessage()
        try await store.apply([.upsert(area), .upsert(message)])
        try await store.apply([.upsert(renamed)])
        try await store.apply([.delete(.chatMessage, message.id)])

        let journal = try await WP0004Env.fullJournal(store)
        try #require(journal.count == 4)
        let decoder = JSONDecoder()

        #expect(journal[0].isDelete == false)
        #expect(try decoder.decode(Area.self, from: try #require(journal[0].payload)) == area)
        #expect(journal[1].isDelete == false)
        #expect(try decoder.decode(ChatMessage.self, from: try #require(journal[1].payload)) == message)
        #expect(journal[2].isDelete == false)
        #expect(try decoder.decode(Area.self, from: try #require(journal[2].payload)) == renamed)
        #expect(journal[3].isDelete == true)
        #expect(journal[3].kind == .chatMessage)
        #expect(journal[3].recordID == message.id)
        #expect(journal[3].payload == nil)
    }

    @Test("Punkt 7: journal(after:) liefert nur spätere Einträge in aufsteigender Folge")
    func journalAfter() async throws {
        let store = try WP0004Env.freshStore(clock: WP0004Env.clock())
        try await store.apply([.upsert(WP0004Env.area("Eins"))])
        try await store.apply([.upsert(WP0004Env.area("Zwei")), .upsert(WP0004Env.estimate(minutes: 45))])
        try await store.apply([.upsert(WP0004Env.appSetting("synth.drei", value: "3"))])

        let journal = try await WP0004Env.fullJournal(store)
        try #require(journal.count == 4)
        let sequences = journal.map(\.sequence)
        #expect(sequences == sequences.sorted())
        #expect(Set(sequences).count == sequences.count)

        #expect(try await store.journal(after: journal[0].sequence) == Array(journal[1...]))
        #expect(try await store.journal(after: journal[1].sequence) == Array(journal[2...]))
        #expect(try await store.journal(after: journal[2].sequence) == [journal[3]])
        #expect(try await store.journal(after: journal[3].sequence).isEmpty)
        #expect(try await store.journal(after: journal[3].sequence + 100).isEmpty)
    }

    @Test("Umfang 2: Scheitert apply, bleibt nichts zurück; die Folgenummern bleiben lückenlos")
    func failedApplyLeavesNothing() async throws {
        let store = try WP0004Env.freshStore(clock: WP0004Env.clock())
        let seed = WP0004Env.area("Vorhanden")
        try await store.apply([.upsert(seed)])
        let before = try await WP0004Env.fullJournal(store)
        try #require(before.count == 1)
        let stream = await store.changes()
        var iterator = stream.makeAsyncIterator()

        let good = WP0004Env.area("Nicht übernommen", sortIndex: 1)
        var replaced = seed
        replaced.name = "Nicht ersetzt"
        let bad = WP0004Env.unencodableChatMessage()
        await #expect(throws: (any Error).self) {
            try await store.apply([.upsert(good), .upsert(replaced), .upsert(bad)])
        }

        #expect(try await store.get(Area.self, id: good.id) == nil)
        #expect(try await store.all(Area.self) == [seed])
        #expect(try await store.all(ChatMessage.self).isEmpty)
        #expect(try await WP0004Env.fullJournal(store) == before)

        let next = WP0004Env.appSetting("synth.danach", value: "ok")
        try await store.apply([.upsert(next)])
        let journal = try await WP0004Env.fullJournal(store)
        try #require(journal.count == 2)
        #expect(journal[1].recordID == next.id)
        WP0004Env.expectGapless(journal)
        WP0004Env.expectStrictlyIncreasingLogicalTime(journal)

        // Nur das erfolgreiche apply meldet eine Änderung.
        let firstNotification = await iterator.next()
        #expect(firstNotification == Set<RecordKind>([.appSetting]))
    }
}
