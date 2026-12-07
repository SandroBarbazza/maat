import Foundation
import Testing
import MaatCore
import MaatFakes

/// v1/WP_0022, Punkte 1–3, 6, 10, 11, 14, 15, 20: Grundverhalten von `FolderSyncService` und `DisabledSync`.
@Suite("WP_0022 FolderSyncService Grundverhalten", .timeLimit(.minutes(1)))
struct WP0022ServiceTests {
    // MARK: Punkt 1

    @Test("Punkt 1: Nicht konfiguriert: notConfigured, syncNow wirft unavailable, Ordner unberührt")
    func notConfigured() async throws {
        let files = WP22FolderFiles()
        files.put(WP22.fileName(WP22.deviceB), WP22.fileData(
            device: WP22.deviceB,
            entries: [WP22.upsert(WP22.area(2, name: "Fremd"), device: WP22.deviceB, time: 5)]
        ))
        let device = WP22Device(WP22.deviceA, files: files)
        try await device.store.apply([.upsert(WP22.area(1, name: "Lokal"))])

        #expect(await device.service.state() == .notConfigured)
        #expect(await device.service.folderName() == nil)
        let before = await WP22.thrownError { _ = try await device.service.syncNow() }
        #expect(before.map(WP22.isUnavailable) == true)

        await device.service.start()
        await WP22.pause(.milliseconds(200))
        #expect(await device.service.state() == .notConfigured)
        let after = await WP22.thrownError { _ = try await device.service.syncNow() }
        #expect(after.map(WP22.isUnavailable) == true)
        await device.service.stop()

        #expect(device.folder.listCount == 0)
        #expect(device.folder.reads.isEmpty)
        #expect(device.folder.writes.isEmpty)
        #expect(files.names == [WP22.fileName(WP22.deviceB)])
        #expect(try await device.store.get(Area.self, id: WP22.area(2, name: "").id) == nil)
    }

    // MARK: Punkt 2

    @Test("Punkt 2: Erster Lauf schreibt maat-<Geräte-ID>.journal.json mit Format 1, eigener ID und allen eigenen Einträgen")
    func firstRunWritesOwnFile() async throws {
        let files = WP22FolderFiles()
        let device = WP22Device(WP22.deviceA, files: files)
        try await device.store.apply([.upsert(WP22.area(1, name: "Bereich Eins")), .upsert(WP22.earmark(1))])
        var renamed = WP22.area(1, name: "Bereich Eins")
        renamed.name = "Bereich Eins neu"
        try await device.store.apply([.upsert(renamed), .upsert(WP22.area(2, name: "Bereich Zwei"))])
        try await device.store.apply([.delete(.earmark, WP22.earmark(1).id)])

        try await device.service.setFolder(bookmark: WP22.bookmark, displayName: WP22.folderName)
        #expect(await WP22.eventually { files.data(device.fileName) != nil }, "setFolder startet einen Lauf")
        #expect(await device.waitForQuiet())

        #expect(files.names == [WP22.fileName(WP22.deviceA)])
        let file = try #require(files.ownFile(WP22.deviceA))
        #expect(SyncFile.currentFormat == 1)
        #expect(file.format == 1)
        #expect(file.deviceID == WP22.deviceA)
        let expected = try await WP22.expectedOwnEntries(device.store)
        #expect(expected.count == 5)
        #expect(WP22.normalized(file.entries) == WP22.normalized(expected))
        #expect(file.entries.contains { $0.isDelete && $0.kind == .earmark })
        #expect(device.folder.writes == [device.fileName])
    }

    // MARK: Punkt 3

    @Test("Punkt 3: Gerätegebundene Arten und das Lesezeichen des Ordners fehlen in der eigenen Datei")
    func deviceLocalKindsNeverWritten() async throws {
        let files = WP22FolderFiles()
        let device = WP22Device(WP22.deviceA, files: files)
        let marker = "LokalWP22"
        var local: [RecordChange] = [.upsert(WP22.policy(wide: false))]
        local += WP22.deviceLocalRecords(group: 0x90, marker: marker).map { RecordChange.upsert($0) }
        try await device.store.apply(local)
        try await device.store.apply([.upsert(WP22.area(1, name: "Teilbarer Bereich"))])
        try await device.store.apply([.delete(.conversation, WP22.id(1, group: 0x92))])

        try await device.configure()

        let raw = try #require(files.data(device.fileName))
        let file = try #require(WP22.decodeFile(raw))
        let kinds = Set(file.entries.map(\.kind))
        #expect(kinds.isDisjoint(with: JournalMerge.deviceLocalKinds))
        #expect(kinds == [.area])
        #expect(file.entries.count == 1)

        // Weder die Einstellungen noch die anderen gerätegebundenen Inhalte, auch nicht verschachtelt in Nutzlasten.
        let storedBookmark = try await WP22.setting(device.store, key: WP22.bookmarkKey)
        #expect(storedBookmark.count == 1)
        let forbidden = [
            WP22.bookmark.base64EncodedString(), WP22.folderName, WP22.bookmarkKey, WP22.nameKey,
            "Synth-Anbieter-\(marker)", "Synth-Gespraech-\(marker)", "Synth-Nachricht-\(marker)",
            "Synth-Wert-\(marker)", "Synth-Client-\(marker)", "kal-synth-1",
        ]
        let rawText = String(decoding: raw, as: UTF8.self)
        let payloadTexts = file.entries.compactMap(\.payload).map { String(decoding: $0, as: UTF8.self) }
        for text in forbidden {
            #expect(!rawText.contains(text), "Datei enthält \(text)")
            #expect(!payloadTexts.contains { $0.contains(text) }, "Nutzlast enthält \(text)")
        }
        let localIDs = Set(try await device.store.journal(after: 0)
            .filter { JournalMerge.deviceLocalKinds.contains($0.kind) }
            .map(\.recordID))
        #expect(!localIDs.isEmpty)
        #expect(file.entries.allSatisfy { !localIDs.contains($0.recordID) })
    }

    // MARK: Punkt 6

    @Test("Punkt 6: Wiederholter Lauf ohne Änderungen schreibt nichts und übernimmt nichts; unveränderte Dateien werden nicht erneut gelesen")
    func repeatedRunIsQuiet() async throws {
        let files = WP22FolderFiles()
        let foreignName = WP22.fileName(WP22.deviceB)
        files.put(foreignName, WP22.fileData(
            device: WP22.deviceB,
            entries: [WP22.upsert(WP22.area(2, name: "Fremd"), device: WP22.deviceB, time: 7)]
        ))
        let device = WP22Device(WP22.deviceA, files: files)
        try await device.store.apply([.upsert(WP22.area(1, name: "Lokal"))])
        try await device.configure()
        #expect(try await device.store.get(Area.self, id: WP22.area(2, name: "").id)?.name == "Fremd")

        let ownBefore = try #require(files.data(device.fileName))
        let writesBefore = device.folder.writes.count
        let foreignReadsBefore = device.folder.readCount(foreignName)
        #expect(foreignReadsBefore >= 1)
        let journalBefore = try await device.store.journal(after: 0)

        let report = try await device.syncNow()
        let again = try await device.syncNow()

        #expect(report.wroteOwnFile == false)
        #expect(report.merged.applied == 0)
        #expect(report.skippedFiles.isEmpty)
        #expect(again.wroteOwnFile == false)
        #expect(again.merged.applied == 0)
        #expect(device.folder.writes.count == writesBefore)
        #expect(files.data(device.fileName) == ownBefore)
        #expect(device.folder.readCount(foreignName) == foreignReadsBefore)
        #expect(try await device.store.journal(after: 0) == journalBefore)
    }

    // MARK: Punkt 10

    @Test("Punkt 10: Kopie der eigenen Datei ignoriert, fremde Datei unter beliebigem Namen gelesen, andere Endungen nicht gelesen")
    func namesAndCopies() async throws {
        let files = WP22FolderFiles()
        let copyName = "maat-geraet-a Kopie.journal.json"
        let anyName = "beliebig-umbenannt.journal.json"
        let otherNames = ["notiz.txt", "maat-geraet-c.json", "maat-geraet-c.journal.json.bak"]
        // Kopie mit eigener Geräte-ID, aber einem Eintrag, den das lokale Journal nicht kennt.
        files.put(copyName, WP22.fileData(
            device: WP22.deviceA,
            entries: [WP22.upsert(WP22.area(9, name: "Nur in der Kopie"), device: WP22.deviceA, time: 99)]
        ))
        // Fremde Datei unter einem Namen, der zu keinem Gerät passt.
        files.put(anyName, WP22.fileData(
            device: WP22.deviceB,
            entries: [WP22.upsert(WP22.area(2, name: "Von B"), device: WP22.deviceB, time: 8)]
        ))
        for name in otherNames {
            files.put(name, WP22.fileData(
                device: WP22.deviceC,
                entries: [WP22.upsert(WP22.area(3, name: "Andere Endung"), device: WP22.deviceC, time: 9)]
            ))
        }
        let device = WP22Device(WP22.deviceA, files: files)
        try await device.store.apply([.upsert(WP22.area(1, name: "Lokal"))])

        try await device.configure()

        #expect(try await device.store.get(Area.self, id: WP22.area(9, name: "").id) == nil)
        #expect(try await device.store.get(Area.self, id: WP22.area(2, name: "").id)?.name == "Von B")
        #expect(try await device.store.get(Area.self, id: WP22.area(3, name: "").id) == nil)
        for name in otherNames {
            #expect(device.folder.readCount(name) == 0, "\(name) gelesen")
        }
        #expect(device.folder.readCount(anyName) >= 1)
        #expect(device.folder.writes.allSatisfy { $0 == device.fileName })
        #expect(files.data(copyName).flatMap(WP22.decodeFile)?.entries.count == 1)
        let own = try #require(files.ownFile(WP22.deviceA))
        #expect(own.entries.allSatisfy { $0.deviceID == WP22.deviceA })
        #expect(!own.entries.contains { $0.recordID == WP22.area(9, name: "").id })
    }

    // MARK: Punkt 11

    @Test("Punkt 11: Gelöschte eigene Datei wird beim nächsten Lauf vollständig geschrieben")
    func deletedOwnFileIsRewritten() async throws {
        let files = WP22FolderFiles()
        let device = WP22Device(WP22.deviceA, files: files)
        try await device.store.apply([.upsert(WP22.area(1, name: "Eins")), .upsert(WP22.area(2, name: "Zwei"))])
        try await device.configure()

        files.remove(device.fileName)
        let report = try await device.syncNow()

        #expect(report.wroteOwnFile)
        let file = try #require(files.ownFile(WP22.deviceA))
        #expect(WP22.normalized(file.entries) == WP22.normalized(try await WP22.expectedOwnEntries(device.store)))
    }

    @Test("Punkt 11: Unvollständige eigene Datei wird beim nächsten Lauf vollständig geschrieben")
    func incompleteOwnFileIsRewritten() async throws {
        let files = WP22FolderFiles()
        let device = WP22Device(WP22.deviceA, files: files)
        try await device.store.apply([.upsert(WP22.area(1, name: "Eins")), .upsert(WP22.area(2, name: "Zwei"))])
        try await device.store.apply([.upsert(WP22.earmark(1))])
        try await device.configure()

        let complete = try #require(files.ownFile(WP22.deviceA))
        #expect(complete.entries.count == 3)
        files.put(device.fileName, WP22.fileData(device: WP22.deviceA, entries: Array(complete.entries.prefix(1))))

        let report = try await device.syncNow()

        #expect(report.wroteOwnFile)
        let file = try #require(files.ownFile(WP22.deviceA))
        #expect(WP22.normalized(file.entries) == WP22.normalized(try await WP22.expectedOwnEntries(device.store)))
    }

    @Test("Punkt 11 (Festlegung): Unlesbare eigene Datei gilt als unvollständig und wird neu geschrieben, ohne Fehlzustand")
    func unreadableOwnFileIsRewritten() async throws {
        let files = WP22FolderFiles()
        let device = WP22Device(WP22.deviceA, files: files)
        try await device.store.apply([.upsert(WP22.area(1, name: "Eins"))])
        try await device.configure()

        files.put(device.fileName, Data("{\"format\":1,\"deviceID\":\"geraet-a\",\"entries\":[{\"kaputt".utf8))
        let report = try await device.syncNow()

        #expect(report.wroteOwnFile)
        #expect(!WP22.isFailed(await device.service.state()))
        let file = try #require(files.ownFile(WP22.deviceA))
        #expect(WP22.normalized(file.entries) == WP22.normalized(try await WP22.expectedOwnEntries(device.store)))
    }

    // MARK: Punkt 14

    @Test("Punkt 14: setFolder speichert Lesezeichen (Base64) und Namen; ein neuer Dienst ist nach start() konfiguriert und läuft")
    func setFolderPersistsAndRestarts() async throws {
        let files = WP22FolderFiles()
        let first = WP22Device(WP22.deviceA, files: files)
        try await first.store.apply([.upsert(WP22.area(1, name: "Eins"))])
        try await first.configure()

        #expect(await first.service.folderName() == WP22.folderName)
        #expect(first.folder.useCalls.contains(WP22.bookmark))
        let bookmarks = try await WP22.setting(first.store, key: WP22.bookmarkKey)
        let names = try await WP22.setting(first.store, key: WP22.nameKey)
        #expect(bookmarks.map(\.value) == [WP22.bookmark.base64EncodedString()])
        #expect(names.map(\.value) == [WP22.folderName])

        // Neuer Dienst über demselben Speicher, neue Fälschung über demselben Ordnerinhalt.
        let second = WP22Device(WP22.deviceA, files: files, store: first.store)
        await second.service.start()
        #expect(await second.waitForQuiet(lists: 1), "start() führt einen Lauf aus")
        #expect(second.folder.useCalls.contains(WP22.bookmark))
        #expect(await second.service.folderName() == WP22.folderName)
        let state = await second.service.state()
        #expect(state != .notConfigured)
        #expect(!WP22.isFailed(state))
        await second.service.stop()
    }

    @Test("Punkt 14: clearFolder führt zu notConfigured, entfernt beide Einstellungen und lässt die Dateien liegen")
    func clearFolderKeepsFiles() async throws {
        let files = WP22FolderFiles()
        let device = WP22Device(WP22.deviceA, files: files)
        try await device.store.apply([.upsert(WP22.area(1, name: "Eins"))])
        try await device.configure()
        let ownBefore = try #require(files.data(device.fileName))
        let writesBefore = device.folder.writes.count

        try await device.service.clearFolder()

        #expect(await device.service.state() == .notConfigured)
        #expect(await device.service.folderName() == nil)
        #expect(try await WP22.setting(device.store, key: WP22.bookmarkKey).isEmpty)
        #expect(try await WP22.setting(device.store, key: WP22.nameKey).isEmpty)
        #expect(files.data(device.fileName) == ownBefore)
        #expect(device.folder.writes.count == writesBefore)
        let error = await WP22.thrownError { _ = try await device.service.syncNow() }
        #expect(error.map(WP22.isUnavailable) == true)
        #expect(try await device.store.get(Area.self, id: WP22.area(1, name: "").id)?.name == "Eins")

        // Ein neuer Dienst über demselben Speicher bleibt nach start() unkonfiguriert.
        let restarted = WP22Device(WP22.deviceA, files: files, store: device.store)
        await restarted.service.start()
        await WP22.pause(.milliseconds(200))
        #expect(await restarted.service.state() == .notConfigured)
        #expect(restarted.folder.listCount == 0)
        await restarted.service.stop()
    }

    // MARK: Punkt 15

    @Test("Punkt 15: Ein erneuertes Lesezeichen aus use(bookmark:) wird gespeichert (setFolder und start)")
    func renewedBookmarkIsStored() async throws {
        let files = WP22FolderFiles()
        let device = WP22Device(WP22.deviceA, files: files)
        device.folder.renew(WP22.bookmark, to: WP22.renewedBookmark)

        try await device.service.setFolder(bookmark: WP22.bookmark, displayName: WP22.folderName)
        #expect(await device.waitForQuiet())
        #expect(try await WP22.setting(device.store, key: WP22.bookmarkKey).map(\.value)
            == [WP22.renewedBookmark.base64EncodedString()])

        // Beim Start: gespeichertes Lesezeichen wird erneut gemeldet als veraltet.
        let newer = Data("wp22-synth-lesezeichen-dritte".utf8)
        let restarted = WP22Device(WP22.deviceA, files: files, store: device.store)
        restarted.folder.renew(WP22.renewedBookmark, to: newer)
        await restarted.service.start()
        #expect(await restarted.waitForQuiet())
        #expect(restarted.folder.useCalls.contains(WP22.renewedBookmark))
        #expect(await WP22.eventually {
            (try? await WP22.setting(device.store, key: WP22.bookmarkKey).map(\.value)) == [newer.base64EncodedString()]
        })
        await restarted.service.stop()
        #expect(await restarted.service.folderName() == WP22.folderName)
    }

    // MARK: Punkt 20

    @Test("Punkt 20: DisabledSync ist notConfigured; setFolder und syncNow werfen unavailable")
    func disabledSync() async throws {
        let sync: any SyncControlling = DisabledSync()
        #expect(await sync.state() == .notConfigured)
        #expect(await sync.folderName() == nil)
        let setError = await WP22.thrownError {
            try await sync.setFolder(bookmark: WP22.bookmark, displayName: WP22.folderName)
        }
        #expect(setError.map(WP22.isUnavailable) == true)
        let syncError = await WP22.thrownError { _ = try await sync.syncNow() }
        #expect(syncError.map(WP22.isUnavailable) == true)
        #expect(await sync.state() == .notConfigured)
    }
}
