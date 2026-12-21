import AppKit

/// Folder access in the App Sandbox, where the app can only read folders the user chose.
enum FolderPermission {
    /// Whether the folder's contents can be listed right now.
    static func canRead(_ folder: URL) -> Bool {
        (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) != nil
    }

    /// Shows an Open panel already in `folder`, so one click grants access. Returns what the user chose.
    @MainActor static func ask(_ folder: URL) async -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.directoryURL = folder
        panel.prompt = "Allow"
        panel.message = "Click Allow to let Timelapse Studio read the photos in “\(folder.lastPathComponent)”."
        NSApp.activate()
        return await withCheckedContinuation { c in
            panel.begin { c.resume(returning: $0 == .OK ? panel.url : nil) }
        }
    }

    /// The user's real home folder. Inside the sandbox, `NSHomeDirectory()` is the app's container.
    static var home: URL {
        guard let dir = getpwuid(getuid())?.pointee.pw_dir else { return URL.homeDirectory }
        return URL(filePath: String(cString: dir), directoryHint: .isDirectory)
    }

    /// Whether the app may create a file in `folder`, or in the nearest parent that exists.
    static func canWrite(to folder: URL) -> Bool {
        var at = folder
        while !FileManager.default.fileExists(atPath: at.path), at.path != "/" { at.deleteLastPathComponent() }
        return FileManager.default.isWritableFile(atPath: at.path)
    }
}
