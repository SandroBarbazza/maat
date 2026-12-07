import Foundation
import Testing
import MaatCore
import MaatFakes

/// Blocksitzungen: Blockende im Zustand, Überziehen und Verlängern über die Umplanung (C8, C9, L16).
@Suite("WP_0009 TimerService: Block, Überziehen und Verlängern")
struct WP0009TimerBlockTests {
    private func at(_ hour: Int, _ minute: Int, _ second: Int = 0) -> Date { WP0009Time.at(hour, minute, second) }

    private func storedEvent(_ world: WP0009World, title: String) async -> MaatCore.AppleEvent? {
        await world.apple.storedEvents().first { $0.title == title }
    }

    @Test("Blockende im Zustand kommt aus dem Termin des Blocks")
    func blockEndFromSnapshot() async throws {
        let world = try await WP0009World.make()
        let block = try await world.addBlock("Synthetischer Block Ende", start: at(9, 0), end: at(10, 30))
        try await world.refresh()
        world.set(at(9, 5))

        try await world.timer.start(.block(.record(block.id), activeTask: nil), plannedMinutes: nil)
        let state = await world.timer.state()
        #expect(state.phase == .running)
        #expect(state.block == .record(block.id))
        #expect(state.blockEnd == at(10, 30))
        #expect(try await world.sessions().first?.blockItemID == block.id)
    }

    @Test("isOverrun bei Erreichen des Blockendes, vorher nicht")
    func overrunAtBlockEnd() async throws {
        let world = try await WP0009World.make()
        let block = try await world.addBlock("Synthetischer Block Überziehen", start: at(9, 0), end: at(10, 0))
        try await world.refresh()
        world.set(at(9, 0))

        try await world.timer.start(.block(.record(block.id), activeTask: nil), plannedMinutes: nil)
        world.set(at(9, 59, 59))
        #expect(await world.timer.state().isOverrun == false)
        world.set(at(10, 0))
        let reached = await world.timer.state()
        #expect(reached.isOverrun == true)
        #expect(reached.phase == .running)
    }

    @Test("isOverrun bei Erreichen der geplanten Minuten, vorher nicht; Pausen zählen nicht")
    func overrunAtPlannedMinutes() async throws {
        let world = try await WP0009World.make()
        let task = try await world.addTask("Synthetische Aufgabe Pomodoro Überziehen")
        try await world.refresh()
        world.set(at(9, 0))

        try await world.timer.start(.task(.record(task.id)), plannedMinutes: 25)
        world.set(at(9, 10))
        try await world.timer.pause()
        world.set(at(9, 20))
        try await world.timer.resume()
        world.set(at(9, 34, 59))
        let early = await world.timer.state()
        #expect(early.workedSeconds == 1499)
        #expect(early.isOverrun == false)
        world.set(at(9, 35))
        #expect(await world.timer.state().isOverrun == true)
    }

    @Test("Verlängern ohne Betroffene: Termin endet später, genau ein Schreibvorgang")
    func extendWithoutConflicts() async throws {
        let world = try await WP0009World.make()
        let block = try await world.addBlock("Synthetischer Block Verlängern", start: at(9, 0), end: at(10, 0))
        try await world.refresh()
        world.set(at(9, 0))
        try await world.timer.start(.block(.record(block.id), activeTask: nil), plannedMinutes: nil)
        world.set(at(9, 55))

        let outcome = try await world.timer.extendBlock(until: at(10, 20))
        #expect(outcome == .extended(until: at(10, 20)))
        #expect(await world.apple.writeCount() == 1)
        let event = await storedEvent(world, title: "Synthetischer Block Verlängern")
        #expect(event?.start == at(9, 0))
        #expect(event?.end == at(10, 20))

        try await world.refresh()
        let state = await world.timer.state()
        #expect(state.phase == .running)
        #expect(state.blockEnd == at(10, 20))
    }

    @Test("Verlängern in einen folgenden Block: nichts geändert, Plan nennt den Betroffenen")
    func extendIntoFollowingBlock() async throws {
        let world = try await WP0009World.make()
        let block = try await world.addBlock("Synthetischer Block Vorher", start: at(9, 0), end: at(10, 0))
        await world.addPlainEvent("Synthetischer Folgeblock", calendar: WP0009World.workCalendar, start: at(10, 0), end: at(11, 0))
        try await world.refresh()
        world.set(at(9, 0))
        try await world.timer.start(.block(.record(block.id), activeTask: nil), plannedMinutes: nil)
        world.set(at(9, 55))

        let outcome = try await world.timer.extendBlock(until: at(10, 20))
        guard case .needsReschedule(let plan) = outcome else {
            Issue.record("Erwartet needsReschedule, erhalten \(outcome)")
            return
        }
        #expect(plan.request.moves == [BlockMove(item: .record(block.id), newStart: at(9, 0), newEnd: at(10, 20))])
        #expect(plan.changes.contains { $0.title == "Synthetischer Folgeblock" })
        #expect(await world.apple.writeCount() == 0)
        #expect(await storedEvent(world, title: "Synthetischer Block Vorher")?.end == at(10, 0))
        #expect(await storedEvent(world, title: "Synthetischer Folgeblock")?.start == at(10, 0))
    }

    @Test("Verlängern in einen festen Termin: nichts geändert, Plan nennt den Konflikt")
    func extendIntoFixedEvent() async throws {
        let world = try await WP0009World.make()
        let block = try await world.addBlock("Synthetischer Block vor Vorlesung", start: at(9, 0), end: at(10, 0))
        await world.addPlainEvent("Synthetische Vorlesung", calendar: WP0009World.lectureCalendar, start: at(10, 15), end: at(12, 0))
        try await world.refresh()
        world.set(at(9, 0))
        try await world.timer.start(.block(.record(block.id), activeTask: nil), plannedMinutes: nil)
        world.set(at(9, 55))

        let outcome = try await world.timer.extendBlock(until: at(10, 30))
        guard case .needsReschedule(let plan) = outcome else {
            Issue.record("Erwartet needsReschedule, erhalten \(outcome)")
            return
        }
        #expect(plan.request.moves == [BlockMove(item: .record(block.id), newStart: at(9, 0), newEnd: at(10, 30))])
        #expect(plan.conflicts.contains { conflict in
            if case .overlap(let title, _, let isFixed) = conflict {
                return title == "Synthetische Vorlesung" && isFixed
            }
            return false
        })
        #expect(await world.apple.writeCount() == 0)
        #expect(await storedEvent(world, title: "Synthetischer Block vor Vorlesung")?.end == at(10, 0))
        #expect(await storedEvent(world, title: "Synthetische Vorlesung")?.start == at(10, 15))
    }

    @Test("Verlängern ohne laufenden Block wirft invalidInput und schreibt nichts")
    func extendWithoutRunningBlock() async throws {
        let world = try await WP0009World.make()
        let task = try await world.addTask("Synthetische Aufgabe ohne Block")
        _ = try await world.addBlock("Synthetischer Block unbenutzt", start: at(9, 0), end: at(10, 0))
        try await world.refresh()
        world.set(at(9, 0))

        await wp0009ExpectInvalidInput("extendBlock im Leerlauf") {
            _ = try await world.timer.extendBlock(until: at(10, 30))
        }
        try await world.timer.start(.task(.record(task.id)), plannedMinutes: nil)
        world.advance(minutes: 10)
        await wp0009ExpectInvalidInput("extendBlock bei Aufgabensitzung") {
            _ = try await world.timer.extendBlock(until: at(10, 30))
        }
        #expect(await world.apple.writeCount() == 0)
        #expect(await storedEvent(world, title: "Synthetischer Block unbenutzt")?.end == at(10, 0))
    }
}
