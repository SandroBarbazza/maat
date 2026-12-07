import Foundation
import Testing
import MaatCore
import MaatFakes

/// `TimerService.updates()`: je Zustandswechsel eine Meldung, keine Sekundenmeldungen.
@Suite("WP_0009 TimerService: Aktualisierungen")
struct WP0009TimerUpdatesTests {
    private func at(_ hour: Int, _ minute: Int, _ second: Int = 0) -> Date { WP0009Time.at(hour, minute, second) }

    private struct Step: Equatable, CustomStringConvertible {
        var phase: TimerState.Phase
        var activeTask: PlanItemID?

        init(_ phase: TimerState.Phase, _ activeTask: PlanItemID?) {
            self.phase = phase
            self.activeTask = activeTask
        }

        init(_ state: TimerState) {
            self.init(state.phase, state.activeTask)
        }

        var description: String { "\(phase.rawValue)" }
    }

    /// Meldungen ohne eine allfällige erste Meldung des Leerlaufs beim Abonnieren (von WP_0009 offengelassen).
    private func changes(_ collector: WP0009Collector) async -> [Step] {
        var steps = await collector.states.map(Step.init)
        if steps.count > 1, steps.first?.phase == .idle {
            steps.removeFirst()
        }
        return steps
    }

    private func waitForLast(_ expected: Step, count: Int, in collectors: [WP0009Collector]) async -> Bool {
        await wp0009WaitUntil {
            for collector in collectors {
                let steps = await changes(collector)
                if steps.count < count || steps.last != expected {
                    return false
                }
            }
            return true
        }
    }

    @Test("Je Zustandswechsel eine Meldung an jeden Abonnenten, auch beim Aufgabenwechsel")
    func oneMessagePerStateChange() async throws {
        let world = try await WP0009World.make()
        let taskA = try await world.addTask("Synthetische Aufgabe Meldung A")
        let taskB = try await world.addTask("Synthetische Aufgabe Meldung B")
        let block = try await world.addBlock("Synthetischer Block Meldungen", start: at(9, 0), end: at(10, 0), tasks: [taskA.id, taskB.id])
        try await world.refresh()
        world.set(at(9, 0))

        let first = WP0009Collector()
        let second = WP0009Collector()
        let listeners = [
            first.listen(to: await world.timer.updates()),
            second.listen(to: await world.timer.updates()),
        ]
        defer { listeners.forEach { $0.cancel() } }
        let collectors = [first, second]

        let expected = [
            Step(.running, .record(taskA.id)),
            Step(.running, .record(taskB.id)),
            Step(.paused, nil),
            Step(.running, .record(taskB.id)),
            Step(.idle, nil),
        ]

        try await world.timer.start(.block(.record(block.id), activeTask: .record(taskA.id)), plannedMinutes: nil)
        try #require(await waitForLast(expected[0], count: 1, in: collectors), "Keine Meldung nach start")
        world.advance(minutes: 35)
        try await world.timer.switchTask(.record(taskB.id))
        try #require(await waitForLast(expected[1], count: 2, in: collectors), "Keine Meldung nach switchTask")
        world.advance(minutes: 5)
        try await world.timer.pause()
        try #require(await wp0009WaitUntil {
            for collector in collectors {
                let steps = await changes(collector)
                if steps.count < 3 || steps.last?.phase != .paused { return false }
            }
            return true
        }, "Keine Meldung nach pause")
        world.advance(minutes: 10)
        try await world.timer.resume()
        try #require(await waitForLast(expected[3], count: 4, in: collectors), "Keine Meldung nach resume")
        world.advance(minutes: 10)
        try await world.timer.stop()
        try #require(await wp0009WaitUntil {
            for collector in collectors {
                let steps = await changes(collector)
                if steps.count < 5 || steps.last?.phase != .idle { return false }
            }
            return true
        }, "Keine Meldung nach stop")

        for collector in collectors {
            let steps = await changes(collector)
            #expect(steps.map(\.phase) == expected.map(\.phase))
            #expect(steps.count == expected.count)
            if steps.count == expected.count {
                #expect(steps[0] == expected[0])
                #expect(steps[1] == expected[1])
                #expect(steps[3] == expected[3])
            }
        }
    }

    @Test("Ein Zustandsfehler erzeugt keine Meldung")
    func rejectedOperationSendsNothing() async throws {
        let world = try await WP0009World.make()
        let task = try await world.addTask("Synthetische Aufgabe Fehlermeldung")
        try await world.refresh()
        world.set(at(9, 0))

        let collector = WP0009Collector()
        let listener = collector.listen(to: await world.timer.updates())
        defer { listener.cancel() }

        try await world.timer.start(.task(.record(task.id)), plannedMinutes: nil)
        try #require(await wp0009WaitUntil { await changes(collector).last?.phase == .running }, "Keine Meldung nach start")
        world.advance(minutes: 5)
        await wp0009ExpectInvalidInput("resume ohne Pause") { try await world.timer.resume() }
        world.advance(minutes: 5)
        try await world.timer.stop()
        try #require(await wp0009WaitUntil { await changes(collector).last?.phase == .idle }, "Keine Meldung nach stop")

        #expect(await changes(collector).map(\.phase) == [.running, .idle])
    }
}
