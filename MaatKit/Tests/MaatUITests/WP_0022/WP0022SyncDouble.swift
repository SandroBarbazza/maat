import Foundation
import Synchronization
import MaatCore
import MaatFakes
import MaatUI

// Double für `SyncControlling` (v1/WP_0022) auf dem Baukasten aus `Support/` (unverändert genutzt).

final class SyncControllingDouble: SyncControlling, RecordingDouble {
    enum Call: DoubleCall, Equatable {
        case state
        case updates
        case folderName
        case setFolder(bookmark: Data, displayName: String)
        case clearFolder
        case syncNow

        enum Method: Hashable, Sendable, CaseIterable {
            case state, updates, folderName, setFolder, clearFolder, syncNow
        }

        var method: Method {
            switch self {
            case .state: .state
            case .updates: .updates
            case .folderName: .folderName
            case .setFolder: .setFolder
            case .clearFolder: .clearFolder
            case .syncNow: .syncNow
            }
        }
    }

    private struct Answers {
        var state: SyncState = .notConfigured
        var folderName: String?
        var report = SyncRunReport(
            wroteOwnFile: true,
            merged: MergeReport(applied: 2, skipped: 1, conflicts: 0),
            skippedFiles: ["synth-uebersprungen.journal.json"],
            at: UIFixtures.referenceDate
        )
    }

    let core = DoubleCore<Call>()
    let stateStream = ControllableStream<SyncState>()
    private let answers = Mutex(Answers())

    init() {}

    var stateValue: SyncState {
        get { answers.withLock { $0.state } }
        set { answers.withLock { $0.state = newValue } }
    }

    var folderNameValue: String? {
        get { answers.withLock { $0.folderName } }
        set { answers.withLock { $0.folderName = newValue } }
    }

    var reportValue: SyncRunReport {
        get { answers.withLock { $0.report } }
        set { answers.withLock { $0.report = newValue } }
    }

    /// Lässt `setFolder` und `clearFolder` den Ordnernamen und Zustand wie ein Dienst nachführen.
    func behaveLikeService() {
        onCall { [weak self] call in
            guard let self else { return }
            switch call {
            case .setFolder(_, let name):
                self.folderNameValue = name
                self.stateValue = .idle(lastRun: nil)
            case .clearFolder:
                self.folderNameValue = nil
                self.stateValue = .notConfigured
            default:
                break
            }
        }
    }

    func state() async -> SyncState {
        await core.pass(.state)
        return stateValue
    }

    func updates() async -> AsyncStream<SyncState> {
        await core.pass(.updates)
        return stateStream.makeStream()
    }

    func folderName() async -> String? {
        await core.pass(.folderName)
        return folderNameValue
    }

    func setFolder(bookmark: Data, displayName: String) async throws {
        try await core.enter(.setFolder(bookmark: bookmark, displayName: displayName))
    }

    func clearFolder() async throws {
        try await core.enter(.clearFolder)
    }

    func syncNow() async throws -> SyncRunReport {
        try await core.enter(.syncNow)
        return reportValue
    }

    var setFolderCalls: [(bookmark: Data, displayName: String)] {
        calls.compactMap { call in
            if case .setFolder(let bookmark, let name) = call { return (bookmark, name) }
            return nil
        }
    }
}

/// Umgebung aus den Doubles von `UITestEnvironment` plus einem `SyncControllingDouble`.
@MainActor
struct WP22UIEnvironment {
    let base: UITestEnvironment
    let sync: SyncControllingDouble
    let environment: AppEnvironment

    init(sync: SyncControllingDouble = SyncControllingDouble(), isDemo: Bool = false) {
        let base = UITestEnvironment(isDemo: isDemo)
        self.base = base
        self.sync = sync
        self.environment = AppEnvironment(
            reading: base.reading,
            writing: base.writing,
            timer: base.timer,
            time: base.time,
            rescheduling: base.rescheduling,
            proposals: base.proposals,
            policy: base.policy,
            chat: base.chat,
            providers: base.providers,
            mcp: base.mcp,
            clock: base.clock,
            isDemo: isDemo,
            startupIssue: nil,
            sync: sync
        )
    }
}

/// Erzeugt synthetische Lesezeichen und zeichnet die übergebenen URLs auf.
final class WP22BookmarkMaker: Sendable {
    private struct State {
        var urls: [URL] = []
        var failure: DoubleError?
    }

    private let state = Mutex(State())
    let bookmark = Data("wp22-ui-synth-lesezeichen".utf8)

    init() {}

    var urls: [URL] { state.withLock { $0.urls } }

    func fail(_ error: DoubleError?) {
        state.withLock { $0.failure = error }
    }

    var function: @Sendable (URL) throws -> Data {
        { [self] url in
            let failure = state.withLock { state -> DoubleError? in
                state.urls.append(url)
                return state.failure
            }
            if let failure { throw failure }
            return bookmark
        }
    }
}
