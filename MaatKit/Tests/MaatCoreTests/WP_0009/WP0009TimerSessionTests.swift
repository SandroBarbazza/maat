import Foundation
import Testing
import MaatCore
import MaatFakes

/// `TimerService`: Sitzungen, Ereignisse, Zustandsfehler und Neustart (C8, L16, S16).
@Suite("WP_0009 TimerService: Sitzungen")
struct WP0009TimerSessionTests {
    private func at(_ hour: Int, _ minute: Int, _ second: Int = 0) -> Date { WP0009Time.at(hour, minute, second) }

    @Test("Spontane Sitzung auf einer Aufgabe zählt zur Aufgabe, ohne Kalendereintrag (P9)")
    func spontaneousSession() async throws {
        let world = try await WP0009World.make()
        let task = try await world.addTask("Synthetische Aufgabe Zugfahrt")
        try await world.refresh()
        world.set(at(9, 0))

        try await world.timer.start(.task(.record(task.id)), plannedMinutes: nil)
        world.advance(minutes: 35)
        try await world.timer.stop()

        let report = try await world.report()
        #expect(report.perTask[task.id] == 2100)
        #expect(await world.apple.writeCount() == 0)
        #expect(await world.apple.storedEvents().isEmpty)
        let sessions = try await world.sessions()
        #expect(sessions.count == 1)
        #expect(sessions.first?.blockItemID == nil)
    }

    @Test("Block mit Checkliste: 35 Minuten A, Wechsel, 15 Minuten B (P9)")
    func blockWithChecklist() async throws {
        let world = try await WP0009World.make()
        let taskA = try await world.addTask("Synthetische Aufgabe SQL")
        let taskB = try await world.addTask("Synthetische Aufgabe Bericht")
        let block = try await world.addBlock("Synthetischer Lernblock", start: at(9, 0), end: at(10, 0), tasks: [taskA.id, taskB.id])
        try await world.refresh()
        world.set(at(9, 0))

        try await world.timer.start(.block(.record(block.id), activeTask: .record(taskA.id)), plannedMinutes: nil)
        let started = await world.timer.state()
        world.advance(minutes: 35)
        try await world.timer.switchTask(.record(taskB.id))
        let switched = await world.timer.state()
        #expect(switched.phase == .running)
        #expect(switched.sessionID != nil)
        #expect(switched.sessionID == started.sessionID)
        #expect(switched.activeTask == .record(taskB.id))
        #expect(switched.block == .record(block.id))
        world.advance(minutes: 15)
        try await world.timer.stop()

        let report = try await world.report()
        #expect(report.perTask[taskA.id] == 2100)
        #expect(report.perTask[taskB.id] == 900)
        #expect(report.perBlock[block.id] == BlockTime(totalSeconds: 3000, unassignedSeconds: 0))
        let sessions = try await world.sessions()
        #expect(sessions.count == 1)
        #expect(sessions.first?.blockItemID == block.id)
        #expect(await world.apple.writeCount() == 0)
    }

    @Test("Zehn Minuten Pause zählen nicht; danach läuft dieselbe Aufgabe weiter")
    func pauseDoesNotCount() async throws {
        let world = try await WP0009World.make()
        let task = try await world.addTask("Synthetische Aufgabe Lesen")
        try await world.refresh()
        world.set(at(9, 0))

        try await world.timer.start(.task(.record(task.id)), plannedMinutes: nil)
        world.advance(minutes: 20)
        try await world.timer.pause()
        let paused = await world.timer.state()
        #expect(paused.phase == .paused)
        #expect(paused.workedSeconds == 1200)
        world.advance(minutes: 10)
        try await world.timer.resume()
        let resumed = await world.timer.state()
        #expect(resumed.phase == .running)
        #expect(resumed.activeTask == .record(task.id))
        #expect(resumed.sessionID == paused.sessionID)
        world.advance(minutes: 15)
        try await world.timer.stop()

        #expect(try await world.report().perTask[task.id] == 2100)
    }

    @Test("Zeit im Block ohne ausgewählte Aufgabe ist der Anteil ohne Aufgabe")
    func blockTimeWithoutTask() async throws {
        let world = try await WP0009World.make()
        let task = try await world.addTask("Synthetische Aufgabe Skript")
        let block = try await world.addBlock("Synthetischer Block", start: at(9, 0), end: at(10, 0), tasks: [task.id])
        try await world.refresh()
        world.set(at(9, 0))

        try await world.timer.start(.block(.record(block.id), activeTask: nil), plannedMinutes: nil)
        let started = await world.timer.state()
        #expect(started.phase == .running)
        #expect(started.activeTask == nil)
        world.advance(minutes: 10)
        try await world.timer.switchTask(.record(task.id))
        world.advance(minutes: 20)
        try await world.timer.switchTask(nil)
        world.advance(minutes: 5)
        try await world.timer.stop()

        let report = try await world.report()
        #expect(report.perBlock[block.id] == BlockTime(totalSeconds: 2100, unassignedSeconds: 900))
        #expect(report.perTask[task.id] == 1200)
        #expect(report.combinedSeconds == 2100)
    }

    @Test("Start, Pause, Fortsetzen und Stopp sind mit den Zeitpunkten der Uhr gespeichert")
    func eventsCarryClockTimes() async throws {
        let world = try await WP0009World.make()
        let task = try await world.addTask("Synthetische Aufgabe Protokoll")
        try await world.refresh()
        world.set(at(9, 0, 7))

        try await world.timer.start(.task(.record(task.id)), plannedMinutes: nil)
        world.set(at(9, 12, 30))
        try await world.timer.pause()
        world.set(at(9, 20, 1))
        try await world.timer.resume()
        world.set(at(9, 41, 59))
        try await world.timer.stop()

        let sessions = try await world.sessions()
        try #require(sessions.count == 1)
        let sessionID = try #require(sessions.first?.id)
        let events = try await world.sessionEvents().sorted { $0.at < $1.at }
        #expect(events.map(\.kind) == [.start, .pause, .resume, .stop])
        #expect(events.map(\.at) == [at(9, 0, 7), at(9, 12, 30), at(9, 20, 1), at(9, 41, 59)])
        #expect(events.allSatisfy { $0.sessionID == sessionID })
        #expect(events.allSatisfy { $0.deviceID == WP0009Events.device })
        #expect(Set(events.map(\.id)).count == 4)
        #expect(!events.contains { $0.id == sessionID })
        #expect(events.first?.taskItemID == task.id)
        // 12:23 bis zur Pause plus 21:58 nach dem Fortsetzen.
        #expect(try await world.report().perTask[task.id] == 743 + 1318)
    }

    @Test("Zweiter Start bei laufender Sitzung beendet die erste zum selben Zeitpunkt")
    func secondStartStopsFirst() async throws {
        let world = try await WP0009World.make()
        let taskA = try await world.addTask("Synthetische Aufgabe Eins")
        let taskB = try await world.addTask("Synthetische Aufgabe Zwei")
        try await world.refresh()
        world.set(at(9, 0))

        try await world.timer.start(.task(.record(taskA.id)), plannedMinutes: nil)
        let first = await world.timer.state()
        world.advance(minutes: 20)
        try await world.timer.start(.task(.record(taskB.id)), plannedMinutes: nil)
        let second = await world.timer.state()
        #expect(second.phase == .running)
        #expect(second.activeTask == .record(taskB.id))
        #expect(second.sessionID != nil)
        #expect(second.sessionID != first.sessionID)
        world.advance(minutes: 10)
        try await world.timer.stop()

        let sessions = try await world.sessions()
        #expect(sessions.count == 2)
        let events = try await world.sessionEvents()
        let firstID = try #require(first.sessionID)
        let firstStops = events.filter { $0.sessionID == firstID && $0.kind == .stop }
        #expect(firstStops.map(\.at) == [at(9, 20)])
        let secondStarts = events.filter { $0.sessionID != firstID && $0.kind == .start }
        #expect(secondStarts.map(\.at) == [at(9, 20)])

        let report = try await world.report()
        #expect(report.perTask[taskA.id] == 1200)
        #expect(report.perTask[taskB.id] == 600)
        #expect(report.combinedSeconds == 1800)
    }

    @Test("Zustandsfehler im Leerlauf: pause, resume, switchTask werfen invalidInput; stop ohne Wirkung")
    func idleStateErrors() async throws {
        let world = try await WP0009World.make()
        let task = try await world.addTask("Synthetische Aufgabe Leerlauf")
        try await world.refresh()
        world.set(at(9, 0))

        await wp0009ExpectInvalidInput("pause im Leerlauf") { try await world.timer.pause() }
        await wp0009ExpectInvalidInput("resume im Leerlauf") { try await world.timer.resume() }
        await wp0009ExpectInvalidInput("switchTask im Leerlauf") { try await world.timer.switchTask(.record(task.id)) }
        try await world.timer.stop()

        #expect(try await world.sessionEvents().isEmpty)
        #expect(try await world.sessions().isEmpty)
        #expect(await world.timer.state().phase == .idle)
        #expect(try await world.record(task.id)?.startedAt == nil)
    }

    @Test("Zustandsfehler bei laufender und pausierter Sitzung buchen nichts")
    func runningAndPausedStateErrors() async throws {
        let world = try await WP0009World.make()
        let task = try await world.addTask("Synthetische Aufgabe Zustand")
        try await world.refresh()
        world.set(at(9, 0))

        try await world.timer.start(.task(.record(task.id)), plannedMinutes: nil)
        world.advance(minutes: 10)
        await wp0009ExpectInvalidInput("resume ohne Pause") { try await world.timer.resume() }
        try await world.timer.pause()
        world.advance(minutes: 5)
        await wp0009ExpectInvalidInput("pause in Pause") { try await world.timer.pause() }
        world.advance(minutes: 5)
        try await world.timer.stop()

        let kinds = try await world.sessionEvents().sorted { $0.at < $1.at }.map(\.kind)
        #expect(kinds == [.start, .pause, .stop])
        #expect(try await world.report().perTask[task.id] == 600)
        #expect(await world.timer.state().phase == .idle)
    }

    @Test("Stopp nach Stopp: keine zweite Buchung")
    func stopAfterStop() async throws {
        let world = try await WP0009World.make()
        let task = try await world.addTask("Synthetische Aufgabe Doppelstopp")
        try await world.refresh()
        world.set(at(9, 0))

        try await world.timer.start(.task(.record(task.id)), plannedMinutes: nil)
        world.advance(minutes: 30)
        try await world.timer.stop()
        world.advance(minutes: 10)
        try await world.timer.stop()

        #expect(try await world.sessionEvents().filter { $0.kind == .stop }.count == 1)
        #expect(try await world.report().perTask[task.id] == 1800)
    }

    @Test("Neustart: ein neuer TimerService zeigt die laufende Sitzung mit richtiger Zeit (S16)")
    func restartRunning() async throws {
        let world = try await WP0009World.make()
        let task = try await world.addTask("Synthetische Aufgabe Neustart")
        try await world.refresh()
        world.set(at(9, 0))

        try await world.timer.start(.task(.record(task.id)), plannedMinutes: 25)
        let before = await world.timer.state()
        world.advance(minutes: 20)

        let restarted = try await world.restarted()
        let state = await restarted.timer.state()
        #expect(state.phase == .running)
        #expect(state.sessionID == before.sessionID)
        #expect(state.activeTask == .record(task.id))
        #expect(state.workedSeconds == 1200)
        #expect(state.plannedMinutes == 25)

        world.advance(minutes: 5)
        #expect(await restarted.timer.state().workedSeconds == 1500)
        try await restarted.timer.stop()
        #expect(try await restarted.timer.report(TimeQuery()).perTask[task.id] == 1500)
    }

    @Test("Neustart: pausierte Sitzung bleibt pausiert und lässt sich fortsetzen")
    func restartPaused() async throws {
        let world = try await WP0009World.make()
        let task = try await world.addTask("Synthetische Aufgabe Pause Neustart")
        try await world.refresh()
        world.set(at(9, 0))

        try await world.timer.start(.task(.record(task.id)), plannedMinutes: nil)
        world.advance(minutes: 20)
        try await world.timer.pause()
        world.advance(minutes: 10)

        let restarted = try await world.restarted()
        let state = await restarted.timer.state()
        #expect(state.phase == .paused)
        #expect(state.workedSeconds == 1200)

        try await restarted.timer.resume()
        world.advance(minutes: 15)
        try await restarted.timer.stop()
        #expect(try await restarted.timer.report(TimeQuery()).perTask[task.id] == 2100)
    }

    @Test("Geplante Minuten stehen im Zustand, in der Sitzung und überleben den Neustart")
    func plannedMinutesPersist() async throws {
        let world = try await WP0009World.make()
        let task = try await world.addTask("Synthetische Aufgabe Pomodoro")
        try await world.refresh()
        world.set(at(9, 0))

        try await world.timer.start(.task(.record(task.id)), plannedMinutes: 40)
        #expect(await world.timer.state().plannedMinutes == 40)
        #expect(try await world.sessions().first?.plannedMinutes == 40)
        world.advance(minutes: 3)
        try await world.timer.pause()

        let restarted = try await world.restarted()
        #expect(await restarted.timer.state().plannedMinutes == 40)
    }

    @Test("Der Dienst liest den Zustand aus dem Speicher: eine Pause eines anderen Geräts wirkt sofort")
    func stateComesFromStore() async throws {
        let world = try await WP0009World.make()
        let task = try await world.addTask("Synthetische Aufgabe Fremdgerät")
        try await world.refresh()
        world.set(at(9, 0))

        try await world.timer.start(.task(.record(task.id)), plannedMinutes: nil)
        let sessionID = try #require(await world.timer.state().sessionID)
        world.advance(minutes: 30)
        try await world.insert([SessionEvent(
            id: MaatID(), sessionID: sessionID, kind: .pause, taskItemID: task.id,
            at: at(9, 20), deviceID: "wp9-anderes-geraet"
        )])

        let state = await world.timer.state()
        #expect(state.phase == .paused)
        #expect(state.workedSeconds == 1200)
        await wp0009ExpectInvalidInput("pause nach fremder Pause") { try await world.timer.pause() }
        try await world.timer.resume()
        world.advance(minutes: 5)
        try await world.timer.stop()
        #expect(try await world.report().perTask[task.id] == 1500)
    }

    @Test("Dasselbe Ereignis erneut im Speicher zählt einmal")
    func duplicateStoredEventsCountOnce() async throws {
        let world = try await WP0009World.make()
        let task = try await world.addTask("Synthetische Aufgabe Duplikat")
        try await world.refresh()
        world.set(at(9, 0))

        try await world.timer.start(.task(.record(task.id)), plannedMinutes: nil)
        world.advance(minutes: 20)
        try await world.timer.pause()
        world.advance(minutes: 5)
        try await world.timer.resume()
        world.advance(minutes: 15)
        let runningBefore = await world.timer.state()
        let events = try await world.sessionEvents()
        try await world.insert(events + events)

        let runningAfter = await world.timer.state()
        #expect(runningAfter.phase == runningBefore.phase)
        #expect(runningAfter.workedSeconds == 2100)
        try await world.timer.stop()
        let stored = try await world.sessionEvents()
        try await world.insert(stored)
        #expect(try await world.report().perTask[task.id] == 2100)
    }

    @Test("Ein späterer zweiter Stopp eines anderen Geräts erzeugt keine zweite Buchung")
    func laterSecondStopIgnored() async throws {
        let world = try await WP0009World.make()
        let task = try await world.addTask("Synthetische Aufgabe Zweitstopp")
        try await world.refresh()
        world.set(at(9, 0))

        try await world.timer.start(.task(.record(task.id)), plannedMinutes: nil)
        let sessionID = try #require(await world.timer.state().sessionID)
        world.advance(minutes: 30)
        try await world.timer.stop()
        world.advance(minutes: 20)
        try await world.insert([SessionEvent(
            id: MaatID(), sessionID: sessionID, kind: .stop, taskItemID: task.id,
            at: at(9, 45), deviceID: "wp9-anderes-geraet"
        )])

        #expect(try await world.report().perTask[task.id] == 1800)
        #expect(await world.timer.state().phase == .idle)
    }

    @Test("Ein offline erfasster früherer Stopp zählt mit seinem Zeitpunkt genau einmal")
    func earlierOfflineStopWins() async throws {
        let world = try await WP0009World.make()
        let task = try await world.addTask("Synthetische Aufgabe Offline")
        try await world.refresh()
        world.set(at(9, 0))

        try await world.timer.start(.task(.record(task.id)), plannedMinutes: nil)
        let sessionID = try #require(await world.timer.state().sessionID)
        world.advance(minutes: 50)
        try await world.timer.stop()
        try await world.insert([SessionEvent(
            id: MaatID(), sessionID: sessionID, kind: .stop, taskItemID: task.id,
            at: at(9, 30), deviceID: "wp9-anderes-geraet"
        )])

        #expect(try await world.report().perTask[task.id] == 1800)
        #expect(await world.timer.state().phase == .idle)
    }

    @Test("Start auf einer Erinnerung ohne Datensatz legt genau einen an und bucht darauf (L11)")
    func startOnAppleOnlyTask() async throws {
        let world = try await WP0009World.make()
        let key = await world.addAppleOnlyTask("Synthetische Aufgabe ohne Datensatz")
        try await world.refresh()
        world.set(at(9, 0))

        try await world.timer.start(.task(.apple(key)), plannedMinutes: nil)
        world.advance(minutes: 12)
        try await world.timer.stop()

        let records = try await world.store.all(ItemRecord.self).filter { $0.ref.localID == key.localID }
        try #require(records.count == 1)
        let recordID = try #require(records.first?.id)
        #expect(try await world.sessionEvents().first { $0.kind == .start }?.taskItemID == recordID)
        #expect(try await world.report().perTask[recordID] == 720)
        let snapshot = try await world.refresh()
        #expect(snapshot.items.first { $0.id == .record(recordID) }?.bookedSeconds == 720)
    }
}
