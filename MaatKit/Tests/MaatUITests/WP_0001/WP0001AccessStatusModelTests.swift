import Foundation
import Testing
import MaatCore
import MaatUI

/// Test-Double für `PlanningReading` mit festem Zugriffsstand und festem Ergebnis von `requestAccess`.
private actor WP0001ReadingDouble: PlanningReading {
    private let access: [AppleEntity: AccessState]
    private let requestResult: Result<AccessState, MaatError>
    private(set) var requested: [AppleEntity] = []

    init(access: [AppleEntity: AccessState], requestResult: Result<AccessState, MaatError>) {
        self.access = access
        self.requestResult = requestResult
    }

    func snapshot() async -> PlanningSnapshot {
        var snapshot = PlanningSnapshot.empty
        snapshot.access = access
        return snapshot
    }

    func refresh() async throws -> PlanningSnapshot { await snapshot() }

    func setWindow(_ interval: DateInterval) async throws -> PlanningSnapshot { await snapshot() }

    func updates() async -> AsyncStream<PlanningSnapshot> { AsyncStream { $0.finish() } }

    func requestAccess(_ entity: AppleEntity) async throws -> AccessState {
        requested.append(entity)
        return try requestResult.get()
    }
}

@Suite("WP_0001 C14 AccessStatusModel")
@MainActor
struct WP0001AccessStatusModelTests {
    @Test("load übernimmt den Stand aus dem Snapshot")
    func loadTakesSnapshotAccess() async {
        let reading = WP0001ReadingDouble(access: [.event: .fullAccess, .reminder: .denied],
                                          requestResult: .success(.fullAccess))
        let model = AccessStatusModel(reading: reading)
        await model.load()
        #expect(model.states[.event] == .fullAccess)
        #expect(model.states[.reminder] == .denied)
    }

    @Test("load: fehlende Angabe gilt als .notDetermined")
    func loadMissingIsNotDetermined() async {
        let reading = WP0001ReadingDouble(access: [.event: .writeOnly], requestResult: .success(.fullAccess))
        let model = AccessStatusModel(reading: reading)
        await model.load()
        #expect(model.states[.event] == .writeOnly)
        #expect((model.states[.reminder] ?? .notDetermined) == .notDetermined)

        let empty = AccessStatusModel(reading: WP0001ReadingDouble(access: [:], requestResult: .success(.fullAccess)))
        await empty.load()
        for entity in AppleEntity.allCases {
            #expect((empty.states[entity] ?? .notDetermined) == .notDetermined)
        }
    }

    @Test("request übernimmt den zurückgegebenen Stand")
    func requestTakesReturnedState() async {
        let reading = WP0001ReadingDouble(access: [:], requestResult: .success(.fullAccess))
        let model = AccessStatusModel(reading: reading)
        await model.load()
        await model.request(.reminder)
        #expect(model.states[.reminder] == .fullAccess)
        #expect(await reading.requested == [.reminder])

        let denying = WP0001ReadingDouble(access: [.event: .notDetermined], requestResult: .success(.denied))
        let second = AccessStatusModel(reading: denying)
        await second.load()
        await second.request(.event)
        #expect(second.states[.event] == .denied)
        #expect(await denying.requested == [.event])
    }

    @Test("Ein Fehler erscheint als errorMessage, ohne Abbruch")
    func requestErrorBecomesMessage() async {
        let reading = WP0001ReadingDouble(access: [.event: .notDetermined],
                                          requestResult: .failure(.saveFailed("WP0001 Fehler")))
        let model = AccessStatusModel(reading: reading)
        await model.load()
        await model.request(.event)
        let message = model.errorMessage
        #expect(message != nil)
        #expect(message?.isEmpty == false)
        #expect(await reading.requested == [.event])
    }
}
