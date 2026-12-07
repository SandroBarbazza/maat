import Foundation
import Testing
import MaatCore
import MaatFakes
import MaatUI

@Suite("WP_0020 Querschnitt: Schätzung, ohne Modell, kein echter Zugriff")
@MainActor
struct WP0020CrossCuttingTests {
    // 11: 60 Minuten geschätzt, 35 gebucht → Rest 25; Rest auf 60 gesetzt → Schätzung 95; die
    // gebuchte Zeit bleibt 35.
    @Test("11 Schätzung im Zusammenspiel", .timeLimit(.minutes(1)))
    func estimateInterplay() async throws {
        let world = try await WP0020World.make()
        await world.expectNoModel()
        let taskID = try await world.task("Referat vorbereiten", list: WP0020World.studyList.id, estimate: 60)
        try await world.book(taskID, minutes: 35)
        var snapshot = try await world.load()
        var item = try WP0020World.item(taskID, in: snapshot)
        #expect(item.estimateMinutes == 60)
        #expect(item.bookedSeconds == 35 * 60)

        // Rest in der Timer-Leiste der aktiven Aufgabe.
        let bar = TimerBarModel(environment: world.environment, navigation: world.navigation)
        bar.apply(snapshot)
        await bar.startOn(taskID, usePlannedMinutes: false)
        #expect(bar.errorMessage == nil)
        bar.apply(try await world.load())
        #expect(bar.remainingMinutes(at: world.clock.now()) == 25)

        await bar.setRemaining(minutes: 60)
        #expect(bar.errorMessage == nil)
        snapshot = try await world.load()
        item = try WP0020World.item(taskID, in: snapshot)
        #expect(item.estimateMinutes == 95)
        #expect(item.bookedSeconds == 35 * 60)
    }

    // P10, Teil «ohne Modell»: die Szenarien laufen mit `ChatAvailability.notConfigured`; jedes
    // Szenario prüft das über `expectNoModel()`. Hier zusätzlich: Schreiben und Laden ohne Modell
    // erreichen weder Anbieter noch Fabrik.
    @Test("P10 ohne Modell bedienbar", .timeLimit(.minutes(1)))
    func usableWithoutModel() async throws {
        let world = try await WP0020World.make()
        #expect(await world.environment.chat.availability() == .notConfigured)
        let taskID = try await world.task("Ohne Modell", list: WP0020World.inbox.id)
        let snapshot = try await world.load()
        let kanban = KanbanModel(environment: world.environment, navigation: world.navigation)
        kanban.apply(snapshot)
        await kanban.toggleCompleted(taskID)
        #expect(kanban.errorMessage == nil)
        try await world.load()
        #expect(await world.storedReminders(titled: "Ohne Modell").first?.isCompleted == true)
        #expect(await world.environment.chat.availability() == .notConfigured)
        #expect(world.provider.requests().isEmpty)
        #expect(world.providerFactory.makeCount == 0)
        #expect(await world.credentials.accounts().isEmpty)
    }

    // 12: Kein Szenario erzeugt echte Adapter oder einen Store mit Datei. Das Test-Target kennt die
    // Adaptermodule nicht; zusätzlich durchsucht dieser Test die Quelltexte dieses Ordners.
    @Test("12 Kein echter Zugriff")
    func noRealAccess() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        // Dazu die Dienstseite des MCP-Wegs in MaatMCPTests/WP_0020, sofern vorhanden.
        let mcpFolder = folder.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("MaatMCPTests", isDirectory: true)
            .appendingPathComponent("WP_0020", isDirectory: true)
        var files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        if FileManager.default.fileExists(atPath: mcpFolder.path) {
            files += try FileManager.default.contentsOfDirectory(at: mcpFolder, includingPropertiesForKeys: nil)
        }
        files = files.filter { $0.pathExtension == "swift" }
        #expect(files.count >= 6)
        let forbidden = [
            "EventKit" + "AppleData",
            "SecItem" + "KeychainAPI",
            "URLSession" + "Transport",
            "Loopback" + "HTTPListener",
            "SwiftData" + "MaatStore",
            "Keychain" + "CredentialStore",
            "Model" + "Container(",
            "import " + "MaatApple",
            "import " + "MaatKeychain",
            "import " + "MaatPersistence",
            "import " + "MaatProviders",
            "import " + "EventKit",
        ]
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            for token in forbidden {
                #expect(!text.contains(token), "\(file.lastPathComponent) enthält \(token)")
            }
        }
    }
}
