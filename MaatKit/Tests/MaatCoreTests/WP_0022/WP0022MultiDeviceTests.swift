import Foundation
import Testing
import MaatCore
import MaatFakes

/// v1/WP_0022, Punkte 4, 5, 7: mehrere Geräte über einem gemeinsamen (gefälschten) Ordner.
@Suite("WP_0022 Abgleich zwischen Geräten", .timeLimit(.minutes(1)))
struct WP0022MultiDeviceTests {
    @Test("Punkt 4: Zwei Geräte, Läufe A, B, A: beide Speicher haben denselben Stand")
    func twoDevicesConverge() async throws {
        let files = WP22FolderFiles()
        let a = WP22Device(WP22.deviceA, files: files)
        let b = WP22Device(WP22.deviceB, files: files)
        try await a.store.apply([.upsert(WP22.area(1, name: "Bereich von A"))])
        try await b.store.apply([.upsert(WP22.earmark(1))])

        try await a.configure()
        try await b.configure()
        _ = try await a.syncNow()

        let areaA = try await a.store.all(Area.self)
        let areaB = try await b.store.all(Area.self)
        let earmarkA = try await a.store.all(Earmark.self)
        let earmarkB = try await b.store.all(Earmark.self)
        #expect(areaA == [WP22.area(1, name: "Bereich von A")])
        #expect(areaB == areaA)
        #expect(earmarkB == [WP22.earmark(1)])
        #expect(earmarkA == earmarkB)

        // Jedes Gerät schreibt nur seine Datei, und darin nur eigene Einträge.
        #expect(files.names == [a.fileName, b.fileName])
        #expect(a.folder.writes.allSatisfy { $0 == a.fileName })
        #expect(b.folder.writes.allSatisfy { $0 == b.fileName })
        let fileA = try #require(files.ownFile(WP22.deviceA))
        let fileB = try #require(files.ownFile(WP22.deviceB))
        #expect(fileA.entries.allSatisfy { $0.deviceID == WP22.deviceA })
        #expect(fileB.entries.allSatisfy { $0.deviceID == WP22.deviceB })
        #expect(fileA.entries.map(\.kind) == [.area])
        #expect(fileB.entries.map(\.kind) == [.earmark])
    }

    @Test("Punkt 4: Eine spätere Änderung auf B erreicht A beim nächsten Lauf")
    func laterChangeTravels() async throws {
        let files = WP22FolderFiles()
        let a = WP22Device(WP22.deviceA, files: files)
        let b = WP22Device(WP22.deviceB, files: files)
        try await a.store.apply([.upsert(WP22.area(1, name: "Ursprung"))])
        try await a.configure()
        try await b.configure()
        #expect(try await b.store.get(Area.self, id: WP22.area(1, name: "").id)?.name == "Ursprung")

        var renamed = WP22.area(1, name: "Ursprung")
        renamed.name = "Auf B umbenannt"
        try await b.store.apply([.upsert(renamed)])
        _ = try await b.syncNow()
        let report = try await a.syncNow()

        #expect(report.merged.applied == 1)
        #expect(try await a.store.get(Area.self, id: renamed.id)?.name == "Auf B umbenannt")
        #expect(try await b.store.get(Area.self, id: renamed.id)?.name == "Auf B umbenannt")
    }

    @Test("Punkt 5: Drei Geräte: C erhält die Änderungen von A und B, auch wenn A und B nie gleichzeitig liefen")
    func threeDevices() async throws {
        let files = WP22FolderFiles()
        let a = WP22Device(WP22.deviceA, files: files)
        try await a.store.apply([.upsert(WP22.area(1, name: "Von A"))])
        try await a.configure()

        // B läuft erst, nachdem A fertig ist; A läuft danach nicht mehr.
        let b = WP22Device(WP22.deviceB, files: files)
        try await b.store.apply([.upsert(WP22.area(2, name: "Von B")), .upsert(WP22.earmark(2))])
        try await b.configure()

        let cStore = InMemoryMaatStore(deviceID: WP22.deviceC, clock: TestClock(WP22.base))
        let merging = WP22RecordingMerging(base: cStore)
        let c = WP22Device(WP22.deviceC, files: files, store: cStore, merging: merging)
        try await c.service.setFolder(bookmark: WP22.bookmark, displayName: WP22.folderName)
        #expect(await c.waitForQuiet())

        #expect(try await cStore.get(Area.self, id: WP22.area(1, name: "").id)?.name == "Von A")
        #expect(try await cStore.get(Area.self, id: WP22.area(2, name: "").id)?.name == "Von B")
        #expect(try await cStore.all(Earmark.self) == [WP22.earmark(2)])

        // Ein Aufruf von merge für alle gelesenen fremden Einträge des Laufs.
        let calls = await merging.calls
        let firstWithEntries = try #require(calls.first { !$0.isEmpty })
        #expect(Set(firstWithEntries.map(\.deviceID)) == [WP22.deviceA, WP22.deviceB])
        #expect(firstWithEntries.count == 3)
        #expect(calls.filter { !$0.isEmpty }.count == 1)
    }

    @Test("Punkt 7: Sitzung über zwei Geräte: Start auf A, Stopp auf B; TimeLedger ergibt auf beiden dieselbe Zeit, einmal gebucht")
    func sessionAcrossDevices() async throws {
        let files = WP22FolderFiles()
        let a = WP22Device(WP22.deviceA, files: files)
        let b = WP22Device(WP22.deviceB, files: files)
        try await a.configure()
        try await b.configure()

        try await a.store.apply([
            .upsert(WP22.session()),
            .upsert(WP22.sessionEvent(1, .start, minute: 0, device: WP22.deviceA)),
        ])
        _ = try await a.syncNow()
        _ = try await b.syncNow()
        #expect(try await b.store.all(SessionEvent.self).count == 1)

        try await b.store.apply([.upsert(WP22.sessionEvent(2, .stop, minute: 30, device: WP22.deviceB))])
        _ = try await b.syncNow()
        _ = try await a.syncNow()
        // Weitere Läufe ändern nichts mehr.
        _ = try await b.syncNow()
        _ = try await a.syncNow()

        let later = WP22.base.addingTimeInterval(3 * 3600)
        let eventsA = try await a.store.all(SessionEvent.self)
        let eventsB = try await b.store.all(SessionEvent.self)
        #expect(eventsA.count == 2)
        #expect(eventsB.count == 2)
        #expect(try await a.store.all(WorkSession.self).count == 1)
        #expect(try await b.store.all(WorkSession.self).count == 1)
        let bookedA = TimeLedger.bookedSeconds(byTask: eventsA, now: later)
        let bookedB = TimeLedger.bookedSeconds(byTask: eventsB, now: later)
        #expect(bookedA == [WP22.taskID: 1800])
        #expect(bookedB == bookedA)
    }
}
