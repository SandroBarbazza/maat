import Foundation
import Testing
import MaatCore
import MaatFakes
import MaatPersistence

/// v1/WP_0004, Punkte 1–4: Datensätze speichern, lesen, ersetzen und löschen.
@Suite("WP_0004 Datensätze", .timeLimit(.minutes(1)))
struct WP0004RecordTests {
    @Test("Punkt 1: Datensätze verschiedener Arten werden gespeichert und gleich gelesen")
    func roundTripAcrossKinds() async throws {
        let store = try SwiftDataMaatStore(storeURL: nil, clock: WP0004Env.clock())
        let areas = [WP0004Env.area("Bereich A", sortIndex: 0), WP0004Env.area("Bereich B", sortIndex: 1)]
        let item = WP0004Env.item()
        let event = WP0004Env.sessionEvent(.pause, offset: 120)
        let proposal = WP0004Env.proposal()
        let message = WP0004Env.chatMessage()
        let policy = WP0004Env.accessPolicy()

        try await store.apply([
            .upsert(areas[0]), .upsert(item), .upsert(event), .upsert(areas[1]),
            .upsert(proposal), .upsert(message), .upsert(policy),
        ])

        let storedAreas = try await store.all(Area.self)
        #expect(WP0004Env.sortedByID(storedAreas) == WP0004Env.sortedByID(areas))
        #expect(try await store.all(ItemRecord.self) == [item])
        #expect(try await store.all(SessionEvent.self) == [event])
        #expect(try await store.all(Proposal.self) == [proposal])
        #expect(try await store.all(ChatMessage.self) == [message])
        #expect(try await store.all(ModelAccessPolicy.self) == [policy])

        #expect(try await store.get(ItemRecord.self, id: item.id) == item)
        #expect(try await store.get(SessionEvent.self, id: event.id) == event)
        #expect(try await store.get(Proposal.self, id: proposal.id) == proposal)
        #expect(try await store.get(ChatMessage.self, id: message.id) == message)
        #expect(try await store.get(ModelAccessPolicy.self, id: ModelAccessPolicy.singletonID) == policy)
    }

    @Test("Punkt 2: get findet nach ID, unbekannte ID ergibt nil, eine Art ohne Datensätze ist leer")
    func getAndEmptyKinds() async throws {
        let store = try SwiftDataMaatStore(storeURL: nil, clock: WP0004Env.clock())
        let first = WP0004Env.area("Erster")
        let second = WP0004Env.area("Zweiter", sortIndex: 1)
        let setting = WP0004Env.appSetting("synth.schluessel", value: "eins")
        try await store.apply([.upsert(first), .upsert(second), .upsert(setting)])

        #expect(try await store.get(Area.self, id: second.id) == second)
        #expect(try await store.get(Area.self, id: first.id) == first)
        #expect(try await store.get(AppSetting.self, id: setting.id) == setting)
        #expect(try await store.get(Area.self, id: MaatID()) == nil)
        #expect(try await store.all(Estimate.self).isEmpty)
        #expect(try await store.all(Conversation.self).isEmpty)
    }

    @Test("Punkt 3: Erneutes Speichern derselben ID ersetzt den Datensatz ohne Doppel")
    func upsertReplaces() async throws {
        let store = try SwiftDataMaatStore(storeURL: nil, clock: WP0004Env.clock())
        let original = WP0004Env.area("Vorher", sortIndex: 1)
        var changed = original
        changed.name = "Nachher"
        changed.sortIndex = 7
        changed.archivedAt = WP0004Env.base

        try await store.apply([.upsert(original)])
        try await store.apply([.upsert(changed)])

        #expect(try await store.all(Area.self) == [changed])
        #expect(try await store.get(Area.self, id: original.id) == changed)
    }

    @Test("Punkt 3: Eindeutigkeit gilt je Art; dieselbe ID in zwei Arten ersetzt nichts")
    func sameIDInTwoKinds() async throws {
        let store = try SwiftDataMaatStore(storeURL: nil, clock: WP0004Env.clock())
        let sharedID = MaatID()
        let area = WP0004Env.area("Geteilte ID", id: sharedID)
        let setting = WP0004Env.appSetting("synth.geteilt", value: "zwei", id: sharedID)

        try await store.apply([.upsert(area)])
        try await store.apply([.upsert(setting)])

        #expect(try await store.all(Area.self) == [area])
        #expect(try await store.all(AppSetting.self) == [setting])
        #expect(try await store.get(Area.self, id: sharedID) == area)
        #expect(try await store.get(AppSetting.self, id: sharedID) == setting)
    }

    @Test("Punkt 4: Löschen entfernt den Datensatz; Löschen eines fehlenden ist ohne Wirkung und ohne Journaleintrag")
    func deleteAndDeleteMissing() async throws {
        let store = try WP0004Env.freshStore(clock: WP0004Env.clock())
        let removed = WP0004Env.area("Wird gelöscht")
        let kept = WP0004Env.area("Bleibt", sortIndex: 1)
        try await store.apply([.upsert(removed), .upsert(kept)])
        let afterInsert = try await WP0004Env.fullJournal(store)
        #expect(afterInsert.count == 2)

        try await store.apply([.delete(.area, removed.id)])
        #expect(try await store.get(Area.self, id: removed.id) == nil)
        #expect(try await store.all(Area.self) == [kept])
        let afterDelete = try await WP0004Env.fullJournal(store)
        #expect(afterDelete.count == 3)

        // Fehlende Datensätze: ein nie vorhandener und der eben gelöschte.
        try await store.apply([.delete(.area, MaatID())])
        try await store.apply([.delete(.area, removed.id)])
        try await store.apply([.delete(.estimate, kept.id)])
        #expect(try await store.all(Area.self) == [kept])
        #expect(try await WP0004Env.fullJournal(store) == afterDelete)
    }
}
