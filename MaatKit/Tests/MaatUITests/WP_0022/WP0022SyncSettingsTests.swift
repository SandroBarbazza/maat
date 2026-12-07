import Foundation
import Testing
import MaatCore
import MaatFakes
import MaatUI

/// v1/WP_0022, Punkte 23–26: `SyncSettingsModel` mit eigenem Double für `SyncControlling`,
/// `AppEnvironment.sync` mit Vorgabewert. Kein Dateisystem: Lesezeichen kommen aus einer Fälschung.
@Suite("WP_0022 SyncSettingsModel", .timeLimit(.minutes(1)))
@MainActor
struct WP0022SyncSettingsTests {
    private let folderURL = URL(fileURLWithPath: "/synth/wp22/Abgleich-Ordner", isDirectory: true)

    private func makeModel(_ env: WP22UIEnvironment, maker: WP22BookmarkMaker = WP22BookmarkMaker()) -> SyncSettingsModel {
        SyncSettingsModel(environment: env.environment, makeBookmark: maker.function)
    }

    // MARK: Punkt 23

    @Test("Punkt 23: load übernimmt Zustand und Ordnername aus dem Dienst")
    func loadReadsService() async {
        let env = WP22UIEnvironment()
        let lastRun = UIFixtures.referenceDate.addingTimeInterval(-90)
        env.sync.stateValue = .idle(lastRun: lastRun)
        env.sync.folderNameValue = "Synth-Ordner"
        let model = makeModel(env)

        await model.load()

        #expect(model.state == .idle(lastRun: lastRun))
        #expect(model.folderName == "Synth-Ordner")
        #expect(model.errorMessage == nil)
        #expect(env.sync.count(.state) >= 1)
        #expect(env.sync.count(.folderName) >= 1)
        #expect(env.sync.count(.setFolder) == 0)
        #expect(env.sync.count(.clearFolder) == 0)
        #expect(env.sync.count(.syncNow) == 0)
    }

    @Test("Punkt 23: load ohne Ordner zeigt notConfigured; Vorgabe-Lesezeichenfunktion wird beim Laden nicht gebraucht")
    func loadNotConfigured() async {
        let env = WP22UIEnvironment()
        let model = SyncSettingsModel(environment: env.environment)

        await model.load()

        #expect(model.state == .notConfigured)
        #expect(model.folderName == nil)
        #expect(model.lastReport == nil)
        #expect(model.errorMessage == nil)
    }

    @Test("Punkt 23: start() abonniert updates() und übernimmt Zustandsmeldungen")
    func startFollowsUpdates() async {
        let env = WP22UIEnvironment()
        env.sync.stateValue = .idle(lastRun: nil)
        env.sync.folderNameValue = "Synth-Ordner"
        let model = makeModel(env)
        await model.load()

        // start() darf dem Strom folgen, bis der Task endet (wie die übrigen Modelle).
        let task = Task { await model.start() }
        defer { task.cancel() }
        #expect(await env.sync.stateStream.waitForSubscribers(1))
        #expect(env.sync.count(.updates) >= 1)

        env.sync.stateStream.yield(.running)
        #expect(await eventually { model.state == .running })

        let at = UIFixtures.referenceDate.addingTimeInterval(30)
        env.sync.stateStream.yield(.idle(lastRun: at))
        #expect(await eventually { model.state == .idle(lastRun: at) })

        env.sync.stateStream.yield(.failed("Ordner nicht erreichbar"))
        #expect(await eventually { model.state == .failed("Ordner nicht erreichbar") })
        env.sync.stateStream.finish()
    }

    // MARK: Punkt 24

    @Test("Punkt 24: chooseFolder erzeugt das Lesezeichen über die übergebene Funktion und ruft setFolder mit Lesezeichen und Ordnernamen")
    func chooseFolderSetsFolder() async {
        let env = WP22UIEnvironment()
        env.sync.behaveLikeService()
        let maker = WP22BookmarkMaker()
        let model = makeModel(env, maker: maker)
        await model.load()

        await model.chooseFolder(folderURL)

        #expect(maker.urls == [folderURL])
        let calls = env.sync.setFolderCalls
        #expect(calls.count == 1)
        #expect(calls.first?.bookmark == maker.bookmark)
        #expect(calls.first?.displayName == "Abgleich-Ordner")
        #expect(model.folderName == "Abgleich-Ordner")
        #expect(model.errorMessage == nil)
    }

    @Test("Punkt 24: Fehler beim Lesezeichen erscheint als errorMessage; setFolder wird nicht gerufen")
    func bookmarkFailure() async {
        let env = WP22UIEnvironment()
        let maker = WP22BookmarkMaker()
        maker.fail(DoubleError("synthetischer Lesezeichenfehler"))
        let model = makeModel(env, maker: maker)
        await model.load()

        await model.chooseFolder(folderURL)

        #expect(env.sync.count(.setFolder) == 0)
        #expect(model.errorMessage?.isEmpty == false)
        #expect(model.folderName == nil)
    }

    @Test("Punkt 24: Fehler im Dienst bei setFolder erscheint als errorMessage")
    func setFolderFailure() async {
        let env = WP22UIEnvironment()
        env.sync.fail(.setFolder, with: MaatError.unavailable("synthetisch"))
        let model = makeModel(env)
        await model.load()

        await model.chooseFolder(folderURL)

        #expect(env.sync.count(.setFolder) == 1)
        #expect(model.errorMessage?.isEmpty == false)

        // Ein späterer Erfolg räumt die Meldung.
        env.sync.succeed(.setFolder)
        env.sync.behaveLikeService()
        await model.chooseFolder(folderURL)
        #expect(model.errorMessage == nil)
        #expect(model.folderName == "Abgleich-Ordner")
    }

    // MARK: Punkt 25

    @Test("Punkt 25: removeFolder ruft clearFolder")
    func removeFolderClears() async {
        let env = WP22UIEnvironment()
        env.sync.stateValue = .idle(lastRun: nil)
        env.sync.folderNameValue = "Synth-Ordner"
        env.sync.behaveLikeService()
        let model = makeModel(env)
        await model.load()
        #expect(model.folderName == "Synth-Ordner")

        await model.removeFolder()

        #expect(env.sync.count(.clearFolder) == 1)
        #expect(model.folderName == nil)
        #expect(model.errorMessage == nil)
    }

    @Test("Punkt 25: removeFolder mit Fehler zeigt errorMessage ohne Abbruch")
    func removeFolderFailure() async {
        let env = WP22UIEnvironment()
        env.sync.folderNameValue = "Synth-Ordner"
        env.sync.fail(.clearFolder)
        let model = makeModel(env)
        await model.load()

        await model.removeFolder()

        #expect(env.sync.count(.clearFolder) == 1)
        #expect(model.errorMessage?.isEmpty == false)
    }

    @Test("Punkt 25: syncNow zeigt den Bericht")
    func syncNowShowsReport() async {
        let env = WP22UIEnvironment()
        env.sync.stateValue = .idle(lastRun: nil)
        let report = SyncRunReport(
            wroteOwnFile: false,
            merged: MergeReport(applied: 3, skipped: 0, conflicts: 1),
            skippedFiles: ["synth-a.journal.json", "synth-b.journal.json"],
            at: UIFixtures.referenceDate
        )
        env.sync.reportValue = report
        let model = makeModel(env)
        await model.load()

        await model.syncNow()

        #expect(env.sync.count(.syncNow) == 1)
        #expect(model.lastReport == report)
        #expect(model.errorMessage == nil)
    }

    @Test("Punkt 25: syncNow zeigt den Fehler ohne Abbruch")
    func syncNowShowsError() async {
        let env = WP22UIEnvironment()
        env.sync.stateValue = .idle(lastRun: nil)
        env.sync.fail(.syncNow, with: MaatError.unavailable("synthetisch"))
        let model = makeModel(env)
        await model.load()

        await model.syncNow()

        #expect(env.sync.count(.syncNow) == 1)
        #expect(model.errorMessage?.isEmpty == false)
        #expect(model.lastReport == nil)
    }

    @Test("Punkt 25: statusText hat für jeden Zustand einen Text; der Fehlertext nennt den Grund")
    func statusTextForEveryState() async {
        let env = WP22UIEnvironment()
        let model = makeModel(env)
        let reason = "Synth-Grund-Ordner-fehlt"
        let states: [SyncState] = [
            .notConfigured,
            .idle(lastRun: nil),
            .idle(lastRun: UIFixtures.referenceDate.addingTimeInterval(-600)),
            .running,
            .failed(reason),
        ]
        var texts: [String] = []
        for state in states {
            env.sync.stateValue = state
            await model.load()
            #expect(model.state == state)
            let text = model.statusText()
            #expect(!text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "kein Text für \(state)")
            texts.append(text)
        }
        #expect(texts[4].contains(reason))
        // Nicht konfiguriert, zuletzt abgeglichen, läuft und Fehler sind unterscheidbar.
        let distinct = [texts[0], texts[2], texts[3], texts[4]]
        #expect(Set(distinct).count == distinct.count)
    }

    // MARK: Punkt 26

    @Test("Punkt 26: AppEnvironment ohne sync verwendet DisabledSync; die Helfer aus Support bauen die Umgebung unverändert")
    func environmentDefaultsToDisabledSync() async {
        let env = UITestEnvironment()
        #expect(env.environment.sync is DisabledSync)
        #expect(await env.environment.sync.state() == .notConfigured)
        #expect(await env.environment.sync.folderName() == nil)

        let withSync = WP22UIEnvironment()
        #expect(withSync.environment.sync is SyncControllingDouble)
        #expect((withSync.environment.sync as? SyncControllingDouble) === withSync.sync)
    }

    @Test("Punkt 26: Modell über der Vorgabe-Umgebung zeigt notConfigured; syncNow und chooseFolder melden den Fehler")
    func modelOverDisabledSync() async {
        let env = UITestEnvironment()
        let maker = WP22BookmarkMaker()
        let model = SyncSettingsModel(environment: env.environment, makeBookmark: maker.function)

        await model.load()
        #expect(model.state == .notConfigured)
        #expect(!model.statusText().isEmpty)

        await model.syncNow()
        #expect(model.errorMessage?.isEmpty == false)
        #expect(model.lastReport == nil)

        await model.chooseFolder(folderURL)
        #expect(model.errorMessage?.isEmpty == false)
        #expect(model.folderName == nil)
    }
}
