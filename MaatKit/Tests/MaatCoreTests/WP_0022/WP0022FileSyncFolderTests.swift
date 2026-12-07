import Foundation
import Testing
import MaatCore

/// v1/WP_0022, Punkte 21–22: `FileSyncFolder` auf selbst angelegten Unterordnern von
/// `FileManager.default.temporaryDirectory`. Kein anderer Ordner, keine echten Nutzerdaten.
/// Das Lesezeichen entsteht mit `URL.bookmarkData()` (Vorgabeoptionen; Koordinator-Festlegung).
@Suite("WP_0022 FileSyncFolder auf temporären Ordnern", .timeLimit(.minutes(1)))
struct WP0022FileSyncFolderTests {
    /// Legt einen eigenen temporären Ordner an und entfernt ihn danach.
    private func withTemporaryFolder(_ body: (URL) async throws -> Void) async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("maat-wp0022-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        try await body(folder)
    }

    private func payload(_ text: String) -> Data {
        Data(text.utf8)
    }

    // MARK: Punkt 21

    @Test("Punkt 21: write, list und read im Rundlauf; list nennt nur .journal.json mit Grösse und Datum; write ersetzt vollständig")
    func roundTrip() async throws {
        try await withTemporaryFolder { folderURL in
            let access = FileSyncFolder()
            _ = try await access.use(bookmark: try folderURL.bookmarkData())

            let name = "maat-geraet-synth.journal.json"
            let first = payload("{\"synthetisch\":\"erster Inhalt mit etwas mehr Text\"}")
            try await access.write(name, first)
            #expect(try Data(contentsOf: folderURL.appendingPathComponent(name)) == first)

            // Von aussen angelegte Dateien: eine weitere Journaldatei und Dateien anderer Endung.
            let external = "fremd-beliebig.journal.json"
            let externalData = payload("{\"synthetisch\":\"fremd\"}")
            try externalData.write(to: folderURL.appendingPathComponent(external))
            try payload("notiz").write(to: folderURL.appendingPathComponent("notiz.txt"))
            try payload("{}").write(to: folderURL.appendingPathComponent("maat-geraet-x.json"))
            try payload("{}").write(to: folderURL.appendingPathComponent("maat-geraet-y.journal.json.bak"))

            let listed = try await access.list()
            #expect(Set(listed.map(\.name)) == [name, external])
            #expect(listed.count == 2)
            let info = try #require(listed.first { $0.name == name })
            #expect(info.size == first.count)
            #expect(listed.first { $0.name == external }?.size == externalData.count)
            let attributes = try FileManager.default.attributesOfItem(atPath: folderURL.appendingPathComponent(name).path)
            let modified = try #require(attributes[.modificationDate] as? Date)
            #expect(abs(info.modifiedAt.timeIntervalSince(modified)) < 2)

            #expect(try await access.read(name) == first)
            #expect(try await access.read(external) == externalData)

            let shorter = payload("{\"k\":1}")
            #expect(shorter.count < first.count)
            try await access.write(name, shorter)
            #expect(try await access.read(name) == shorter)
            #expect(try Data(contentsOf: folderURL.appendingPathComponent(name)) == shorter)
            let relisted = try await access.list()
            #expect(relisted.first { $0.name == name }?.size == shorter.count)
            #expect(Set(relisted.map(\.name)) == [name, external])
        }
    }

    // MARK: Punkt 22

    @Test("Punkt 22: Ohne Lesezeichen werfen alle Operationen unavailable")
    func withoutBookmarkUnavailable() async throws {
        let fresh = FileSyncFolder()
        let listError = await WP22.thrownError { _ = try await fresh.list() }
        let readError = await WP22.thrownError { _ = try await fresh.read("maat-geraet-synth.journal.json") }
        let writeError = await WP22.thrownError { try await fresh.write("maat-geraet-synth.journal.json", Data("x".utf8)) }
        #expect(listError.map(WP22.isUnavailable) == true)
        #expect(readError.map(WP22.isUnavailable) == true)
        #expect(writeError.map(WP22.isUnavailable) == true)

        let cleared = FileSyncFolder()
        #expect(try await cleared.use(bookmark: nil) == nil)
        let clearedList = await WP22.thrownError { _ = try await cleared.list() }
        #expect(clearedList.map(WP22.isUnavailable) == true)
    }

    @Test("Punkt 22: Nach use(bookmark: nil) ist kein Ordner mehr gewählt")
    func clearingBookmark() async throws {
        try await withTemporaryFolder { folderURL in
            let access = FileSyncFolder()
            _ = try await access.use(bookmark: try folderURL.bookmarkData())
            _ = try await access.list()
            _ = try await access.use(bookmark: nil)
            let listError = await WP22.thrownError { _ = try await access.list() }
            let writeError = await WP22.thrownError { try await access.write("maat-geraet-synth.journal.json", Data("x".utf8)) }
            #expect(listError.map(WP22.isUnavailable) == true)
            #expect(writeError.map(WP22.isUnavailable) == true)
            #expect(!FileManager.default.fileExists(atPath: folderURL.appendingPathComponent("maat-geraet-synth.journal.json").path))
        }
    }

    @Test("Punkt 22: Namen mit / oder .. werfen invalidInput und schreiben nichts ausserhalb")
    func invalidNames() async throws {
        try await withTemporaryFolder { folderURL in
            let access = FileSyncFolder()
            _ = try await access.use(bookmark: try folderURL.bookmarkData())
            let escape = "maat-wp0022-ausbruch-\(UUID().uuidString).journal.json"
            let parent = folderURL.deletingLastPathComponent()

            let writeUp = await WP22.thrownError { try await access.write("../\(escape)", Data("x".utf8)) }
            let writeSub = await WP22.thrownError { try await access.write("unter/\(escape)", Data("x".utf8)) }
            let readUp = await WP22.thrownError { _ = try await access.read("../\(escape)") }
            let readDots = await WP22.thrownError { _ = try await access.read("..") }
            let readSlash = await WP22.thrownError { _ = try await access.read("unter/\(escape)") }
            for error in [writeUp, writeSub, readUp, readDots, readSlash] {
                #expect(error.map(WP22.isInvalidInput) == true)
            }
            #expect(!FileManager.default.fileExists(atPath: parent.appendingPathComponent(escape).path))
            #expect(try FileManager.default.contentsOfDirectory(atPath: folderURL.path).isEmpty)
        }
    }

    @Test("Punkt 22: Entfernter Ordner: Fehler ohne Abbruch")
    func removedFolder() async throws {
        let folderURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("maat-wp0022-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folderURL) }
        let access = FileSyncFolder()
        _ = try await access.use(bookmark: try folderURL.bookmarkData())
        try await access.write("maat-geraet-synth.journal.json", Data("{}".utf8))
        try FileManager.default.removeItem(at: folderURL)

        let listError = await WP22.thrownError { _ = try await access.list() }
        let readError = await WP22.thrownError { _ = try await access.read("maat-geraet-synth.journal.json") }
        #expect(listError != nil)
        #expect(readError != nil)
    }
}
