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
        bookmark = try? folder.bookmarkData()
        #endif
    }

    /// Where the folder is now, or nil if it is gone.
    public func resolvedFolder() -> URL? {
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue { return folder }
        #if os(macOS)
        var stale = false
        guard let bookmark, let url = try? URL(resolvingBookmarkData: bookmark, options: .withoutUI, bookmarkDataIsStale: &stale),
              FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
        #else
        return nil
        #endif
    }
}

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
