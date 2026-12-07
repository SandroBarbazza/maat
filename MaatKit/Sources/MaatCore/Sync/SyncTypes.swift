import Foundation

/// Inhalt einer Journaldatei im gemeinsamen Ordner (L38, C18). Kodiert mit `JSONEncoder` und
/// Standardstrategien für Datum und Daten.
public struct SyncFile: Codable, Sendable, Equatable {
    public static let currentFormat = 1

    public var format: Int
    public var deviceID: String
    public var entries: [ChangeEntry]

    public init(format: Int, deviceID: String, entries: [ChangeEntry]) {
        self.format = format
        self.deviceID = deviceID
        self.entries = entries
    }
}

/// Eine Datei im Ordner, wie die Brücke sie meldet.
public struct SyncFileInfo: Sendable, Equatable {
    public var name: String
    public var modifiedAt: Date
    public var size: Int

    public init(name: String, modifiedAt: Date, size: Int) {
        self.name = name
        self.modifiedAt = modifiedAt
        self.size = size
    }
}

/// Dünne Brücke zum gewählten Ordner; in Tests eine Fälschung.
public protocol SyncFolderAccess: Sendable {
    /// `nil` = kein Ordner. Rückgabe: erneuertes Lesezeichen, falls das System es als veraltet meldet.
    func use(bookmark: Data?) async throws -> Data?
    /// Nur Dateien mit Endung `.journal.json`.
    func list() async throws -> [SyncFileInfo]
    func read(_ name: String) async throws -> Data
    /// Ersetzt die Datei als Ganzes.
    func write(_ name: String, _ data: Data) async throws
}

public enum SyncState: Sendable, Equatable {
    case notConfigured
    case idle(lastRun: Date?)
    case running
    case failed(String)
}

public struct SyncRunReport: Sendable, Equatable {
    public var wroteOwnFile: Bool
    public var merged: MergeReport
    public var skippedFiles: [String]
    public var at: Date

    public init(wroteOwnFile: Bool, merged: MergeReport, skippedFiles: [String], at: Date) {
        self.wroteOwnFile = wroteOwnFile
        self.merged = merged
        self.skippedFiles = skippedFiles
        self.at = at
    }
}

/// Fassade des Abgleichs für die Oberfläche.
public protocol SyncControlling: Sendable {
    func state() async -> SyncState
    func updates() async -> AsyncStream<SyncState>
    func folderName() async -> String?
    func setFolder(bookmark: Data, displayName: String) async throws
    func clearFolder() async throws
    func syncNow() async throws -> SyncRunReport
}

/// Abgleich aus: im Demo-Modus, bei nicht geöffnetem Speicher und überall, wo kein Dienst
/// verdrahtet ist.
public struct DisabledSync: SyncControlling {
    public init() {}

    public func state() async -> SyncState {
        .notConfigured
    }

    /// Ein bereits beendeter Strom: meldet nichts.
    public func updates() async -> AsyncStream<SyncState> {
        AsyncStream { continuation in
            continuation.finish()
        }
    }

    public func folderName() async -> String? {
        nil
    }

    public func setFolder(bookmark: Data, displayName: String) async throws {
        throw MaatError.unavailable("Der Abgleich ist aus.")
    }

    public func clearFolder() async throws {}

    public func syncNow() async throws -> SyncRunReport {
        throw MaatError.unavailable("Der Abgleich ist aus.")
    }
}
