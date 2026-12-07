import Foundation
import Testing
import MaatCore
import MaatFakes
import MaatPersistence

/// v1/WP_0021, Punkt 8: gerätegebundene Arten werden nie übernommen, beide Speicher.
@Suite("WP_0021 Gerätegebundene Arten", .timeLimit(.minutes(1)))
struct WP0021DeviceLocalMergeTests {
    @Test("Punkt 8: Eine fremde, weiter gefasste Freigabe und andere gerätegebundene Daten werden nie übernommen", arguments: WP0021Setup.all)
    func deviceLocalKindsAreNeverAdopted(setup: WP0021Setup) async throws {
        let pair = try setup.pair()
        let deviceA = await pair.a.deviceID()
        let deviceB = await pair.b.deviceID()
        let narrow = WP0021Env.narrowPolicy()
        try await pair.a.apply([.upsert(narrow)])

        // B fasst die Freigabe mehrfach weiter (höhere logische Zeit) und legt übrige gerätegebundene Daten an.
        try await pair.b.apply([.upsert(WP0021Env.widePolicy(0))])
        try await pair.b.apply([.upsert(WP0021Env.widePolicy(1))])
        let wide = WP0021Env.widePolicy(2)
        try await pair.b.apply([.upsert(wide)])
        try await pair.b.apply([
            .upsert(WP0021Env.proposal(1)),
            .upsert(WP0021Env.providerConfig(1)),
            .upsert(WP0021Env.appSetting(1, value: "fremd")),
            .upsert(WP0021Env.conversation(1)),
            .upsert(WP0021Env.chatMessage(1)),
        ])
        let journalA = try await WP0021Env.fullJournal(pair.a)
        let journalB = try await WP0021Env.fullJournal(pair.b)
        try #require(journalB.count == 8)
        try #require(journalB.contains { $0.kind == .accessPolicy && $0.logicalTime > journalA[0].logicalTime })

        let intoA = try await pair.a.merge(journalB)
        #expect(intoA.applied == 0)
        #expect(intoA.skipped == 8)
        #expect(try await pair.a.get(ModelAccessPolicy.self, id: ModelAccessPolicy.singletonID) == narrow)
        #expect(try await pair.a.all(Proposal.self).isEmpty)
        #expect(try await pair.a.all(ProviderConfig.self).isEmpty)
        #expect(try await pair.a.all(AppSetting.self).isEmpty)
        #expect(try await pair.a.all(Conversation.self).isEmpty)
        #expect(try await pair.a.all(ChatMessage.self).isEmpty)
        #expect(try await WP0021Env.fullJournal(pair.a) == journalA)
        #expect(try await WP0021Env.fullJournal(pair.a).allSatisfy { $0.deviceID != deviceB })

        // Auch eine fremde Löschung der Freigabe wirkt nicht.
        try await pair.b.apply([.delete(.accessPolicy, ModelAccessPolicy.singletonID)])
        let intoAAgain = try await pair.a.merge(try await WP0021Env.fullJournal(pair.b))
        #expect(intoAAgain.applied == 0)
        #expect(intoAAgain.skipped == 9)
        #expect(try await pair.a.get(ModelAccessPolicy.self, id: ModelAccessPolicy.singletonID) == narrow)
        #expect(try await WP0021Env.fullJournal(pair.a) == journalA)

        // Umgekehrt übernimmt B die Freigabe von A nicht.
        let intoB = try await pair.b.merge(journalA)
        #expect(intoB.applied == 0)
        #expect(intoB.skipped == 1)
        #expect(try await pair.b.get(ModelAccessPolicy.self, id: ModelAccessPolicy.singletonID) == nil)
        #expect(try await WP0021Env.fullJournal(pair.b).allSatisfy { $0.deviceID != deviceA })

        // Ein Speicher ohne eigene Freigabe erhält keine.
        let (fresh, _) = try setup.single()
        let intoFresh = try await fresh.merge(journalB)
        #expect(intoFresh.applied == 0)
        #expect(try await fresh.all(ModelAccessPolicy.self).isEmpty)
        #expect(try await WP0021Env.fullJournal(fresh).isEmpty)
    }
}
