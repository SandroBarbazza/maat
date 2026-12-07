import Foundation
import Testing
import MaatCore
import MaatFakes

/// v1/WP_0008 — Aufwand: `EstimateMath` (rein), `setEstimate`, `setRemaining` ohne gebuchte Zeit
/// (mit gebuchter Zeit belegt WP_0020, weil `TimeLedger` parallel in WP_0009 entsteht).
@Suite("WP_0008 Aufwand")
struct WP0008EstimateTests {
    // MARK: Fall 21 — EstimateMath

    @Test("EstimateMath.total: 35 gebuchte Minuten plus Rest 60 ergibt 95")
    func totalFromBookedAndRemaining() {
        #expect(EstimateMath.total(bookedSeconds: 2_100, remainingMinutes: 60) == 95)
    }

    @Test("EstimateMath.total rundet gebuchte Minuten ab")
    func totalFloorsBookedMinutes() {
        #expect(EstimateMath.total(bookedSeconds: 2_159, remainingMinutes: 0) == 35)
        #expect(EstimateMath.total(bookedSeconds: 59, remainingMinutes: 10) == 10)
        #expect(EstimateMath.total(bookedSeconds: 0, remainingMinutes: 0) == 0)
        #expect(EstimateMath.total(bookedSeconds: 0, remainingMinutes: 60) == 60)
    }

    @Test("EstimateMath.remaining: 60 geschätzt, 35 gebucht ergibt 25; bei Überschreitung 0, nie negativ")
    func remainingFromEstimateAndBooked() {
        #expect(EstimateMath.remaining(totalMinutes: 60, bookedSeconds: 2_100) == 25)
        #expect(EstimateMath.remaining(totalMinutes: 60, bookedSeconds: 0) == 60)
        #expect(EstimateMath.remaining(totalMinutes: 60, bookedSeconds: 3_600) == 0)
        #expect(EstimateMath.remaining(totalMinutes: 60, bookedSeconds: 4_000) == 0)
        #expect(EstimateMath.remaining(totalMinutes: 0, bookedSeconds: 7_200) == 0)
    }

    // MARK: setEstimate, setRemaining

    @Test("setEstimate speichert, ersetzt ohne Doppel und entfernt mit nil")
    func setEstimateStoresReplacesRemoves() async throws {
        let world = await WP0008World.make()
        let seeded = await world.seedReminder("WP8 Essay schreiben")
        try await world.refresh()

        try await world.ops.setEstimate(.apple(seeded.key), totalMinutes: 60)
        var snapshot = try await world.refresh()
        let id = try #require(WP0008World.item(titled: "WP8 Essay schreiben", in: snapshot)?.id)
        let recordID = try #require(id.wp0008RecordID)
        #expect(WP0008World.item(id, in: snapshot)?.estimateMinutes == 60)
        var estimates = try await world.store.all(Estimate.self)
        #expect(estimates.count == 1)
        #expect(estimates.first?.itemID == recordID)
        #expect(estimates.first?.totalMinutes == 60)

        try await world.ops.setEstimate(id, totalMinutes: 90)
        estimates = try await world.store.all(Estimate.self)
        #expect(estimates.count == 1)
        #expect(estimates.first?.totalMinutes == 90)

        try await world.ops.setEstimate(id, totalMinutes: nil)
        #expect(try await world.store.all(Estimate.self).isEmpty)
        snapshot = try await world.refresh()
        #expect(WP0008World.item(id, in: snapshot)?.estimateMinutes == nil)
        #expect(await world.apple.writeCount() == 0)
    }

    @Test("setRemaining(60) ohne gebuchte Zeit ergibt eine Schätzung von 60")
    func setRemainingWithoutBookedTime() async throws {
        let world = await WP0008World.make()
        let seeded = await world.seedReminder("WP8 Vortrag vorbereiten")
        try await world.refresh()

        try await world.ops.setRemaining(.apple(seeded.key), minutes: 60)

        let snapshot = try await world.refresh()
        let item = try #require(WP0008World.item(titled: "WP8 Vortrag vorbereiten", in: snapshot))
        #expect(item.estimateMinutes == 60)
        let estimates = try await world.store.all(Estimate.self)
        #expect(estimates.count == 1)
        #expect(estimates.first?.totalMinutes == 60)
        #expect(await world.apple.writeCount() == 0)
    }
}
