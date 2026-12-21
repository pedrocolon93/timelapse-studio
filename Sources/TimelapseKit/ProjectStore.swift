import Foundation

/// A photo folder and its settings.
public struct Project: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var name: String
    public var folder: URL
    /// Finds the folder again after it has been moved or renamed.
    public var bookmark: Data?
    public var settings = ProjectSettings()
    public var frameCount = 0
    public var width = 0
    public var height = 0
    public var modified = Date.now
    /// Cached picture shown in the project list.
    public var cover: String?

    public init(folder: URL) {
        self.folder = folder
        name = folder.lastPathComponent
        #if os(macOS)
        bookmark = Project.bookmark(for: folder)
        #endif
    }

    /// Where the folder is now, or nil if it is gone.
    public func resolvedFolder() -> URL? {
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue { return folder }
        #if os(macOS)
        var stale = false
        guard let bookmark, let url = (try? URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI], bookmarkDataIsStale: &stale))
                ?? (try? URL(resolvingBookmarkData: bookmark, options: .withoutUI, bookmarkDataIsStale: &stale)),
              FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
        #else
        return nil
        #endif
    }

    #if os(macOS)
    /// A security-scoped bookmark, so the sandboxed app can read the folder after a relaunch. Falls back to a plain one.
    public static func bookmark(for folder: URL) -> Data? {
        (try? folder.bookmarkData(options: .withSecurityScope)) ?? (try? folder.bookmarkData())
    }

    /// Finds the folder and starts sandbox access to it. Nil if the folder is gone.
    public func accessFolder() -> FolderAccess? {
        var stale = false
        if let bookmark, let url = try? URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI], bookmarkDataIsStale: &stale) {
            let scoped = url.startAccessingSecurityScopedResource()
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue {
                return FolderAccess(url: url, scoped: scoped, newBookmark: stale || url != folder ? Project.bookmark(for: url) : nil)
            }
            if scoped { url.stopAccessingSecurityScopedResource() }
        }
        // An older plain bookmark, or none: the folder is reachable without a scope, as outside the sandbox.
        guard let url = resolvedFolder() else { return nil }
        return FolderAccess(url: url, scoped: false, newBookmark: Project.bookmark(for: url))
    }
    #endif
}

#if os(macOS)
/// Sandbox access to a project's folder, held until `stop()`.
public final class FolderAccess {
    public let url: URL
    /// A replacement bookmark to save, when the old one was stale, plain or pointed elsewhere.
    public let newBookmark: Data?
    private var scoped: Bool

    init(url: URL, scoped: Bool, newBookmark: Data?) { self.url = url; self.scoped = scoped; self.newBookmark = newBookmark }

    public func stop() {
        if scoped { url.stopAccessingSecurityScopedResource() }
        scoped = false
    }
    deinit { stop() }
}
#endif

/// Keeps projects as small JSON files. The photos themselves are never touched.
public final class ProjectStore {
    private let directory: URL
    public init(directory: URL) {
        self.directory = directory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    public func all() -> [Project] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }
            .compactMap { try? JSONDecoder().decode(Project.self, from: Data(contentsOf: $0)) }
            .sorted { $0.modified > $1.modified }
    }

    public func save(_ project: Project) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(project).write(to: url(project), options: .atomic)
    }

    public func delete(_ project: Project) { try? FileManager.default.removeItem(at: url(project)) }
    private func url(_ p: Project) -> URL { directory.appending(path: p.id.uuidString + ".json") }
}
