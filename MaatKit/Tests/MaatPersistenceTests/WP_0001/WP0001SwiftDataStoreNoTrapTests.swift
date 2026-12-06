import Foundation
import Testing
import MaatCore
import MaatFakes
import MaatPersistence

/// Punkt 13 «Kein Abbruch» für `SwiftDataMaatStore(storeURL: nil, …)`: nur im Speicher, nie eine Store-Datei.
@Suite("WP_0001 Kein Abbruch: SwiftDataMaatStore im Speicher", .timeLimit(.minutes(1)))
struct WP0001SwiftDataStoreNoTrapTests {
    private static let base = Date(timeIntervalSince1970: 1_796_626_800)   // 2026-12-07 07:00 UTC

    private static var recordTypes: [any MaatRecord.Type] {
        [
            Area.self, AreaSource.self, ItemRecord.self, AreaAssignment.self, BlockTask.self, DeadlineLink.self,
            Dependency.self, Earmark.self, Estimate.self, RecurringSeries.self, CalendarSetting.self, WorkSession.self,
            SessionEvent.self, ModelAccessPolicy.self, Proposal.self, Conversation.self, ChatMessage.self,
            ProviderConfig.self, AppSetting.self,
        ]
    }

    private static func probeReads<R: MaatRecord>(_ type: R.Type, store: any MaatStore) async {
        await WP0001Probe.returns("all \(R.self)") { try await store.all(type) }
        await WP0001Probe.returns("get \(R.self)") { try await store.get(type, id: MaatID()) }
    }

    @Test("Erzeugen ohne Store-Datei und alle öffentlichen Aufrufe kehren zurück")
    func inMemoryStore() async throws {
        // «lässt sich erzeugen» (Punkt 13): mit storeURL nil muss der Initialisierer gelingen.
        let store = try SwiftDataMaatStore(storeURL: nil, clock: TestClock(Self.base))
        for type in Self.recordTypes {
            await Self.probeReads(type, store: store)
        }
        let area = Area(id: MaatID(), name: "WP0001 Bereich", colorName: nil, targetListID: nil, targetCalendarID: nil,
                        sortIndex: 0, archivedAt: nil)
        let setting = AppSetting(id: MaatID(), key: "wp0001.key", value: "wert")
        await WP0001Probe.returns("apply leer") { try await store.apply([]) }
        await WP0001Probe.returns("apply upsert") { try await store.apply([.upsert(area), .upsert(setting)]) }
        await WP0001Probe.returns("get Area") { try await store.get(Area.self, id: area.id) }
        await WP0001Probe.returns("apply delete") { try await store.apply([.delete(.area, area.id)]) }
        await WP0001Probe.returns("journal 0") { try await store.journal(after: 0) }
        await WP0001Probe.returns("journal 1") { try await store.journal(after: 1) }
        _ = await store.changes()
        _ = await store.deviceID()
    }
}
