import Foundation
import Testing
import MaatCore
import MaatFakes

/// `TimerService.report` (C8, S5, S4): jede Identität einmal, Zeit gelöschter Einträge bleibt.
@Suite("WP_0009 TimerService: Auswertung")
struct WP0009TimerReportTests {
    private func at(_ hour: Int, _ minute: Int, _ second: Int = 0) -> Date { WP0009Time.at(hour, minute, second) }

    /// Bucht von `start` an `minutes` Minuten (und `seconds` Sekunden) auf die Aufgabe.
    private func book(
        _ world: WP0009World,
        task: MaatID,
        start: Date,
        minutes: Int,
        seconds: Int = 0
    ) async throws {
        world.set(start)
        try await world.timer.start(.task(.record(task)), plannedMinutes: nil)
        world.advance(minutes: minutes, seconds: seconds)
        try await world.timer.stop()
    }

    @Test("Aufgabe in zwei Bereichen: je Bereich 35, kombiniert 35 (P3)")
    func twoAreasCountOnce() async throws {
        let world = try await WP0009World.make()
        let task = try await world.addTask("Synthetische Aufgabe Datenbanken")
        let areaViaList = try await world.addArea("Synthetischer Bereich Liste")
        let areaViaAssignment = try await world.addArea("Synthetischer Bereich Zuordnung", sortIndex: 1)
        try await world.linkSource(area: areaViaList, calendar: WP0009World.uniList)
        try await world.assign(area: areaViaAssignment, item: task.id)
        let snapshot = try await world.refresh()
        #expect(snapshot.items.first { $0.id == .record(task.id) }?.areaIDs == [areaViaList, areaViaAssignment])

        try await book(world, task: task.id, start: at(9, 0), minutes: 35)

        let report = try await world.report()
        #expect(report.perTask[task.id] == 2100)
        #expect(report.perArea[areaViaList] == 2100)
        #expect(report.perArea[areaViaAssignment] == 2100)
        #expect(report.combinedSeconds == 2100)

        let filtered = try await world.report(TimeQuery(areaIDs: [areaViaList, areaViaAssignment]))
        #expect(filtered.combinedSeconds == 2100)
        #expect(filtered.perArea[areaViaList] == 2100)
        #expect(filtered.perArea[areaViaAssignment] == 2100)
    }

    @Test("Gelöschter Eintrag: die 35 Minuten bleiben im bisherigen Bereich und in history (P3)")
    func deletedEntryKeepsTime() async throws {
        let world = try await WP0009World.make()
        let task = try await world.addTask("Synthetische Aufgabe Löschung")
        let areaViaList = try await world.addArea("Synthetischer Bereich Uni")
        let areaViaAssignment = try await world.addArea("Synthetischer Bereich Projekt", sortIndex: 1)
        try await world.linkSource(area: areaViaList, calendar: WP0009World.uniList)
        try await world.assign(area: areaViaAssignment, item: task.id)
        try await world.refresh()
        try await book(world, task: task.id, start: at(9, 0), minutes: 35)

        // Gelöschter Zustand direkt im Speicher (unabhängig davon, wann der Abgleich `deleted` feststellt).
        var deleted = try #require(try await world.record(task.id))
        deleted.state = .deleted(at: world.clock.now())
        try await world.store.apply([.upsert(deleted)])
        await world.apple.externalDelete(task.key)
        let snapshot = try await world.refresh()
        #expect(!snapshot.items.contains { $0.id == .record(task.id) })
        let historic = snapshot.history.first { $0.id == .record(task.id) }
        #expect(historic != nil)
        #expect(historic?.bookedSeconds == 2100)
        #expect(historic?.areaIDs.contains(areaViaList) == true)
        #expect(historic?.areaIDs.contains(areaViaAssignment) == true)

        let report = try await world.report()
        #expect(report.perTask[task.id] == 2100)
        #expect(report.perArea[areaViaList] == 2100)
        #expect(report.perArea[areaViaAssignment] == 2100)
        #expect(report.combinedSeconds == 2100)
        let filtered = try await world.report(TimeQuery(areaIDs: [areaViaList]))
        #expect(filtered.perArea[areaViaList] == 2100)
        #expect(filtered.combinedSeconds == 2100)
    }

    @Test("Umbenennen und Listenwechsel von aussen: die Zeit bleibt an derselben Identität (P2)")
    func renameAndListChangeKeepTime() async throws {
        let world = try await WP0009World.make()
        let task = try await world.addTask("Synthetische Aufgabe alter Titel")
        let area = try await world.addArea("Synthetischer Bereich manuell")
        try await world.assign(area: area, item: task.id)
        try await world.refresh()
        try await book(world, task: task.id, start: at(9, 0), minutes: 35)

        var patch = ReminderPatch()
        patch.title = .set("Synthetische Aufgabe neuer Titel")
        patch.calendarID = .set(WP0009World.privateList.id)
        await world.apple.externalUpdateReminder(task.key, patch)
        let snapshot = try await world.refresh()

        let item = snapshot.items.first { $0.id == .record(task.id) }
        #expect(item?.title == "Synthetische Aufgabe neuer Titel")
        #expect(item?.bookedSeconds == 2100)
        let report = try await world.report()
        #expect(report.perTask[task.id] == 2100)
        #expect(report.perArea[area] == 2100)
        #expect(report.combinedSeconds == 2100)
    }

    @Test("Kombiniert zählt jede Identität einmal: Aufgabe in zwei Bereichen, Block mit und ohne Aufgabe")
    func combinedCountsEachIdentityOnce() async throws {
        let world = try await WP0009World.make()
        let task = try await world.addTask("Synthetische Aufgabe kombiniert")
        let areaOne = try await world.addArea("Synthetischer Bereich Eins")
        let areaTwo = try await world.addArea("Synthetischer Bereich Zwei", sortIndex: 1)
        try await world.assign(area: areaOne, item: task.id)
        try await world.assign(area: areaTwo, item: task.id)
        let block = try await world.addBlock("Synthetischer Block kombiniert", start: at(11, 0), end: at(12, 0), tasks: [task.id])
        try await world.refresh()

        try await book(world, task: task.id, start: at(9, 0), minutes: 35)
        world.set(at(11, 0))
        try await world.timer.start(.block(.record(block.id), activeTask: .record(task.id)), plannedMinutes: nil)
        world.advance(minutes: 10)
        try await world.timer.switchTask(nil)
        world.advance(minutes: 5)
        try await world.timer.stop()

        let report = try await world.report()
        #expect(report.perTask[task.id] == 2700)
        #expect(report.perBlock[block.id] == BlockTime(totalSeconds: 900, unassignedSeconds: 300))
        #expect(report.perArea[areaOne] == 2700)
        #expect(report.perArea[areaTwo] == 2700)
        #expect(report.combinedSeconds == 3000)
    }

    @Test("Zeitraum: Segmente werden an beiden Grenzen beschnitten")
    func intervalClipsSegments() async throws {
        let world = try await WP0009World.make()
        let task = try await world.addTask("Synthetische Aufgabe Zeitraum")
        let outside = try await world.addTask("Synthetische Aufgabe ausserhalb")
        try await world.refresh()
        try await book(world, task: outside.id, start: at(7, 0), minutes: 30)

        world.set(at(9, 0))
        try await world.timer.start(.task(.record(task.id)), plannedMinutes: nil)
        world.set(at(9, 20))
        try await world.timer.pause()
        world.set(at(9, 40))
        try await world.timer.resume()
        world.set(at(10, 0))
        try await world.timer.stop()

        let lateStart = try await world.report(TimeQuery(interval: DateInterval(start: at(9, 30), end: at(11, 0))))
        #expect(lateStart.perTask[task.id] == 1200)
        #expect((lateStart.perTask[outside.id] ?? 0) == 0)
        #expect(lateStart.combinedSeconds == 1200)

        let inner = try await world.report(TimeQuery(interval: DateInterval(start: at(9, 10), end: at(9, 50))))
        #expect(inner.perTask[task.id] == 1200)
        #expect(inner.combinedSeconds == 1200)

        let all = try await world.report(TimeQuery(interval: DateInterval(start: at(6, 0), end: at(12, 0))))
        #expect(all.perTask[task.id] == 2400)
        #expect(all.perTask[outside.id] == 1800)
        #expect(all.combinedSeconds == 4200)
    }

    @Test("Zeitraum: Blockzeit und Anteil ohne Aufgabe werden beschnitten")
    func intervalClipsBlockTime() async throws {
        let world = try await WP0009World.make()
        let task = try await world.addTask("Synthetische Aufgabe Blockzeitraum")
        let block = try await world.addBlock("Synthetischer Block Zeitraum", start: at(9, 0), end: at(10, 0), tasks: [task.id])
        try await world.refresh()

        world.set(at(9, 0))
        try await world.timer.start(.block(.record(block.id), activeTask: nil), plannedMinutes: nil)
        world.set(at(9, 20))
        try await world.timer.switchTask(.record(task.id))
        world.set(at(9, 50))
        try await world.timer.stop()

        let report = try await world.report(TimeQuery(interval: DateInterval(start: at(9, 10), end: at(9, 30))))
        #expect(report.perBlock[block.id] == BlockTime(totalSeconds: 1200, unassignedSeconds: 600))
        #expect(report.perTask[task.id] == 600)
    }

    @Test("Zeitraum: ein laufendes Segment zählt bis jetzt")
    func runningSegmentCountsUntilNow() async throws {
        let world = try await WP0009World.make()
        let task = try await world.addTask("Synthetische Aufgabe laufend")
        try await world.refresh()
        world.set(at(9, 0))
        try await world.timer.start(.task(.record(task.id)), plannedMinutes: nil)
        world.set(at(9, 45))

        let report = try await world.report(TimeQuery(interval: DateInterval(start: at(9, 30), end: at(12, 0))))
        #expect(report.perTask[task.id] == 900)
        #expect(try await world.report().perTask[task.id] == 2700)
    }

    @Test("Bereichsfilter: nur Identitäten der gewählten Bereiche")
    func areaFilter() async throws {
        let world = try await WP0009World.make()
        let inArea = try await world.addTask("Synthetische Aufgabe im Bereich")
        let elsewhere = try await world.addTask("Synthetische Aufgabe anderswo")
        let unassigned = try await world.addTask("Synthetische Aufgabe ohne Bereich")
        let chosen = try await world.addArea("Synthetischer Bereich gewählt")
        let other = try await world.addArea("Synthetischer Bereich anderer", sortIndex: 1)
        try await world.assign(area: chosen, item: inArea.id)
        try await world.assign(area: other, item: elsewhere.id)
        try await world.refresh()

        try await book(world, task: inArea.id, start: at(9, 0), minutes: 35)
        try await book(world, task: elsewhere.id, start: at(10, 0), minutes: 10)
        try await book(world, task: unassigned.id, start: at(11, 0), minutes: 5)

        let all = try await world.report()
        #expect(all.combinedSeconds == 3000)
        #expect(all.perArea[chosen] == 2100)
        #expect(all.perArea[other] == 600)

        let filtered = try await world.report(TimeQuery(areaIDs: [chosen]))
        #expect(filtered.combinedSeconds == 2100)
        #expect(filtered.perArea[chosen] == 2100)
        #expect((filtered.perArea[other] ?? 0) == 0)
        #expect(filtered.perTask[inArea.id] == 2100)
        #expect((filtered.perTask[elsewhere.id] ?? 0) == 0)
        #expect((filtered.perTask[unassigned.id] ?? 0) == 0)
    }

    @Test("Sekundengenau: 35 Minuten und 59 Sekunden bleiben 2159 Sekunden")
    func secondPrecision() async throws {
        let world = try await WP0009World.make()
        let task = try await world.addTask("Synthetische Aufgabe Sekunden")
        try await world.refresh()
        try await book(world, task: task.id, start: at(9, 0), minutes: 35, seconds: 59)

        #expect(try await world.report().perTask[task.id] == 2159)
        let snapshot = try await world.refresh()
        #expect(snapshot.items.first { $0.id == .record(task.id) }?.bookedSeconds == 2159)
    }

    @Test("Mehrere Sitzungen auf derselben Aufgabe werden summiert")
    func sessionsSumPerTask() async throws {
        let world = try await WP0009World.make()
        let task = try await world.addTask("Synthetische Aufgabe mehrfach")
        try await world.refresh()
        try await book(world, task: task.id, start: at(9, 0), minutes: 20)
        try await book(world, task: task.id, start: at(13, 0), minutes: 15)

        let report = try await world.report()
        #expect(report.perTask[task.id] == 2100)
        #expect(report.combinedSeconds == 2100)
        let snapshot = try await world.refresh()
        #expect(snapshot.items.first { $0.id == .record(task.id) }?.bookedSeconds == 2100)
    }
}
