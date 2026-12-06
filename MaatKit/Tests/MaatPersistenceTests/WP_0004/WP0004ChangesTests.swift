import Foundation
import Testing
import MaatCore
import MaatFakes
import MaatPersistence

/// v1/WP_0004, Punkte 10 und 13: Änderungsmeldungen und leeres `apply`.
/// Ablauf ohne Zeitrennen: zuerst abonnieren, dann auslösen, dann die erwartete Meldung abwarten.
@Suite("WP_0004 Änderungsmeldungen", .timeLimit(.minutes(1)))
struct WP0004ChangesTests {
    @Test("Punkt 10: Zwei Abonnenten erhalten nach jedem apply die betroffenen Arten")
    func twoSubscribersReceiveAffectedKinds() async throws {
        let store = try WP0004Env.freshStore(clock: WP0004Env.clock())
        let streamA = await store.changes()
        let streamB = await store.changes()
        var iteratorA = streamA.makeAsyncIterator()
        var iteratorB = streamB.makeAsyncIterator()

        let area = WP0004Env.area("Gemeldet")
        let setting = WP0004Env.appSetting("synth.meldung", value: "eins")
        try await store.apply([.upsert(area), .upsert(setting)])
        let firstA = await iteratorA.next()
        let firstB = await iteratorB.next()
        #expect(firstA == Set<RecordKind>([.area, .appSetting]))
        #expect(firstB == Set<RecordKind>([.area, .appSetting]))

        try await store.apply([.delete(.area, area.id)])
        let secondA = await iteratorA.next()
        let secondB = await iteratorB.next()
        #expect(secondA == Set<RecordKind>([.area]))
        #expect(secondB == Set<RecordKind>([.area]))

        try await store.apply([.upsert(WP0004Env.sessionEvent(.start)), .upsert(WP0004Env.sessionEvent(.stop, offset: 60))])
        let thirdA = await iteratorA.next()
        let thirdB = await iteratorB.next()
        #expect(thirdA == Set<RecordKind>([.sessionEvent]))
        #expect(thirdB == Set<RecordKind>([.sessionEvent]))
    }

    @Test("Punkt 10: Mehrere apply hintereinander ergeben je eine Meldung in derselben Reihenfolge")
    func notificationsInOrder() async throws {
        let store = try WP0004Env.freshStore(clock: WP0004Env.clock())
        let stream = await store.changes()
        var iterator = stream.makeAsyncIterator()

        try await store.apply([.upsert(WP0004Env.estimate(minutes: 30))])
        let first = await iterator.next()
        #expect(first == Set<RecordKind>([.estimate]))
        try await store.apply([.upsert(WP0004Env.proposal())])
        let second = await iterator.next()
        #expect(second == Set<RecordKind>([.proposal]))
    }

    @Test("Punkt 13: Ein leerer apply ändert nichts und meldet nichts")
    func emptyApplyIsSilent() async throws {
        let store = try WP0004Env.freshStore(clock: WP0004Env.clock())
        let area = WP0004Env.area("Unverändert")
        try await store.apply([.upsert(area)])
        let before = try await WP0004Env.fullJournal(store)
        let stream = await store.changes()
        var iterator = stream.makeAsyncIterator()

        try await store.apply([])
        #expect(try await WP0004Env.fullJournal(store) == before)
        #expect(try await store.all(Area.self) == [area])

        // Die nächste Meldung stammt vom folgenden, nicht leeren apply.
        let setting = WP0004Env.appSetting("synth.nach.leer", value: "zwei")
        try await store.apply([.upsert(setting)])
        let next = await iterator.next()
        #expect(next == Set<RecordKind>([.appSetting]))
        let journal = try await WP0004Env.fullJournal(store)
        #expect(journal.count == before.count + 1)
        WP0004Env.expectGapless(journal)
    }
}
