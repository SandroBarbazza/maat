import Foundation

/// Brücke zum vom Nutzer gewählten Ordner (Plan §2.4 F22), nur Foundation.
///
/// Löst das Lesezeichen auf (zuerst sicherheitsbezogen, sonst als einfaches Lesezeichen), öffnet
/// den sicherheitsbezogenen Zugriff für jede Operation und schliesst ihn danach wieder. Lesen und
/// Schreiben laufen über `NSFileCoordinator`; geschrieben wird atomar als ganze Datei. Die
/// Dateioperationen laufen auf einer eigenen seriellen Warteschlange, damit ein Warten auf den
/// Ordner (z. B. das Laden einer Datei aus der Cloud) keinen Thread des Swift-Pools blockiert.
///
/// Ohne Lesezeichen werfen alle Operationen `MaatError.unavailable`. Namen mit `/` oder `..`
/// werden mit `MaatError.invalidInput` abgelehnt; ausserhalb des Ordners entsteht nie etwas.
public final class FileSyncFolder: SyncFolderAccess, @unchecked Sendable {
    private struct Folder {
        let url: URL
        let securityScoped: Bool
    }

    private static let suffix = ".journal.json"
    private static let unavailableText = "Der Ordner für den Abgleich ist nicht erreichbar."

    private let lock = NSLock()
    /// Nur unter `lock` lesen oder schreiben.
    private var folder: Folder?
    private let queue = DispatchQueue(label: "maat.sync.folder", qos: .utility)

    public init() {}

    // MARK: SyncFolderAccess

    public func use(bookmark: Data?) async throws -> Data? {
        guard let bookmark else {
            setFolder(nil)
            return nil
        }
        return try await perform {
            do {
                let (resolved, isStale) = try Self.resolve(bookmark)
                self.setFolder(resolved)
                guard isStale else { return nil }
                return Self.renewedBookmark(for: resolved)
            } catch {
                self.setFolder(nil)
                throw MaatError.unavailable(Self.unavailableText)
            }
        }
    }

    public func list() async throws -> [SyncFileInfo] {
        let folder = try currentFolder()
        return try await perform {
            try Self.withAccess(folder) {
                var coordinationError: NSError?
                var result: Result<[SyncFileInfo], any Error> = .failure(MaatError.unavailable(Self.unavailableText))
                NSFileCoordinator().coordinate(
                    readingItemAt: folder.url,
                    options: [.immediatelyAvailableMetadataOnly],
                    error: &coordinationError
                ) { url in
                    result = Result { try Self.listFiles(in: url) }
                }
                guard coordinationError == nil, let infos = try? result.get() else {
                    throw MaatError.unavailable(Self.unavailableText)
                }
                return infos
            }
        }
    }

    public func read(_ name: String) async throws -> Data {
        try Self.validate(name)
        let folder = try currentFolder()
        return try await perform {
            try Self.withAccess(folder) {
                let target = folder.url.appendingPathComponent(name, isDirectory: false)
                var coordinationError: NSError?
                var result: Result<Data, any Error> = .failure(MaatError.unavailable(Self.unavailableText))
                NSFileCoordinator().coordinate(readingItemAt: target, options: [], error: &coordinationError) { url in
                    result = Result { try Data(contentsOf: url) }
                }
                guard coordinationError == nil, let data = try? result.get() else {
                    throw MaatError.unavailable(Self.unavailableText)
                }
                return data
            }
        }
    }

    public func write(_ name: String, _ data: Data) async throws {
        try Self.validate(name)
        let folder = try currentFolder()
        try await perform {
            try Self.withAccess(folder) {
                var isDirectory: ObjCBool = false
                guard FileManager.default.fileExists(atPath: folder.url.path, isDirectory: &isDirectory),
                      isDirectory.boolValue else {
                    throw MaatError.unavailable(Self.unavailableText)
                }
                let target = folder.url.appendingPathComponent(name, isDirectory: false)
                var coordinationError: NSError?
                var result: Result<Void, any Error> = .failure(MaatError.unavailable(Self.unavailableText))
                NSFileCoordinator().coordinate(writingItemAt: target, options: [.forReplacing], error: &coordinationError) { url in
                    result = Result { try data.write(to: url, options: [.atomic]) }
                }
                guard coordinationError == nil, (try? result.get()) != nil else {
                    throw MaatError.unavailable(Self.unavailableText)
                }
            }
        }
    }

    // MARK: Intern

    private func setFolder(_ folder: Folder?) {
        lock.lock()
        self.folder = folder
        lock.unlock()
    }

    private func currentFolder() throws -> Folder {
        lock.lock()
        let folder = self.folder
        lock.unlock()
        guard let folder else {
            throw MaatError.unavailable(Self.unavailableText)
        }
        return folder
    }

    /// Führt eine blockierende Dateioperation auf der eigenen Warteschlange aus.
    private func perform<T: Sendable>(_ body: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<T, any Error>) in
            queue.async {
                continuation.resume(with: Result { try body() })
            }
        }
    }

    /// Ein einzelner Dateiname im Ordner: nicht leer, kein `/`, kein `..`, kein Nullzeichen.
    private static func validate(_ name: String) throws {
        guard !name.isEmpty,
              name != ".",
              !name.contains("/"),
              !name.contains(".."),
              !name.contains("\u{0}") else {
            throw MaatError.invalidInput("Ungültiger Dateiname für den Abgleich.")
        }
    }

    /// Zuerst als sicherheitsbezogenes Lesezeichen, sonst als einfaches.
    private static func resolve(_ bookmark: Data) throws -> (Folder, Bool) {
        var isStale = false
        #if os(macOS)
        if let url = try? URL(
            resolvingBookmarkData: bookmark,
            options: [.withSecurityScope, .withoutUI],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        ) {
            return (Folder(url: url, securityScoped: true), isStale)
        }
        isStale = false
        let url = try URL(resolvingBookmarkData: bookmark, options: [.withoutUI], relativeTo: nil, bookmarkDataIsStale: &isStale)
        return (Folder(url: url, securityScoped: false), isStale)
        #else
        let url = try URL(resolvingBookmarkData: bookmark, options: [], relativeTo: nil, bookmarkDataIsStale: &isStale)
        return (Folder(url: url, securityScoped: true), isStale)
        #endif
    }

    /// Neues Lesezeichen derselben Art; `nil`, wenn es sich nicht erzeugen lässt.
    private static func renewedBookmark(for folder: Folder) -> Data? {
        try? withAccess(folder) {
            #if os(macOS)
            let options: URL.BookmarkCreationOptions = folder.securityScoped ? [.withSecurityScope] : []
            #else
            let options: URL.BookmarkCreationOptions = []
            #endif
            return try folder.url.bookmarkData(options: options, includingResourceValuesForKeys: nil, relativeTo: nil)
        }
    }

    /// Öffnet den sicherheitsbezogenen Zugriff für die Dauer von `body`. Scheitert das Öffnen
    /// (etwa bei einem einfachen Lesezeichen), läuft `body` trotzdem.
    private static func withAccess<T>(_ folder: Folder, _ body: () throws -> T) throws -> T {
        let started = folder.url.startAccessingSecurityScopedResource()
        defer {
            if started {
                folder.url.stopAccessingSecurityScopedResource()
            }
        }
        return try body()
    }

    private static func listFiles(in directory: URL) throws -> [SyncFileInfo] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        let urls = try FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants]
        )
        var infos: [SyncFileInfo] = []
        for url in urls where url.lastPathComponent.hasSuffix(suffix) {
            let values = try url.resourceValues(forKeys: Set(keys))
            guard values.isRegularFile == true else { continue }
            infos.append(SyncFileInfo(
                name: url.lastPathComponent,
                modifiedAt: values.contentModificationDate ?? Date(timeIntervalSince1970: 0),
                size: values.fileSize ?? 0
            ))
        }
        return infos.sorted { $0.name < $1.name }
    }
}
