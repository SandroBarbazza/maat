import Foundation
import Synchronization
import Testing
import MaatCore
import MaatFakes

// Hilfen der Tests von v1/WP_0022 (Abgleich über einen gemeinsamen Ordner, C18).
// Nur synthetische Daten. Der Ordner ist eine In-Memory-Fälschung von `SyncFolderAccess`;
// kein Dateisystem, kein Netz, kein Keychain, kein EventKit. Zeit der Datensätze über `TestClock`.

enum WP22 {
    /// 2026-12-07 07:00 UTC, ganze Sekunden.
    static let base = Date(timeIntervalSince1970: 1_796_626_800)
    static let deviceA = "geraet-a"
    static let deviceB = "geraet-b"
    static let deviceC = "geraet-c"
    static let bookmark = Data("wp22-synth-lesezeichen-1".utf8)
    static let renewedBookmark = Data("wp22-synth-lesezeichen-erneuert".utf8)
    static let folderName = "WP22-Abgleich"
    static let bookmarkKey = "sync.folder.bookmark"
    static let nameKey = "sync.folder.name"
    /// Grenze nach L38: 64 MiB.
    static let sizeLimit = 64 * 1024 * 1024

    /// Name der eigenen Datei nach L38.
    static func fileName(_ deviceID: String) -> String {
        "maat-\(deviceID).journal.json"
    }

    static func id(_ number: UInt8, group: UInt8) -> MaatID {
        MaatID(UUID(uuid: (
            0x22, group, 0x00, 0x00, 0x00, 0x00, 0x40, 0x00,
            0x80, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, number
        )))
    }

    // MARK: Synthetische Datensätze

    static func area(_ number: UInt8, name: String) -> Area {
        Area(id: id(number, group: 0xA0), name: name, sortIndex: Int(number))
    }

    static func earmark(_ number: UInt8) -> Earmark {
        Earmark(id: id(number, group: 0xEA), itemID: id(number, group: 0x17), day: DayKey(year: 2026, month: 12, day: 8))
    }

    static let sessionID = id(1, group: 0x5E)
    static let taskID = id(1, group: 0x7A)

    static func session() -> WorkSession {
        WorkSession(id: sessionID, createdAt: base)
    }

    static func sessionEvent(_ number: UInt8, _ kind: SessionEventKind, minute: Int, device: String) -> SessionEvent {
        SessionEvent(
            id: id(number, group: 0xE0),
            sessionID: sessionID,
            kind: kind,
            taskItemID: kind == .start ? taskID : nil,
            at: base.addingTimeInterval(TimeInterval(minute * 60)),
            deviceID: device
        )
    }

    static func policy(wide: Bool) -> ModelAccessPolicy {
        ModelAccessPolicy(
            id: ModelAccessPolicy.singletonID,
            allowedCalendarIDs: wide ? ["kal-synth-1", "kal-synth-2", "kal-synth-3"] : ["kal-synth-1"],
            allowedActions: wide ? Set(ModelAction.allCases) : [.readEvents],
            updatedAt: base
        )
    }

    /// Je gerätegebundener Art ein Datensatz (ohne Freigabe), mit erkennbaren synthetischen Texten.
    static func deviceLocalRecords(group: UInt8, marker: String) -> [any MaatRecord] {
        let providerID = id(1, group: group &+ 1)
        let conversationID = id(1, group: group &+ 2)
        return [
            Proposal(
                id: id(1, group: group),
                origin: .mcp(clientName: "Synth-Client-\(marker)"),
                createdAt: base,
                status: .pending,
                actions: [ProposedAction(id: id(2, group: group), payload: .complete(true))]
            ),
            ProviderConfig(
                id: providerID,
                kind: .anthropic,
                name: "Synth-Anbieter-\(marker)",
                baseURL: URL(fileURLWithPath: "/synth/anbieter")
            ),
            AppSetting(id: id(1, group: group &+ 3), key: "synth.einstellung", value: "Synth-Wert-\(marker)"),
            Conversation(
                id: conversationID,
                title: "Synth-Gespraech-\(marker)",
                createdAt: base,
                selection: ModelSelection(providerID: providerID, modelID: "modell-synth")
            ),
            ChatMessage(
                id: id(1, group: group &+ 4),
                conversationID: conversationID,
                index: 0,
                role: .user,
                parts: [.text("Synth-Nachricht-\(marker)")]
            ),
        ]
    }

    // MARK: Journaleinträge und Dateien

    static func encodeRecord<R: MaatRecord>(_ record: R) -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try? encoder.encode(record)
    }

    static func upsert<R: MaatRecord>(_ record: R, device: String, time: Int64) -> ChangeEntry {
        ChangeEntry(
            sequence: time,
            kind: R.kind,
            recordID: record.id,
            isDelete: false,
            payload: encodeRecord(record),
            changedAt: base.addingTimeInterval(TimeInterval(time)),
            deviceID: device,
            logicalTime: time
        )
    }

    /// Fremder Upsert aus einem existenziellen Datensatz.
    static func upsertAny(_ record: any MaatRecord, device: String, time: Int64) -> ChangeEntry {
        func open<R: MaatRecord>(_ typed: R) -> ChangeEntry { upsert(typed, device: device, time: time) }
        return open(record)
    }

    /// Kodierung einer Abgleichsdatei: `JSONEncoder` mit Vorgabestrategien (Koordinator-/Testfestlegung).
    static func encodeFile(_ file: SyncFile) -> Data {
        (try? JSONEncoder().encode(file)) ?? Data()
    }

    static func fileData(device: String, entries: [ChangeEntry], format: Int = SyncFile.currentFormat) -> Data {
        encodeFile(SyncFile(format: format, deviceID: device, entries: entries))
    }

    static func decodeFile(_ data: Data?) -> SyncFile? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(SyncFile.self, from: data)
    }

    /// Ordnungs- und folgenummernunabhängige Form zum Vergleich von Eintragslisten.
    static func normalized(_ entries: [ChangeEntry]) -> [ChangeEntry] {
        entries.map { entry -> ChangeEntry in
            var copy = entry
            copy.sequence = 0
            return copy
        }.sorted { lhs, rhs in
            if lhs.logicalTime != rhs.logicalTime { return lhs.logicalTime < rhs.logicalTime }
            if lhs.deviceID != rhs.deviceID { return lhs.deviceID < rhs.deviceID }
            if lhs.kind != rhs.kind { return lhs.kind.rawValue < rhs.kind.rawValue }
            return lhs.recordID.raw.uuidString < rhs.recordID.raw.uuidString
        }
    }

    /// Erwarteter Inhalt der eigenen Datei: eigene Einträge ohne gerätegebundene Arten.
    static func expectedOwnEntries(_ store: InMemoryMaatStore) async throws -> [ChangeEntry] {
        let deviceID = await store.deviceID()
        return try await store.journal(after: 0).filter {
            $0.deviceID == deviceID && !JournalMerge.deviceLocalKinds.contains($0.kind)
        }
    }

    static func setting(_ store: InMemoryMaatStore, key: String) async throws -> [AppSetting] {
        try await store.all(AppSetting.self).filter { $0.key == key }
    }

    // MARK: Fehlerprüfung und Warten

    static func isUnavailable(_ error: any Error) -> Bool {
        if case MaatError.unavailable = error { return true }
        return false
    }

    static func isInvalidInput(_ error: any Error) -> Bool {
        if case MaatError.invalidInput = error { return true }
        return false
    }

    /// Fehler eines Aufrufs oder `nil`, wenn er nicht wirft.
    static func thrownError(_ body: () async throws -> Void) async -> (any Error)? {
        do {
            try await body()
            return nil
        } catch {
            return error
        }
    }

    /// Wartet mit echter Zeit, bis `condition` zutrifft, höchstens `timeout`.
    static func eventually(
        timeout: Duration = .seconds(20),
        isolation: isolated (any Actor)? = #isolation,
        _ condition: () async -> Bool
    ) async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while true {
            if await condition() { return true }
            if clock.now >= deadline { return false }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    static func pause(_ duration: Duration) async {
        try? await Task.sleep(for: duration)
    }

    static func isRunning(_ state: SyncState) -> Bool {
        if case .running = state { return true }
        return false
    }

    static func isFailed(_ state: SyncState) -> Bool {
        if case .failed = state { return true }
        return false
    }

    static func failureText(_ state: SyncState) -> String? {
        if case .failed(let text) = state { return text }
        return nil
    }

    static func lastRun(_ state: SyncState) -> Date?? {
        if case .idle(let lastRun) = state { return .some(lastRun) }
        return nil
    }
}

/// Synthetischer Fehler des Ordners.
struct WP22FolderError: Error, Equatable, Sendable, CustomStringConvertible {
    var text: String
    init(_ text: String = "synthetischer Ordnerfehler") { self.text = text }
    var description: String { text }
}

/// Gemeinsamer Inhalt eines gefälschten Ordners (mehrere Geräte teilen ihn).
/// Jeder Schreibvorgang setzt ein neues, streng steigendes Änderungsdatum.
final class WP22FolderFiles: Sendable {
    struct File: Sendable {
        var data: Data
        var modifiedAt: Date
        var reportedSize: Int?
    }

    private struct State {
        var files: [String: File] = [:]
        var tick = 0
    }

    private let state = Mutex(State())

    init() {}

    func put(_ name: String, _ data: Data) {
        state.withLock { state in
            state.tick += 1
            state.files[name] = File(data: data, modifiedAt: WP22.base.addingTimeInterval(TimeInterval(state.tick)), reportedSize: nil)
        }
    }

    func remove(_ name: String) {
        state.withLock { _ = $0.files.removeValue(forKey: name) }
    }

    /// Meldet in `infos()` eine andere Grösse als den Inhalt (Datum bleibt).
    func setReportedSize(_ name: String, _ size: Int?) {
        state.withLock { $0.files[name]?.reportedSize = size }
    }

    func data(_ name: String) -> Data? {
        state.withLock { $0.files[name]?.data }
    }

    func file(_ name: String) -> File? {
        state.withLock { $0.files[name] }
    }

    var names: Set<String> {
        state.withLock { Set($0.files.keys) }
    }

    func infos() -> [SyncFileInfo] {
        state.withLock { state in
            state.files.keys.sorted().compactMap { name in
                guard let file = state.files[name] else { return nil }
                return SyncFileInfo(name: name, modifiedAt: file.modifiedAt, size: file.reportedSize ?? file.data.count)
            }
        }
    }

    func ownFile(_ deviceID: String) -> SyncFile? {
        WP22.decodeFile(data(WP22.fileName(deviceID)))
    }
}

/// Haltepunkt: Geschlossen wartet `pass()`, bis `open()` gerufen wird.
final class WP22Gate: Sendable {
    private struct State {
        var isOpen = false
        var waiters: [CheckedContinuation<Void, Never>] = []
    }

    private let state = Mutex(State())

    init() {}

    var waitingCount: Int { state.withLock { $0.waiters.count } }

    func pass() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let resumeNow = state.withLock { state -> Bool in
                if state.isOpen { return true }
                state.waiters.append(continuation)
                return false
            }
            if resumeNow { continuation.resume() }
        }
    }

    func open() {
        let waiters = state.withLock { state -> [CheckedContinuation<Void, Never>] in
            state.isOpen = true
            let waiters = state.waiters
            state.waiters.removeAll()
            return waiters
        }
        for waiter in waiters { waiter.resume() }
    }
}

/// Fälschung von `SyncFolderAccess` für ein Gerät über einem gemeinsamen `WP22FolderFiles`.
/// Zeichnet alle Aufrufe auf, wirft auf Wunsch und kann `list` an einem Haltepunkt anhalten.
/// `list` liefert alle Dateien des Inhalts (auch andere Endungen, falls der Test sie anlegt).
final class WP22FakeFolder: SyncFolderAccess {
    private struct State {
        var useCalls: [Data?] = []
        var listCount = 0
        var inFlightLists = 0
        var maxInFlightLists = 0
        var reads: [String] = []
        var writes: [String] = []
        var listError: WP22FolderError?
        var writeError: WP22FolderError?
        var readErrors: [String: WP22FolderError] = [:]
        var renewals: [Data: Data] = [:]
        var listGate: WP22Gate?
    }

    let files: WP22FolderFiles
    private let state = Mutex(State())

    init(files: WP22FolderFiles) {
        self.files = files
    }

    // MARK: Aufzeichnung

    var useCalls: [Data?] { state.withLock { $0.useCalls } }
    var listCount: Int { state.withLock { $0.listCount } }
    var maxInFlightLists: Int { state.withLock { $0.maxInFlightLists } }
    var reads: [String] { state.withLock { $0.reads } }
    var writes: [String] { state.withLock { $0.writes } }

    func readCount(_ name: String) -> Int {
        state.withLock { $0.reads.filter { $0 == name }.count }
    }

    // MARK: Steuerung

    func failList(_ error: WP22FolderError?) { state.withLock { $0.listError = error } }
    func failWrite(_ error: WP22FolderError?) { state.withLock { $0.writeError = error } }
    func failRead(_ name: String, _ error: WP22FolderError?) { state.withLock { $0.readErrors[name] = error } }
    func renew(_ bookmark: Data, to renewed: Data) { state.withLock { $0.renewals[bookmark] = renewed } }
    func holdList(at gate: WP22Gate?) { state.withLock { $0.listGate = gate } }

    // MARK: SyncFolderAccess

    func use(bookmark: Data?) async throws -> Data? {
        state.withLock { state -> Data? in
            state.useCalls.append(bookmark)
            guard let bookmark else { return nil }
            return state.renewals[bookmark]
        }
    }

    func list() async throws -> [SyncFileInfo] {
        let gate = state.withLock { state -> WP22Gate? in
            state.listCount += 1
            state.inFlightLists += 1
            state.maxInFlightLists = max(state.maxInFlightLists, state.inFlightLists)
            return state.listGate
        }
        if let gate {
            await gate.pass()
        }
        let error = state.withLock { state -> WP22FolderError? in
            state.inFlightLists -= 1
            return state.listError
        }
        if let error { throw error }
        return files.infos()
    }

    func read(_ name: String) async throws -> Data {
        let error = state.withLock { state -> WP22FolderError? in
            state.reads.append(name)
            return state.readErrors[name]
        }
        if let error { throw error }
        guard let data = files.data(name) else { throw WP22FolderError("Datei fehlt") }
        return data
    }

    func write(_ name: String, _ data: Data) async throws {
        let error = state.withLock { state -> WP22FolderError? in
            state.writes.append(name)
            return state.writeError
        }
        if let error { throw error }
        files.put(name, data)
    }
}

/// Zeichnet die Zustandsmeldungen eines Dienstes auf.
final class WP22StateLog: Sendable {
    private let state = Mutex<[SyncState]>([])

    init() {}

    var states: [SyncState] { state.withLock { $0 } }

    func append(_ value: SyncState) {
        state.withLock { $0.append(value) }
    }

    /// `true`, wenn nach einem `running` ein Zustand folgt, der `matches` erfüllt.
    func hasRunning(followedBy matches: (SyncState) -> Bool) -> Bool {
        let all = states
        guard let first = all.firstIndex(where: WP22.isRunning) else { return false }
        return all[(first + 1)...].contains(where: matches)
    }
}

/// Zählt die Aufrufe von `merge` und reicht sie an den Speicher weiter.
actor WP22RecordingMerging: ChangeMerging {
    private let base: any ChangeMerging
    private(set) var calls: [[ChangeEntry]] = []

    init(base: any ChangeMerging) {
        self.base = base
    }

    func merge(_ remote: [ChangeEntry]) async throws -> MergeReport {
        calls.append(remote)
        return try await base.merge(remote)
    }
}

/// Ein Gerät: Speicher, Ordnerfälschung über gemeinsamem Inhalt, Dienst.
struct WP22Device {
    let id: String
    let clock: TestClock
    let store: InMemoryMaatStore
    let folder: WP22FakeFolder
    let service: FolderSyncService

    var fileName: String { WP22.fileName(id) }

    init(
        _ id: String,
        files: WP22FolderFiles,
        store: InMemoryMaatStore? = nil,
        merging: (any ChangeMerging)? = nil,
        debounce: Duration = .seconds(3600),
        interval: Duration = .seconds(3600)
    ) {
        let clock = TestClock(WP22.base)
        let store = store ?? InMemoryMaatStore(deviceID: id, clock: clock)
        let folder = WP22FakeFolder(files: files)
        self.id = id
        self.clock = clock
        self.store = store
        self.folder = folder
        self.service = FolderSyncService(
            store: store,
            merging: merging ?? store,
            folder: folder,
            clock: clock,
            debounce: debounce,
            interval: interval
        )
    }

    /// Wartet, bis kein Lauf mehr aktiv ist und mindestens `lists` Läufe den Ordner gelistet haben.
    func waitForQuiet(lists: Int = 1) async -> Bool {
        await WP22.eventually {
            guard folder.listCount >= lists else { return false }
            return !WP22.isRunning(await service.state())
        }
    }

    /// Ordner wählen und den dadurch gestarteten Lauf abwarten, danach ein Lauf über `syncNow`.
    func configure() async throws {
        try await service.setFolder(bookmark: WP22.bookmark, displayName: WP22.folderName)
        #expect(await waitForQuiet(lists: 1), "setFolder startet einen Lauf")
        _ = try await service.syncNow()
        #expect(await waitForQuiet(lists: 2))
    }

    func syncNow() async throws -> SyncRunReport {
        try await service.syncNow()
    }

    /// Lauf, dessen Fehler den Test nicht abbricht.
    @discardableResult
    func trySync() async -> SyncRunReport? {
        try? await service.syncNow()
    }

    func subscribe() async -> (WP22StateLog, Task<Void, Never>) {
        let stream = await service.updates()
        let log = WP22StateLog()
        let task = Task {
            for await value in stream {
                log.append(value)
            }
        }
        return (log, task)
    }
}

/// Threadsicherer Zähler.
final class WP22Counter: Sendable {
    private let state = Mutex(0)

    init() {}

    var value: Int { state.withLock { $0 } }

    func increment() {
        state.withLock { $0 += 1 }
    }
}
