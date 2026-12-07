import Foundation
import Testing
import MaatCore
import MaatFakes

/// v1/WP_0022, Punkte 16–18: Auslöser, ein Lauf zur Zeit, Zustandsmeldungen.
/// Echte Zeit mit kurzen Testwerten; geprüft wird nur «geschieht innert grosszügiger Frist» bzw.
/// «geschieht innert einer Wartezeit nicht», nie eine genaue Dauer oder Anzahl von Intervallläufen.
@Suite("WP_0022 Auslöser und Zustände", .timeLimit(.minutes(1)))
struct WP0022TriggerTests {
    // MARK: Punkt 16

    @Test("Punkt 16: Eine lokale Änderung führt nach der Entprellzeit zu einem Lauf")
    func localChangeTriggersRun() async throws {
        let files = WP22FolderFiles()
        let device = WP22Device(WP22.deviceA, files: files, debounce: .milliseconds(50), interval: .seconds(3600))
        try await device.store.apply([.upsert(WP22.area(1, name: "Eins"))])
        try await device.service.setFolder(bookmark: WP22.bookmark, displayName: WP22.folderName)
        await device.service.start()
        #expect(await device.waitForQuiet(lists: 1))
        #expect(await WP22.eventually { files.ownFile(WP22.deviceA)?.entries.count == 1 })

        let added = WP22.area(2, name: "Später")
        try await device.store.apply([.upsert(added)])

        #expect(await WP22.eventually {
            files.ownFile(WP22.deviceA)?.entries.contains { $0.recordID == added.id } == true
        }, "Lauf nach der Entprellzeit schreibt die Änderung")
        await device.service.stop()
    }

    @Test("Punkt 16: Ohne Änderungen läuft der Dienst im Intervall und übernimmt neue fremde Dateien")
    func intervalRuns() async throws {
        let files = WP22FolderFiles()
        let device = WP22Device(WP22.deviceA, files: files, debounce: .seconds(3600), interval: .milliseconds(100))
        try await device.service.setFolder(bookmark: WP22.bookmark, displayName: WP22.folderName)
        await device.service.start()
        #expect(await device.waitForQuiet(lists: 1))
        let listsAfterStart = device.folder.listCount

        #expect(await WP22.eventually { device.folder.listCount >= listsAfterStart + 2 }, "mindestens ein weiterer Lauf im Intervall")

        files.put(WP22.fileName(WP22.deviceB), WP22.fileData(
            device: WP22.deviceB,
            entries: [WP22.upsert(WP22.area(5, name: "Von B"), device: WP22.deviceB, time: 50)]
        ))
        #expect(await WP22.eventually {
            (try? await device.store.get(Area.self, id: WP22.area(5, name: "").id)) != nil
        }, "ein Intervalllauf übernimmt die neue fremde Datei ohne syncNow")
        await device.service.stop()
    }

    @Test("Punkt 16: stop() beendet Intervall und Entprellung")
    func stopEndsTriggers() async throws {
        let files = WP22FolderFiles()
        let device = WP22Device(WP22.deviceA, files: files, debounce: .milliseconds(50), interval: .milliseconds(100))
        try await device.service.setFolder(bookmark: WP22.bookmark, displayName: WP22.folderName)
        await device.service.start()
        #expect(await device.waitForQuiet(lists: 1))
        let listsAfterStart = device.folder.listCount
        #expect(await WP22.eventually { device.folder.listCount >= listsAfterStart + 2 })

        await device.service.stop()
        // Ein bei stop() bereits laufender Lauf darf noch enden.
        await WP22.pause(.milliseconds(400))
        #expect(await WP22.eventually { !WP22.isRunning(await device.service.state()) })
        let listsAfterStop = device.folder.listCount
        let writesAfterStop = device.folder.writes.count

        let added = WP22.area(7, name: "Nach stop")
        try await device.store.apply([.upsert(added)])
        await WP22.pause(.milliseconds(1_500))

        #expect(device.folder.listCount == listsAfterStop, "kein Lauf nach stop()")
        #expect(device.folder.writes.count == writesAfterStop)
        #expect(files.ownFile(WP22.deviceA)?.entries.contains { $0.recordID == added.id } != true)
    }

    // MARK: Punkt 17

    @Test("Punkt 17: Nie zwei Läufe gleichzeitig; Auslöser während eines Laufs führen zu genau einem Folgelauf")
    func singleRunAndOneFollowUp() async throws {
        let files = WP22FolderFiles()
        let device = WP22Device(WP22.deviceA, files: files)
        try await device.store.apply([.upsert(WP22.area(1, name: "Eins"))])
        try await device.configure()
        let listsBefore = device.folder.listCount

        let gate = WP22Gate()
        device.folder.holdList(at: gate)
        let service = device.service
        let first = Task { try await service.syncNow() }
        #expect(await WP22.eventually { gate.waitingCount == 1 }, "erster Lauf hält in list")
        #expect(await WP22.eventually { WP22.isRunning(await service.state()) })

        let entered = WP22Counter()
        let second = Task {
            entered.increment()
            return try await service.syncNow()
        }
        let third = Task {
            entered.increment()
            return try await service.syncNow()
        }
        #expect(await WP22.eventually { entered.value == 2 })
        await WP22.pause(.milliseconds(500))

        // Während der erste Lauf hängt, beginnt kein zweiter.
        #expect(gate.waitingCount == 1)
        #expect(device.folder.listCount == listsBefore + 1)
        #expect(device.folder.maxInFlightLists == 1)

        gate.open()
        device.folder.holdList(at: nil)
        let reports = try await [first.value, second.value, third.value]
        #expect(await device.waitForQuiet())
        await WP22.pause(.milliseconds(300))

        #expect(device.folder.listCount == listsBefore + 2, "genau ein Folgelauf")
        #expect(device.folder.maxInFlightLists == 1)
        #expect(reports.count == 3)
        #expect(!WP22.isFailed(await service.state()))
    }

    @Test("Punkt 17: Lokale Änderungen während eines Laufs führen zu genau einem Folgelauf, nie gleichzeitig")
    func changesDuringRunCoalesce() async throws {
        let files = WP22FolderFiles()
        let device = WP22Device(WP22.deviceA, files: files, debounce: .milliseconds(20), interval: .seconds(3600))
        try await device.service.setFolder(bookmark: WP22.bookmark, displayName: WP22.folderName)
        await device.service.start()
        #expect(await device.waitForQuiet(lists: 1))
        await WP22.pause(.milliseconds(300))
        #expect(await device.waitForQuiet())

        let gate = WP22Gate()
        device.folder.holdList(at: gate)
        let service = device.service
        let held = Task { try await service.syncNow() }
        #expect(await WP22.eventually { gate.waitingCount == 1 })
        let listsDuring = device.folder.listCount

        for number in UInt8(10)..<UInt8(15) {
            try await device.store.apply([.upsert(WP22.area(number, name: "Während des Laufs"))])
            await WP22.pause(.milliseconds(60))
        }
        await WP22.pause(.milliseconds(1_000))
        #expect(gate.waitingCount == 1)
        #expect(device.folder.maxInFlightLists == 1)
        #expect(device.folder.listCount == listsDuring)

        gate.open()
        device.folder.holdList(at: nil)
        _ = try await held.value
        #expect(await WP22.eventually {
            files.ownFile(WP22.deviceA)?.entries.filter { $0.kind == .area }.count == 5
        }, "der Folgelauf schreibt alle Änderungen")
        await WP22.pause(.milliseconds(300))
        #expect(await device.waitForQuiet())
        #expect(device.folder.listCount == listsDuring + 1, "genau ein Folgelauf")
        #expect(device.folder.maxInFlightLists == 1)
        await device.service.stop()
    }

    // MARK: Punkt 18

    @Test("Punkt 18: updates() meldet running und danach idle")
    func updatesRunningThenIdle() async throws {
        let files = WP22FolderFiles()
        let device = WP22Device(WP22.deviceA, files: files)
        try await device.configure()
        let (log, task) = await device.subscribe()
        defer { task.cancel() }

        let report = try await device.syncNow()

        #expect(await WP22.eventually {
            log.hasRunning(followedBy: { WP22.lastRun($0) != nil })
        })
        let idle = log.states.last { WP22.lastRun($0) != nil }
        #expect(idle == .idle(lastRun: device.clock.now()))
        #expect(report.at == device.clock.now())
        #expect(await device.service.state() == .idle(lastRun: device.clock.now()))
    }

    @Test("Punkt 18: updates() meldet running und danach failed; der nächste Erfolg meldet wieder idle")
    func updatesRunningThenFailed() async throws {
        let files = WP22FolderFiles()
        let device = WP22Device(WP22.deviceA, files: files)
        try await device.configure()
        let (log, task) = await device.subscribe()
        defer { task.cancel() }

        device.folder.failList(WP22FolderError())
        _ = await device.trySync()
        #expect(await WP22.eventually { log.hasRunning(followedBy: WP22.isFailed) })

        device.folder.failList(nil)
        _ = try await device.syncNow()
        #expect(await WP22.eventually {
            guard let failed = log.states.lastIndex(where: WP22.isFailed) else { return false }
            return log.states[(failed + 1)...].contains { WP22.lastRun($0) != nil }
        })
        #expect(await device.service.state() == .idle(lastRun: device.clock.now()))
    }

    @Test("Punkt 18: Mehrere Abonnenten erhalten die Meldungen")
    func multipleSubscribers() async throws {
        let files = WP22FolderFiles()
        let device = WP22Device(WP22.deviceA, files: files)
        try await device.configure()
        let (first, firstTask) = await device.subscribe()
        let (second, secondTask) = await device.subscribe()
        defer {
            firstTask.cancel()
            secondTask.cancel()
        }

        _ = try await device.syncNow()

        #expect(await WP22.eventually { first.hasRunning(followedBy: { WP22.lastRun($0) != nil }) })
        #expect(await WP22.eventually { second.hasRunning(followedBy: { WP22.lastRun($0) != nil }) })
    }
}
