import Foundation
import Testing
import MaatCore
import MaatFakes

/// `startedAt` und Kanban (L14, S12): Timerstart beginnt eine Aufgabe; nichts erledigt sie von selbst.
@Suite("WP_0009 TimerService: Kanban und startedAt")
struct WP0009TimerKanbanTests {
    private func at(_ hour: Int, _ minute: Int, _ second: Int = 0) -> Date { WP0009Time.at(hour, minute, second) }

    @Test("Erster Timerstart setzt startedAt und führt die Aufgabe nach «In Arbeit»; Pause und Stopp ändern das nicht")
    func firstStartSetsStartedAt() async throws {
        let world = try await WP0009World.make()
        let task = try await world.addTask("Synthetische Aufgabe Kanban")
        let initial = try await world.refresh()
        #expect(initial.items.first { $0.id == .record(task.id) }?.kanban == .open)
        world.set(at(9, 0))

        try await world.timer.start(.task(.record(task.id)), plannedMinutes: nil)
        #expect(try await world.record(task.id)?.startedAt == at(9, 0))
        let afterStart = try await world.refresh()
        #expect(afterStart.items.first { $0.id == .record(task.id) }?.kanban == .inProgress)

        world.advance(minutes: 10)
        try await world.timer.pause()
        world.advance(minutes: 10)
        try await world.timer.resume()
        world.advance(minutes: 10)
        try await world.timer.stop()
        #expect(try await world.record(task.id)?.startedAt == at(9, 0))
        let afterStop = try await world.refresh()
        #expect(afterStop.items.first { $0.id == .record(task.id) }?.kanban == .inProgress)

        world.set(at(14, 0))
        try await world.timer.start(.task(.record(task.id)), plannedMinutes: nil)
        try await world.timer.stop()
        #expect(try await world.record(task.id)?.startedAt == at(9, 0))
    }

    @Test("Ein schon gesetztes startedAt bleibt unverändert")
    func existingStartedAtKept() async throws {
        let world = try await WP0009World.make()
        let earlier = WP0009Time.at(16, 0, day: 7)
        let task = try await world.addTask("Synthetische Aufgabe begonnen", startedAt: earlier)
        try await world.refresh()
        world.set(at(9, 0))

        try await world.timer.start(.task(.record(task.id)), plannedMinutes: nil)
        world.advance(minutes: 5)
        try await world.timer.stop()
        #expect(try await world.record(task.id)?.startedAt == earlier)
    }

    @Test("Blockstart mit aktiver Aufgabe und Wechsel setzen startedAt der jeweiligen Aufgabe")
    func blockStartAndSwitchSetStartedAt() async throws {
        let world = try await WP0009World.make()
        let taskA = try await world.addTask("Synthetische Aufgabe Erste")
        let taskB = try await world.addTask("Synthetische Aufgabe Zweite")
        let taskC = try await world.addTask("Synthetische Aufgabe Unberührt")
        let block = try await world.addBlock(
            "Synthetischer Block Kanban", start: at(9, 0), end: at(10, 0), tasks: [taskA.id, taskB.id, taskC.id]
        )
        try await world.refresh()
        world.set(at(9, 0))

        try await world.timer.start(.block(.record(block.id), activeTask: .record(taskA.id)), plannedMinutes: nil)
        #expect(try await world.record(taskA.id)?.startedAt == at(9, 0))
        #expect(try await world.record(taskB.id)?.startedAt == nil)
        world.advance(minutes: 20)
        try await world.timer.switchTask(.record(taskB.id))
        #expect(try await world.record(taskB.id)?.startedAt == at(9, 20))
        #expect(try await world.record(taskA.id)?.startedAt == at(9, 0))
        world.advance(minutes: 5)
        try await world.timer.switchTask(nil)
        try await world.timer.stop()
        #expect(try await world.record(taskC.id)?.startedAt == nil)

        let snapshot = try await world.refresh()
        #expect(snapshot.items.first { $0.id == .record(taskA.id) }?.kanban == .inProgress)
        #expect(snapshot.items.first { $0.id == .record(taskB.id) }?.kanban == .inProgress)
        #expect(snapshot.items.first { $0.id == .record(taskC.id) }?.kanban == .open)
    }

    @Test("Blockende und abgelaufene geplante Zeit erledigen die Aufgabe nicht")
    func overrunCompletesNothing() async throws {
        let world = try await WP0009World.make()
        let task = try await world.addTask("Synthetische Aufgabe Überzug")
        let block = try await world.addBlock("Synthetischer Block Überzug", start: at(9, 0), end: at(9, 30), tasks: [task.id])
        try await world.refresh()
        world.set(at(9, 0))

        try await world.timer.start(.block(.record(block.id), activeTask: .record(task.id)), plannedMinutes: 20)
        world.set(at(10, 15))
        let state = await world.timer.state()
        #expect(state.phase == .running)
        #expect(state.isOverrun == true)
        try await world.timer.stop()

        let reminder = await world.apple.storedReminders().first { $0.key.localID == task.key.localID }
        #expect(reminder != nil)
        #expect(reminder?.isCompleted == false)
        #expect(await world.apple.writeCount() == 0)
        let snapshot = try await world.refresh()
        let item = snapshot.items.first { $0.id == .record(task.id) }
        #expect(item?.kanban == .inProgress)
        #expect(item?.reminder?.isCompleted == false)
    }
}
