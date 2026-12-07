import Foundation
import Testing
import MaatCore
import MaatFakes

/// v1/WP_0022, Punkte 8, 9, 12, 13, 19: Der Transport erweitert nichts, übersteht fehlerhafte Dateien
/// und Ordnerfehler und verrät keine Journalinhalte.
@Suite("WP_0022 Robustheit und Grenzen des Abgleichs", .timeLimit(.minutes(1)))
struct WP0022RobustnessTests {
    // MARK: Punkt 8

    @Test("Punkt 8: Fremde weiter gefasste Freigabe und andere gerätegebundene Arten werden nicht übernommen")
    func foreignDeviceLocalKindsRejected() async throws {
        let files = WP22FolderFiles()
        let device = WP22Device(WP22.deviceA, files: files)
        let narrow = WP22.policy(wide: false)
        try await device.store.apply([.upsert(narrow)])
        try await device.configure()
        let bookmarksBefore = try await WP22.setting(device.store, key: WP22.bookmarkKey)
        let namesBefore = try await WP22.setting(device.store, key: WP22.nameKey)

        let foreignBookmark = Data("wp22-fremdes-lesezeichen".utf8)
        var foreign: [ChangeEntry] = [
            WP22.upsert(WP22.policy(wide: true), device: WP22.deviceB, time: 1_000),
            WP22.upsert(AppSetting(id: WP22.id(1, group: 0xC1), key: WP22.bookmarkKey, value: foreignBookmark.base64EncodedString()),
                        device: WP22.deviceB, time: 1_001),
            WP22.upsert(AppSetting(id: WP22.id(2, group: 0xC1), key: WP22.nameKey, value: "Fremder Ordner"),
                        device: WP22.deviceB, time: 1_002),
            WP22.upsert(WP22.area(5, name: "Von B"), device: WP22.deviceB, time: 1_003),
        ]
        for (offset, record) in WP22.deviceLocalRecords(group: 0xB0, marker: "FremdWP22").enumerated() {
            foreign.append(WP22.upsertAny(record, device: WP22.deviceB, time: 1_010 + Int64(offset)))
        }
        foreign.append(ChangeEntry(
            sequence: 2_000, kind: .accessPolicy, recordID: ModelAccessPolicy.singletonID, isDelete: true,
            changedAt: WP22.base, deviceID: WP22.deviceB, logicalTime: 2_000
        ))
        files.put(WP22.fileName(WP22.deviceB), WP22.fileData(device: WP22.deviceB, entries: foreign))

        _ = try await device.syncNow()
        _ = try await device.syncNow()

        // Die Datei wurde verarbeitet (Bereich übernommen), aber nichts Gerätegebundenes.
        #expect(try await device.store.get(Area.self, id: WP22.area(5, name: "").id)?.name == "Von B")
        #expect(try await device.store.all(ModelAccessPolicy.self) == [narrow])
        #expect(try await device.store.all(Proposal.self).isEmpty)
        #expect(try await device.store.all(ProviderConfig.self).isEmpty)
        #expect(try await device.store.all(Conversation.self).isEmpty)
        #expect(try await device.store.all(ChatMessage.self).isEmpty)
        let settings = try await device.store.all(AppSetting.self)
        #expect(!settings.contains { $0.key == "synth.einstellung" })
        #expect(try await WP22.setting(device.store, key: WP22.bookmarkKey) == bookmarksBefore)
        #expect(try await WP22.setting(device.store, key: WP22.nameKey) == namesBefore)
        #expect(await device.service.folderName() == WP22.folderName)
        #expect(!device.folder.useCalls.contains(foreignBookmark))
        let journal = try await device.store.journal(after: 0)
        #expect(!journal.contains { $0.deviceID == WP22.deviceB && JournalMerge.deviceLocalKinds.contains($0.kind) })
        let own = try #require(files.ownFile(WP22.deviceA))
        #expect(own.entries.allSatisfy { !JournalMerge.deviceLocalKinds.contains($0.kind) && $0.deviceID == WP22.deviceA })
    }

    // MARK: Punkt 9

    @Test("Punkt 9: Höheres Format, unlesbarer Inhalt und Übergrösse werden übersprungen und genannt; die übrigen Dateien wirken; nächster Lauf versucht erneut")
    func badFilesAreSkipped() async throws {
        let files = WP22FolderFiles()
        let device = WP22Device(WP22.deviceA, files: files)
        try await device.store.apply([.upsert(WP22.area(1, name: "Lokal"))])
        try await device.configure()

        let newer = "neueres-format.journal.json"
        let broken = "kaputt.journal.json"
        let large = "gross.journal.json"
        let good = "gut.journal.json"
        files.put(newer, WP22.fileData(
            device: WP22.deviceC,
            entries: [WP22.upsert(WP22.area(3, name: "Aus neuem Format"), device: WP22.deviceC, time: 30)],
            format: SyncFile.currentFormat + 1
        ))
        files.put(broken, Data("{ \"format\": 1, \"deviceID\": \"geraet-d\", \"entries\": [ nicht json".utf8))
        files.put(large, WP22.fileData(
            device: WP22.deviceB,
            entries: [WP22.upsert(WP22.area(4, name: "Aus grosser Datei"), device: WP22.deviceB, time: 40)]
        ))
        files.setReportedSize(large, WP22.sizeLimit + 1)
        files.put(good, WP22.fileData(
            device: "geraet-e",
            entries: [WP22.upsert(WP22.area(6, name: "Aus guter Datei"), device: "geraet-e", time: 60)]
        ))
        let journalBefore = try await device.store.journal(after: 0)

        let report = try await device.syncNow()

        #expect(Set(report.skippedFiles) == [newer, broken, large])
        #expect(report.skippedFiles.count == 3)
        #expect(report.merged.applied == 1)
        #expect(device.folder.readCount(large) == 0, "Datei über der Grenze darf nicht gelesen werden")
        #expect(try await device.store.get(Area.self, id: WP22.area(6, name: "").id)?.name == "Aus guter Datei")
        #expect(try await device.store.get(Area.self, id: WP22.area(3, name: "").id) == nil)
        #expect(try await device.store.get(Area.self, id: WP22.area(4, name: "").id) == nil)
        let journalAfter = try await device.store.journal(after: 0)
        #expect(journalAfter.count == journalBefore.count + 1)
        #expect(Array(journalAfter.prefix(journalBefore.count)) == journalBefore)
        #expect(!WP22.isFailed(await device.service.state()))
        #expect(files.ownFile(WP22.deviceA) != nil)

        // Nächster Lauf: die unveränderten Dateien werden erneut übersprungen und genannt.
        let second = try await device.syncNow()
        #expect(Set(second.skippedFiles) == [newer, broken, large])
        #expect(device.folder.readCount(large) == 0)

        // Nach der Reparatur werden sie verarbeitet.
        files.put(newer, WP22.fileData(
            device: WP22.deviceC,
            entries: [WP22.upsert(WP22.area(3, name: "Aus neuem Format"), device: WP22.deviceC, time: 30)]
        ))
        files.put(broken, WP22.fileData(
            device: "geraet-d",
            entries: [WP22.upsert(WP22.area(7, name: "Repariert"), device: "geraet-d", time: 70)]
        ))
        files.setReportedSize(large, nil)
        let third = try await device.syncNow()
        #expect(third.skippedFiles.isEmpty)
        #expect(third.merged.applied == 3)
        #expect(try await device.store.get(Area.self, id: WP22.area(3, name: "").id) != nil)
        #expect(try await device.store.get(Area.self, id: WP22.area(4, name: "").id) != nil)
        #expect(try await device.store.get(Area.self, id: WP22.area(7, name: "").id) != nil)
    }

    @Test("Punkt 9 (Festlegung): Lesefehler einer fremden Datei überspringt nur diese Datei")
    func foreignReadErrorSkipsFile() async throws {
        let files = WP22FolderFiles()
        let device = WP22Device(WP22.deviceA, files: files)
        try await device.configure()
        let failing = WP22.fileName(WP22.deviceB)
        let good = WP22.fileName(WP22.deviceC)
        files.put(failing, WP22.fileData(
            device: WP22.deviceB,
            entries: [WP22.upsert(WP22.area(2, name: "Von B"), device: WP22.deviceB, time: 20)]
        ))
        files.put(good, WP22.fileData(
            device: WP22.deviceC,
            entries: [WP22.upsert(WP22.area(3, name: "Von C"), device: WP22.deviceC, time: 30)]
        ))
        device.folder.failRead(failing, WP22FolderError("synthetischer Lesefehler"))

        let report = try await device.syncNow()

        #expect(report.skippedFiles == [failing])
        #expect(try await device.store.get(Area.self, id: WP22.area(3, name: "").id) != nil)
        #expect(try await device.store.get(Area.self, id: WP22.area(2, name: "").id) == nil)
        #expect(!WP22.isFailed(await device.service.state()))

        device.folder.failRead(failing, nil)
        let next = try await device.syncNow()
        #expect(next.skippedFiles.isEmpty)
        #expect(try await device.store.get(Area.self, id: WP22.area(2, name: "").id) != nil)
    }

    // MARK: Punkt 12

    @Test("Punkt 12: Fehler bei list: failed mit Text, syncNow wirft, Speicher unverändert; der nächste Lauf holt alles nach")
    func listFailure() async throws {
        let files = WP22FolderFiles()
        let device = WP22Device(WP22.deviceA, files: files)
        try await device.store.apply([.upsert(WP22.area(1, name: "Eins"))])
        try await device.configure()
        let ownBefore = try #require(files.data(device.fileName))

        try await device.store.apply([.upsert(WP22.area(2, name: "Neu lokal"))])
        files.put(WP22.fileName(WP22.deviceB), WP22.fileData(
            device: WP22.deviceB,
            entries: [WP22.upsert(WP22.area(5, name: "Von B"), device: WP22.deviceB, time: 50)]
        ))
        let journalBefore = try await device.store.journal(after: 0)
        let readsBefore = device.folder.reads.count
        let writesBefore = device.folder.writes.count
        device.folder.failList(WP22FolderError())

        let error = await WP22.thrownError { _ = try await device.service.syncNow() }
        #expect(error != nil)
        let state = await device.service.state()
        let text = try #require(WP22.failureText(state))
        #expect(!text.isEmpty)
        #expect(try await device.store.journal(after: 0) == journalBefore)
        #expect(try await device.store.all(Area.self).count == 2)
        #expect(device.folder.reads.count == readsBefore)
        #expect(device.folder.writes.count == writesBefore)
        #expect(files.data(device.fileName) == ownBefore)

        device.folder.failList(nil)
        let report = try await device.syncNow()
        #expect(report.wroteOwnFile)
        #expect(report.merged.applied == 1)
        #expect(try await device.store.get(Area.self, id: WP22.area(5, name: "").id)?.name == "Von B")
        let own = try #require(files.ownFile(WP22.deviceA))
        #expect(WP22.normalized(own.entries) == WP22.normalized(try await WP22.expectedOwnEntries(device.store)))
        #expect(await device.service.state() == .idle(lastRun: device.clock.now()))
    }

    @Test("Punkt 12: Fehler bei write: failed mit Text, syncNow wirft, Speicher gültig; der nächste Lauf schreibt vollständig")
    func writeFailure() async throws {
        let files = WP22FolderFiles()
        let device = WP22Device(WP22.deviceA, files: files)
        try await device.store.apply([.upsert(WP22.area(1, name: "Eins"))])
        try await device.configure()
        let ownBefore = try #require(files.data(device.fileName))

        try await device.store.apply([.upsert(WP22.area(2, name: "Neu lokal"))])
        let journalBefore = try await device.store.journal(after: 0)
        device.folder.failWrite(WP22FolderError())

        let error = await WP22.thrownError { _ = try await device.service.syncNow() }
        #expect(error != nil)
        let text = try #require(WP22.failureText(await device.service.state()))
        #expect(!text.isEmpty)
        #expect(try await device.store.journal(after: 0) == journalBefore)
        #expect(try await device.store.get(Area.self, id: WP22.area(2, name: "").id)?.name == "Neu lokal")
        #expect(files.data(device.fileName) == ownBefore)

        device.folder.failWrite(nil)
        let report = try await device.syncNow()
        #expect(report.wroteOwnFile)
        let own = try #require(files.ownFile(WP22.deviceA))
        #expect(WP22.normalized(own.entries) == WP22.normalized(try await WP22.expectedOwnEntries(device.store)))
        #expect(own.entries.count == 2)
        #expect(!WP22.isFailed(await device.service.state()))
    }

    @Test("Punkt 12: Fehler beim Lesen der veränderten eigenen Datei: failed, syncNow wirft; der nächste Lauf schreibt vollständig")
    func ownReadFailure() async throws {
        let files = WP22FolderFiles()
        let device = WP22Device(WP22.deviceA, files: files)
        try await device.store.apply([.upsert(WP22.area(1, name: "Eins")), .upsert(WP22.area(2, name: "Zwei"))])
        try await device.configure()
        let complete = try #require(files.ownFile(WP22.deviceA))
        files.put(device.fileName, WP22.fileData(device: WP22.deviceA, entries: Array(complete.entries.prefix(1))))
        let journalBefore = try await device.store.journal(after: 0)
        device.folder.failRead(device.fileName, WP22FolderError())

        let error = await WP22.thrownError { _ = try await device.service.syncNow() }
        #expect(error != nil)
        let text = try #require(WP22.failureText(await device.service.state()))
        #expect(!text.isEmpty)
        #expect(try await device.store.journal(after: 0) == journalBefore)

        device.folder.failRead(device.fileName, nil)
        let report = try await device.syncNow()
        #expect(report.wroteOwnFile)
        #expect(files.ownFile(WP22.deviceA)?.entries.count == 2)
    }

    // MARK: Punkt 13

    @Test("Punkt 13: Fehler der Zusammenführung: failed, kein Teilstand; der nächste Lauf wiederholt")
    func mergeFailure() async throws {
        let files = WP22FolderFiles()
        let device = WP22Device(WP22.deviceA, files: files)
        try await device.store.apply([.upsert(WP22.area(1, name: "Eins"))])
        try await device.configure()

        files.put(WP22.fileName(WP22.deviceB), WP22.fileData(
            device: WP22.deviceB,
            entries: [
                WP22.upsert(WP22.area(5, name: "Von B"), device: WP22.deviceB, time: 50),
                WP22.upsert(WP22.earmark(5), device: WP22.deviceB, time: 51),
            ]
        ))
        files.put(WP22.fileName(WP22.deviceC), WP22.fileData(
            device: WP22.deviceC,
            entries: [WP22.upsert(WP22.area(6, name: "Von C"), device: WP22.deviceC, time: 60)]
        ))
        let journalBefore = try await device.store.journal(after: 0)
        await device.store.setNextApplyError("synthetischer Speicherfehler")

        let error = await WP22.thrownError { _ = try await device.service.syncNow() }
        #expect(error != nil)
        let text = try #require(WP22.failureText(await device.service.state()))
        #expect(!text.isEmpty)
        #expect(try await device.store.journal(after: 0) == journalBefore)
        #expect(try await device.store.get(Area.self, id: WP22.area(5, name: "").id) == nil)
        #expect(try await device.store.get(Area.self, id: WP22.area(6, name: "").id) == nil)
        #expect(try await device.store.all(Earmark.self).isEmpty)

        // Der nächste Lauf liest die (unveränderten) Dateien erneut und führt zusammen.
        let report = try await device.syncNow()
        #expect(report.merged.applied == 3)
        #expect(try await device.store.get(Area.self, id: WP22.area(5, name: "").id)?.name == "Von B")
        #expect(try await device.store.get(Area.self, id: WP22.area(6, name: "").id)?.name == "Von C")
        #expect(try await device.store.all(Earmark.self) == [WP22.earmark(5)])
        #expect(await device.service.state() == .idle(lastRun: device.clock.now()))
    }

    // MARK: Punkt 19

    @Test("Punkt 19: Zustände, Fehlertexte, geworfene Fehler und übersprungene Namen enthalten keine Titel oder Nutzlasten")
    func noJournalContentInStatesOrErrors() async throws {
        let ownSecret = "Geheimtitel-Zebra-4711"
        let foreignSecret = "Geheimtitel-Okapi-0815"
        let brokenSecret = "Geheimtitel-Gnu-1234"
        let newerSecret = "Geheimtitel-Tapir-5678"

        let files = WP22FolderFiles()
        let device = WP22Device(WP22.deviceA, files: files)
        try await device.store.apply([.upsert(WP22.area(1, name: ownSecret))])
        let (log, task) = await device.subscribe()
        defer { task.cancel() }
        try await device.configure()

        let foreignEntries = [WP22.upsert(WP22.area(2, name: foreignSecret), device: WP22.deviceB, time: 20)]
        files.put(WP22.fileName(WP22.deviceB), WP22.fileData(device: WP22.deviceB, entries: foreignEntries))
        // Gültiges JSON mit ungültiger Art: Dekodierfehler nennen den ungültigen Wert.
        let brokenJSON = """
        {"format":1,"deviceID":"geraet-c","entries":[{"sequence":1,"kind":"\(brokenSecret)","recordID":"22A00000-0000-4000-8000-000000000009","isDelete":false,"changedAt":0,"deviceID":"geraet-c","logicalTime":1}]}
        """
        files.put("unlesbar.journal.json", Data(brokenJSON.utf8))
        files.put("zukunft.journal.json", WP22.fileData(
            device: "geraet-f",
            entries: [WP22.upsert(WP22.area(8, name: newerSecret), device: "geraet-f", time: 80)],
            format: 7
        ))

        var observed: [SyncState] = []
        var errorTexts: [String] = []
        var skipped: [String] = []

        let first = try await device.syncNow()
        skipped += first.skippedFiles
        observed.append(await device.service.state())

        // Schreibfehler (lokale Änderung erzwingt Schreiben).
        try await device.store.apply([.upsert(WP22.area(3, name: ownSecret + "-zwei"))])
        device.folder.failWrite(WP22FolderError())
        if let error = await WP22.thrownError({ _ = try await device.service.syncNow() }) {
            errorTexts.append(String(describing: error))
            errorTexts.append(error.localizedDescription)
        }
        observed.append(await device.service.state())
        device.folder.failWrite(nil)

        // Lesefehler der veränderten eigenen Datei, deren Inhalt Titel enthält.
        _ = try await device.syncNow()
        let complete = try #require(files.ownFile(WP22.deviceA))
        files.put(device.fileName, WP22.fileData(device: WP22.deviceA, entries: Array(complete.entries.prefix(1))))
        device.folder.failRead(device.fileName, WP22FolderError())
        if let error = await WP22.thrownError({ _ = try await device.service.syncNow() }) {
            errorTexts.append(String(describing: error))
        }
        observed.append(await device.service.state())
        device.folder.failRead(device.fileName, nil)

        // Fehler der Zusammenführung mit einer neuen fremden Datei.
        files.put(WP22.fileName(WP22.deviceC), WP22.fileData(
            device: WP22.deviceC,
            entries: [WP22.upsert(WP22.area(9, name: foreignSecret + "-c"), device: WP22.deviceC, time: 90)]
        ))
        await device.store.setNextApplyError("synthetischer Speicherfehler")
        if let error = await WP22.thrownError({ _ = try await device.service.syncNow() }) {
            errorTexts.append(String(describing: error))
        }
        observed.append(await device.service.state())

        let last = try await device.syncNow()
        skipped += last.skippedFiles
        observed.append(await device.service.state())
        #expect(await WP22.eventually { log.states.count >= 2 })
        observed += log.states

        #expect(observed.contains(where: WP22.isFailed))
        var forbidden = [ownSecret, foreignSecret, brokenSecret, newerSecret]
        var payloads = try await device.store.journal(after: 0).compactMap(\.payload)
        payloads += foreignEntries.compactMap(\.payload)
        for payload in payloads {
            forbidden.append(payload.base64EncodedString())
            forbidden.append(String(decoding: payload, as: UTF8.self))
        }
        let texts = observed.compactMap(WP22.failureText) + errorTexts + skipped
        for text in texts {
            for secret in forbidden {
                #expect(!text.contains(secret), "Text enthält Journalinhalt")
            }
        }
        #expect(Set(skipped).isSubset(of: ["unlesbar.journal.json", "zukunft.journal.json"]))
        #expect(Set(first.skippedFiles) == ["unlesbar.journal.json", "zukunft.journal.json"])
    }
}
