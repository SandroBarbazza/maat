import Foundation

/// Abgleich über einen gemeinsamen Ordner (L38, L39, C18).
///
/// Je Gerät eine Datei `maat-<Geräte-ID>.journal.json` mit allen eigenen Journaleinträgen ohne
/// gerätegebundene Arten. Der Dienst schreibt nur die eigene Datei, liest alle anderen und reicht
/// deren Einträge in genau einem Aufruf an `ChangeMerging.merge` weiter. Er wendet selbst nichts an
/// und speichert keinen Merkstand; nur innerhalb eines App-Laufs merkt er sich, welche Dateien
/// (Name, Datum, Grösse) bereits übernommen sind.
///
/// Läufe sind serialisiert: Es läuft nie mehr als einer. Jeder Auslöser während eines Laufs
/// (`syncNow`, lokale Änderung, Intervall) setzt eine Marke; nach dem Lauf folgt genau ein
/// Folgelauf, dessen Ergebnis alle wartenden `syncNow`-Aufrufe erhalten.
///
/// Zustände und Fehlertexte sind feste, neutrale Sätze: Sie enthalten nie Inhalte aus Journalen,
/// Dateien oder dem Ordnerpfad.
public actor FolderSyncService: SyncControlling {
    static let bookmarkKey = "sync.folder.bookmark"
    static let nameKey = "sync.folder.name"
    static let fileSuffix = ".journal.json"
    /// Fremde Dateien über dieser gemeldeten Grösse werden nie gelesen (64 MiB).
    static let maxForeignFileSize = 64 * 1024 * 1024

    private enum Text {
        static let notConfigured = "Für den Abgleich ist kein Ordner gewählt."
        static let folderUnavailable = "Der Ordner für den Abgleich ist nicht erreichbar."
        static let listFailed = "Der Inhalt des Ordners konnte nicht gelesen werden."
        static let journalFailed = "Die maat-Daten konnten nicht gelesen werden."
        static let ownReadFailed = "Die eigene Datei im Ordner konnte nicht gelesen werden."
        static let ownWriteFailed = "Die eigene Datei konnte nicht in den Ordner geschrieben werden."
        static let mergeFailed = "Die Änderungen der anderen Geräte konnten nicht übernommen werden."
        static let unexpected = "Der Abgleich ist unerwartet fehlgeschlagen."
    }

    /// Fehler eines Laufs: neutraler Text für den Zustand, ursprünglicher Fehler für den Aufrufer.
    private struct RunFailure: Error {
        let text: String
        let underlying: any Error
    }

    /// Identität eines Journaleintrags ohne `sequence` (Folgenummern sind gerätegebunden).
    private struct EntryKey: Hashable {
        let kind: RecordKind
        let recordID: MaatID
        let isDelete: Bool
        let payload: Data?
        let changedAt: Date
        let deviceID: String
        let logicalTime: Int64

        init(_ entry: ChangeEntry) {
            kind = entry.kind
            recordID = entry.recordID
            isDelete = entry.isDelete
            payload = entry.payload
            changedAt = entry.changedAt
            deviceID = entry.deviceID
            logicalTime = entry.logicalTime
        }
    }

    /// Datum und Grösse einer Datei, wie `list()` sie meldet.
    private struct FileStamp: Equatable {
        let modifiedAt: Date
        let size: Int

        init(_ info: SyncFileInfo) {
            modifiedAt = info.modifiedAt
            size = info.size
        }
    }

    /// Zuletzt gesehener Stand der eigenen Datei und die darin enthaltenen Einträge.
    private struct OwnFileMemo {
        let stamp: FileStamp
        let keys: Set<EntryKey>
    }

    private let store: any MaatStore
    private let merging: any ChangeMerging
    private let folder: any SyncFolderAccess
    private let clock: any MaatClock
    private let debounce: Duration
    private let interval: Duration

    // Konfiguration
    private var loaded = false
    private var bookmark: Data?
    private var displayName: String?
    /// `true`, sobald `folder.use` für das aktuelle Lesezeichen gelungen ist.
    private var folderReady = false
    /// Steigt mit jedem `setFolder` und `clearFolder`; ein Lauf über einer älteren Konfiguration
    /// setzt weder Zustand noch Merkstand.
    private var configGeneration = 0

    // Zustand
    private var current: SyncState = .notConfigured
    private var subscribers: [Int: AsyncStream<SyncState>.Continuation] = [:]
    private var subscriberCounter = 0

    // Läufe
    private var isRunning = false
    private var followUpRequested = false
    private var followUpWaiters: [CheckedContinuation<Result<SyncRunReport, any Error>, Never>] = []

    // Merkstand dieses App-Laufs
    private var ownFileMemo: OwnFileMemo?
    private var foreignStamps: [String: FileStamp] = [:]

    // Auslöser
    private var triggerEpoch = 0
    private var triggersActive = false
    private var changeTask: Task<Void, Never>?
    private var intervalTask: Task<Void, Never>?
    private var debounceTask: Task<Void, Never>?

    public init(
        store: any MaatStore,
        merging: any ChangeMerging,
        folder: any SyncFolderAccess,
        clock: any MaatClock,
        debounce: Duration = .seconds(5),
        interval: Duration = .seconds(60)
    ) {
        self.store = store
        self.merging = merging
        self.folder = folder
        self.clock = clock
        self.debounce = debounce
        self.interval = interval
    }

    deinit {
        changeTask?.cancel()
        intervalTask?.cancel()
        debounceTask?.cancel()
    }

    // MARK: Start und Stopp

    /// Lädt den Ordner aus den Einstellungen, führt einen Lauf aus (falls ein Ordner gewählt ist)
    /// und startet danach die Auslöser im Hintergrund: nach einer lokalen Änderung mit der
    /// Entprellzeit und im Intervall, bis `stop()`.
    public func start() async {
        stopTriggers()
        triggerEpoch += 1
        let epoch = triggerEpoch
        triggersActive = true
        await ensureLoaded()
        let changes = await store.changes()
        guard triggersActive, epoch == triggerEpoch else { return }
        if bookmark != nil {
            _ = await runOrJoin()
        }
        guard triggersActive, epoch == triggerEpoch else { return }

        changeTask = Task { [weak self] in
            for await _ in changes {
                guard let self else { return }
                await self.localChange(epoch: epoch)
            }
        }
        intervalTask = Task { [weak self, interval] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: interval)
                } catch {
                    return
                }
                guard let self else { return }
                await self.backgroundTrigger(epoch: epoch)
            }
        }
    }

    /// Beendet alle Auslöser. Ein laufender Lauf endet regulär; wartende `syncNow`-Aufrufe
    /// erhalten ihren Folgelauf.
    public func stop() async {
        stopTriggers()
    }

    private func stopTriggers() {
        triggersActive = false
        triggerEpoch += 1
        changeTask?.cancel()
        intervalTask?.cancel()
        debounceTask?.cancel()
        changeTask = nil
        intervalTask = nil
        debounceTask = nil
        if followUpWaiters.isEmpty {
            followUpRequested = false
        }
    }

    private func localChange(epoch: Int) {
        guard triggersActive, epoch == triggerEpoch else { return }
        debounceTask?.cancel()
        debounceTask = Task { [weak self, debounce] in
            do {
                try await Task.sleep(for: debounce)
            } catch {
                return
            }
            guard let self else { return }
            await self.backgroundTrigger(epoch: epoch)
        }
    }

    /// Auslöser ohne wartenden Aufrufer: startet einen Lauf oder setzt die Marke für den Folgelauf.
    private func backgroundTrigger(epoch: Int) {
        guard triggersActive, epoch == triggerEpoch, bookmark != nil else { return }
        if isRunning {
            followUpRequested = true
            return
        }
        isRunning = true
        Task {
            _ = await self.performRun()
            self.finishRun()
        }
    }

    // MARK: SyncControlling

    public func state() async -> SyncState {
        await ensureLoaded()
        return current
    }

    /// Jeder Aufruf liefert einen eigenen Strom mit allen folgenden Zustandswechseln.
    public func updates() async -> AsyncStream<SyncState> {
        let (stream, continuation) = AsyncStream<SyncState>.makeStream(bufferingPolicy: .unbounded)
        subscriberCounter += 1
        let id = subscriberCounter
        subscribers[id] = continuation
        continuation.onTermination = { [weak self] _ in
            Task { await self?.removeSubscriber(id) }
        }
        return stream
    }

    public func folderName() async -> String? {
        await ensureLoaded()
        return bookmark == nil ? nil : displayName
    }

    /// Prüft das Lesezeichen über `folder.use`, speichert es (bzw. das erneuerte) und den
    /// Anzeigenamen als `AppSetting` und führt einen Lauf aus. Ein Fehler des Laufs erscheint im
    /// Zustand, nicht als Wurf.
    public func setFolder(bookmark newBookmark: Data, displayName name: String) async throws {
        let previous = bookmark
        let renewed = try await folder.use(bookmark: newBookmark)
        let effective = renewed ?? newBookmark
        do {
            try await writeSettings(bookmark: effective, name: name)
        } catch {
            _ = try? await folder.use(bookmark: previous)
            throw error
        }
        configGeneration += 1
        loaded = true
        bookmark = effective
        displayName = name
        folderReady = true
        resetMemo()
        if !isRunning {
            current = .idle(lastRun: nil)
        }
        _ = await runOrJoin()
    }

    /// Entfernt Lesezeichen und Anzeigenamen. Dateien im Ordner bleiben unberührt.
    public func clearFolder() async throws {
        let records = try await store.all(AppSetting.self)
        let doomed = records.filter { $0.key == Self.bookmarkKey || $0.key == Self.nameKey }
        if !doomed.isEmpty {
            try await store.apply(doomed.map { .delete(.appSetting, $0.id) })
        }
        configGeneration += 1
        loaded = true
        bookmark = nil
        displayName = nil
        folderReady = false
        resetMemo()
        if followUpWaiters.isEmpty {
            followUpRequested = false
        }
        publish(.notConfigured)
    }

    public func syncNow() async throws -> SyncRunReport {
        await ensureLoaded()
        guard bookmark != nil else {
            throw MaatError.unavailable(Text.notConfigured)
        }
        return try await runOrJoin().get()
    }

    // MARK: Serialisierung der Läufe

    /// Führt einen Lauf aus oder wartet, falls einer läuft, auf den Folgelauf.
    private func runOrJoin() async -> Result<SyncRunReport, any Error> {
        if isRunning {
            followUpRequested = true
            return await withCheckedContinuation { continuation in
                followUpWaiters.append(continuation)
            }
        }
        isRunning = true
        let result = await performRun()
        finishRun()
        return result
    }

    /// Nach jedem Lauf: Ist die Marke gesetzt, folgt genau ein Folgelauf (in einer eigenen
    /// Aufgabe, damit der Aufrufer des beendeten Laufs sein Ergebnis sofort erhält); `isRunning`
    /// bleibt dabei gesetzt, sodass nie zwei Läufe überlappen.
    private func finishRun() {
        guard followUpRequested || !followUpWaiters.isEmpty else {
            isRunning = false
            return
        }
        Task {
            await self.runFollowUp()
        }
    }

    private func runFollowUp() async {
        guard followUpRequested || !followUpWaiters.isEmpty else {
            isRunning = false
            return
        }
        followUpRequested = false
        let waiters = followUpWaiters
        followUpWaiters = []
        let result = await performRun()
        for waiter in waiters {
            waiter.resume(returning: result)
        }
        finishRun()
    }

    // MARK: Ein Lauf

    private func performRun() async -> Result<SyncRunReport, any Error> {
        guard let bookmark else {
            return .failure(MaatError.unavailable(Text.notConfigured))
        }
        let generation = configGeneration
        publish(.running)
        do {
            let report = try await executeRun(bookmark: bookmark, generation: generation)
            if generation == configGeneration {
                publish(.idle(lastRun: report.at))
            }
            return .success(report)
        } catch let failure as RunFailure {
            if generation == configGeneration {
                publish(.failed(failure.text))
            }
            return .failure(failure.underlying)
        } catch {
            if generation == configGeneration {
                publish(.failed(Text.unexpected))
            }
            return .failure(error)
        }
    }

    private func executeRun(bookmark: Data, generation: Int) async throws -> SyncRunReport {
        if !folderReady {
            let renewed: Data?
            do {
                renewed = try await folder.use(bookmark: bookmark)
            } catch {
                throw RunFailure(text: Text.folderUnavailable, underlying: error)
            }
            guard generation == configGeneration else {
                throw RunFailure(text: Text.folderUnavailable, underlying: MaatError.stale(Text.folderUnavailable))
            }
            folderReady = true
            if let renewed, renewed != bookmark {
                self.bookmark = renewed
                try? await writeSettings(bookmark: renewed, name: displayName ?? "")
            }
        }

        let ownID = await store.deviceID()
        let ownName = Self.fileName(for: ownID)
        let journal: [ChangeEntry]
        do {
            journal = try await store.journal(after: 0)
        } catch {
            throw RunFailure(text: Text.journalFailed, underlying: error)
        }
        let own = journal.filter { $0.deviceID == ownID && !JournalMerge.deviceLocalKinds.contains($0.kind) }

        let listing: [SyncFileInfo]
        do {
            listing = try await folder.list()
        } catch {
            throw RunFailure(text: Text.listFailed, underlying: error)
        }
        let files = listing
            .filter { $0.name.hasSuffix(Self.fileSuffix) }
            .sorted { $0.name < $1.name }

        // Eigene Datei: nur schreiben, wenn sie fehlt oder nicht alle eigenen Einträge enthält.
        let wroteOwnFile = try await updateOwnFile(
            info: files.first { $0.name == ownName },
            name: ownName,
            ownID: ownID,
            own: own,
            generation: generation
        )

        // Fremde Dateien: massgebend ist die Geräte-ID im Inhalt.
        var skipped: [String] = []
        var remote: [ChangeEntry] = []
        var readStamps: [String: FileStamp] = [:]
        for info in files where info.name != ownName {
            let stamp = FileStamp(info)
            if foreignStamps[info.name] == stamp {
                continue
            }
            guard info.size >= 0, info.size <= Self.maxForeignFileSize else {
                skipped.append(info.name)
                continue
            }
            guard let data = try? await folder.read(info.name),
                  data.count <= Self.maxForeignFileSize,
                  let file = try? JSONDecoder().decode(SyncFile.self, from: data),
                  file.format >= 1, file.format <= SyncFile.currentFormat else {
                skipped.append(info.name)
                continue
            }
            readStamps[info.name] = stamp
            guard file.deviceID != ownID else {
                continue
            }
            remote.append(contentsOf: file.entries)
        }

        let merged: MergeReport
        do {
            merged = try await merging.merge(remote)
        } catch {
            throw RunFailure(text: Text.mergeFailed, underlying: error)
        }

        if generation == configGeneration {
            let present = Set(files.map(\.name))
            foreignStamps = foreignStamps.filter { present.contains($0.key) }
            foreignStamps.merge(readStamps) { _, new in new }
        }
        return SyncRunReport(wroteOwnFile: wroteOwnFile, merged: merged, skippedFiles: skipped, at: clock.now())
    }

    /// Liest die eigene Datei, falls ihr Datum oder ihre Grösse seit dem letzten Blick anders ist,
    /// und schreibt sie neu, wenn sie fehlt, unlesbar ist oder Einträge fehlen.
    private func updateOwnFile(
        info: SyncFileInfo?,
        name: String,
        ownID: String,
        own: [ChangeEntry],
        generation: Int
    ) async throws -> Bool {
        let required = Set(own.map(EntryKey.init))
        var present: Set<EntryKey>?
        if let info {
            let stamp = FileStamp(info)
            if let memo = ownFileMemo, memo.stamp == stamp {
                present = memo.keys
            } else {
                let data: Data
                do {
                    data = try await folder.read(name)
                } catch {
                    throw RunFailure(text: Text.ownReadFailed, underlying: error)
                }
                let keys: Set<EntryKey>
                if let file = try? JSONDecoder().decode(SyncFile.self, from: data),
                   file.format == SyncFile.currentFormat,
                   file.deviceID == ownID {
                    keys = Set(file.entries.map(EntryKey.init))
                } else {
                    keys = []
                }
                present = keys
                if generation == configGeneration {
                    ownFileMemo = OwnFileMemo(stamp: stamp, keys: keys)
                }
            }
        }

        if let present, required.isSubset(of: present) {
            return false
        }

        let data: Data
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            data = try encoder.encode(SyncFile(format: SyncFile.currentFormat, deviceID: ownID, entries: own))
        } catch {
            throw RunFailure(text: Text.ownWriteFailed, underlying: error)
        }
        do {
            try await folder.write(name, data)
        } catch {
            throw RunFailure(text: Text.ownWriteFailed, underlying: error)
        }
        // Datum und Grösse der neuen Datei meldet erst der nächste `list()`; dann wird sie einmal
        // gelesen und gemerkt.
        if generation == configGeneration {
            ownFileMemo = nil
        }
        return true
    }

    static func fileName(for deviceID: String) -> String {
        "maat-\(deviceID)\(fileSuffix)"
    }

    // MARK: Einstellungen

    private func ensureLoaded() async {
        guard !loaded else { return }
        let generation = configGeneration
        guard let records = try? await store.all(AppSetting.self) else { return }
        guard !loaded, generation == configGeneration else { return }
        loaded = true
        let storedBookmark = records.first { $0.key == Self.bookmarkKey }.flatMap { Data(base64Encoded: $0.value) }
        bookmark = storedBookmark
        displayName = storedBookmark == nil ? nil : records.first { $0.key == Self.nameKey }?.value
        folderReady = false
        if storedBookmark != nil, current == .notConfigured {
            current = .idle(lastRun: nil)
        }
    }

    /// Genau ein Datensatz je Schlüssel; überzählige werden entfernt. Eine Änderung, atomar.
    private func writeSettings(bookmark: Data, name: String) async throws {
        let records = try await store.all(AppSetting.self)
        var changes: [RecordChange] = []
        for (key, value) in [(Self.bookmarkKey, bookmark.base64EncodedString()), (Self.nameKey, name)] {
            let matching = records.filter { $0.key == key }
            let id = matching.first?.id ?? MaatID()
            changes.append(.upsert(AppSetting(id: id, key: key, value: value)))
            for extra in matching.dropFirst() {
                changes.append(.delete(.appSetting, extra.id))
            }
        }
        try await store.apply(changes)
    }

    private func resetMemo() {
        ownFileMemo = nil
        foreignStamps = [:]
    }

    // MARK: Zustand

    private func publish(_ state: SyncState) {
        current = state
        for continuation in subscribers.values {
            continuation.yield(state)
        }
    }

    private func removeSubscriber(_ id: Int) {
        subscribers[id] = nil
    }
}
