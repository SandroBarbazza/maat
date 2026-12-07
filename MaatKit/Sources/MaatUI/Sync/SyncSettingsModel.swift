import Foundation
import MaatCore
import Observation

/// Abschnitt «Abgleich» der Einstellungen: gewählter Ordner, Stand, letzter Bericht, Fehler.
/// Alle Texte sind feste Sätze; Fehlergründe kommen aus `MaatText` und nennen nie rohe Inhalte.
@MainActor @Observable public final class SyncSettingsModel {
    public private(set) var state: SyncState
    public private(set) var folderName: String?
    public private(set) var lastReport: SyncRunReport?
    public private(set) var errorMessage: String?

    @ObservationIgnored private let environment: AppEnvironment
    @ObservationIgnored private let makeBookmark: @Sendable (URL) throws -> Data

    public init(
        environment: AppEnvironment,
        makeBookmark: @escaping @Sendable (URL) throws -> Data = SyncSettingsModel.systemBookmark
    ) {
        self.environment = environment
        self.makeBookmark = makeBookmark
        self.state = .notConfigured
        self.folderName = nil
        self.lastReport = nil
        self.errorMessage = nil
    }

    /// Zustand und Ordnername aus dem Dienst.
    public func load() async {
        state = await environment.sync.state()
        folderName = await environment.sync.folderName()
    }

    /// Übernimmt Zustandsmeldungen des Dienstes, bis die aufrufende Aufgabe endet.
    public func start() async {
        let updates = await environment.sync.updates()
        for await update in updates {
            state = update
            if update == .notConfigured {
                folderName = nil
            }
        }
    }

    /// Erzeugt das Lesezeichen und übergibt es mit dem Ordnernamen an den Dienst.
    public func chooseFolder(_ url: URL) async {
        errorMessage = nil
        let bookmark: Data
        do {
            bookmark = try makeBookmark(url)
        } catch {
            errorMessage = MaatText.failure("Der Ordner konnte nicht übernommen werden.", error)
            return
        }
        let name = url.lastPathComponent
        do {
            try await environment.sync.setFolder(bookmark: bookmark, displayName: name)
            folderName = name
            errorMessage = nil
        } catch {
            errorMessage = MaatText.failure("Der Ordner konnte nicht übernommen werden.", error)
        }
        state = await environment.sync.state()
    }

    public func removeFolder() async {
        errorMessage = nil
        do {
            try await environment.sync.clearFolder()
            folderName = nil
            lastReport = nil
        } catch {
            errorMessage = MaatText.failure("Der Ordner konnte nicht entfernt werden.", error)
        }
        state = await environment.sync.state()
    }

    public func syncNow() async {
        errorMessage = nil
        do {
            lastReport = try await environment.sync.syncNow()
        } catch {
            errorMessage = MaatText.failure("Der Abgleich ist fehlgeschlagen.", error)
        }
        state = await environment.sync.state()
    }

    /// Ein Satz für jeden Zustand; bei einem Fehler mit Grund.
    public func statusText() -> String {
        switch state {
        case .notConfigured:
            return "Aus – kein Ordner gewählt"
        case .idle(let lastRun?):
            return "Zuletzt abgeglichen \(Self.format(lastRun, calendar: environment.clock.calendar))"
        case .idle(nil):
            return "Noch nicht abgeglichen"
        case .running:
            return "Abgleich läuft …"
        case .failed(let reason):
            let trimmed = reason.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "Abgleich gestört" : "Abgleich gestört: \(trimmed)"
        }
    }

    /// Öffnet den sicherheitsbezogenen Zugriff auf die URL aus dem Systemdialog und erzeugt ein
    /// Lesezeichen (auf dem Mac sicherheitsbezogen, sonst ein einfaches).
    public nonisolated static func systemBookmark(_ url: URL) throws -> Data {
        let started = url.startAccessingSecurityScopedResource()
        defer {
            if started {
                url.stopAccessingSecurityScopedResource()
            }
        }
        #if os(macOS)
        if let scoped = try? url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil) {
            return scoped
        }
        #endif
        return try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    private static func format(_ date: Date, calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_CH")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }
}
