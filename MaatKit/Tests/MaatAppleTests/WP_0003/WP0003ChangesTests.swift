import Foundation
import Testing
import MaatCore
import MaatApple

/// v1/WP_0003, Verhalten 18: jede Meldung der Brücke geht an jeden Abonnenten.
/// Ablauf ohne Wettlauf: erst abonnieren, dann melden, dann die erwartete Anzahl abwarten.
@Suite("WP_0003 Änderungsmeldungen", .timeLimit(.minutes(1)))
struct WP0003ChangesTests {
    /// Liest genau `count` Elemente oder weniger, falls der Strom vorher endet.
    private static func collect(_ stream: AsyncStream<Void>, count: Int) async -> Int {
        var received = 0
        for await _ in stream {
            received += 1
            if received == count {
                break
            }
        }
        return received
    }

    /// Wartet, bis der Adapter den Meldestrom der Brücke bezogen hat (höchstens etwa 5 s).
    private static func waitForBridgeSubscription(_ bridge: WP0003Bridge) async -> Bool {
        for _ in 0..<500 {
            if bridge.notificationSubscriberCount > 0 {
                return true
            }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return bridge.notificationSubscriberCount > 0
    }

    @Test("changes(): zwei Abonnenten erhalten jede Meldung")
    func twoSubscribersReceiveEveryNotification() async {
        let bridge = WP0003World.bridge()
        let adapter = WP0003World.adapter(bridge)

        let first = await adapter.changes()
        let second = await adapter.changes()
        guard await Self.waitForBridgeSubscription(bridge) else {
            Issue.record("Der Adapter bezieht keinen Meldestrom der Brücke")
            return
        }

        bridge.emitChange()
        bridge.emitChange()

        async let firstCount = Self.collect(first, count: 2)
        async let secondCount = Self.collect(second, count: 2)
        #expect(await firstCount == 2)
        #expect(await secondCount == 2)
    }
}
