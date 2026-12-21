import Darwin
import Foundation
import Security

/// Why the helper couldn't reach the app, or the app couldn't start listening.
public enum ControlError: LocalizedError {
    case notRunning, alreadyRunning, failed(String)
    public var errorDescription: String? {
        switch self {
        case .notRunning: "Timelapse Studio isn’t running."
        case .alreadyRunning: "Another copy of Timelapse Studio is already listening."
        case .failed(let why): why
        }
    }
}

/// The app and its helper talk over a Unix socket in the user's own Library folder.
/// There is no network port, and other accounts on this Mac can't open the file.
/// Each call is one connection: one line of JSON each way.
public enum ControlSocket {
    /// In the App Store build both are sandboxed and meet in their shared App Group folder; otherwise in Application Support.
    public static let defaultPath: String = {
        if let group = appGroup, let shared = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) {
            return shared.appending(path: "control.sock").path
        }
        return URL.applicationSupportDirectory.appending(path: "Timelapse Studio/control.sock").path
    }()

    /// The first App Group in this program's entitlements, if it was signed with one.
    public static var appGroup: String? {
        guard let task = SecTaskCreateFromSelf(nil),
              let groups = SecTaskCopyValueForEntitlement(task, "com.apple.security.application-groups" as CFString, nil) as? [String] else { return nil }
        return groups.first
    }

    /// Makes a socket and calls `use` (connect or bind) with the address. Returns the descriptor.
    static func open(_ path: String, _ use: (Int32, UnsafePointer<sockaddr>, socklen_t) -> Int32) throws -> Int32 {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let size = MemoryLayout.size(ofValue: address.sun_path)
        guard path.utf8.count < size else { throw ControlError.failed("The path to the control socket is too long.") }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8) }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw ControlError.failed(String(cString: strerror(errno))) }
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        let result = withUnsafePointer(to: &address) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { use(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard result == 0 else { close(fd); throw ControlError.notRunning }
        return fd
    }

    /// Reads up to a newline. Nil if the other side went away first or sent more than `limit`.
    static func readLine(_ fd: Int32, limit: Int) -> Data? {
        var data = Data(), chunk = [UInt8](repeating: 0, count: 65536)
        while data.count <= limit {
            let n = read(fd, &chunk, chunk.count)
            if n < 0 && errno == EINTR { continue }
            guard n > 0 else { return nil }
            if let end = chunk[..<n].firstIndex(of: 10) { data.append(contentsOf: chunk[..<end]); return data }
            data.append(contentsOf: chunk[..<n])
        }
        return nil
    }

    /// Writes `data` and a newline. False if the other side went away.
    static func writeLine(_ data: Data, to fd: Int32) -> Bool {
        (data + [10]).withUnsafeBytes { bytes in
            var sent = 0
            while sent < bytes.count {
                let n = write(fd, bytes.baseAddress! + sent, bytes.count - sent)
                if n < 0 && errno == EINTR { continue }
                guard n > 0 else { return false }
                sent += n
            }
            return true
        }
    }
}

/// The helper's side: sends one request to the app.
public enum ControlClient {
    /// Blocks until the app replies.
    public static func send(_ message: Data, to path: String = ControlSocket.defaultPath) throws -> Data {
        let fd = try ControlSocket.open(path) { connect($0, $1, $2) }
        defer { close(fd) }
        guard ControlSocket.writeLine(message, to: fd), let reply = ControlSocket.readLine(fd, limit: 64 << 20) else {
            throw ControlError.failed("Timelapse Studio closed before it finished. Check get_status before trying again.")
        }
        return reply
    }
}

/// The app's side: accepts connections from the same user and passes each request to `handle`.
public final class ControlServer: @unchecked Sendable {
    private let fd: Int32
    private let path: String
    private let lock = NSLock()
    private var stopped = false

    /// Starts listening. Throws `alreadyRunning` if another copy of the app answers on `path`.
    public init(path: String = ControlSocket.defaultPath, handle: @escaping @Sendable (Data) async -> Data) throws {
        self.path = path
        if let other = try? ControlSocket.open(path, { connect($0, $1, $2) }) { close(other); throw ControlError.alreadyRunning }
        // Nobody answered, so anything still here was left by a crash. Only ever remove a socket.
        var info = stat()
        if lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFSOCK { unlink(path) }
        try FileManager.default.createDirectory(at: URL(filePath: path).deletingLastPathComponent(), withIntermediateDirectories: true)
        do { fd = try ControlSocket.open(path) { bind($0, $1, $2) } } catch { throw ControlError.failed("The control socket couldn’t be created.") }
        // Nobody can connect before listen(), so there is no moment when the permissions are too open.
        guard chmod(path, 0o600) == 0, listen(fd, 16) == 0 else { close(fd); throw ControlError.failed(String(cString: strerror(errno))) }
        let fd = fd
        Thread.detachNewThread { [weak self] in
            while true {
                let client = accept(fd, nil, nil)
                if client < 0 {
                    if self?.lock.withLock({ self?.stopped }) ?? true { return }
                    if errno != EINTR && errno != ECONNABORTED { usleep(100_000) }
                    continue
                }
                Thread.detachNewThread { ControlServer.serve(client, handle) }
            }
        }
    }

    /// Reads one request, answers it, and closes the connection. Other users' connections are dropped.
    private static func serve(_ fd: Int32, _ handle: @escaping @Sendable (Data) async -> Data) {
        var on: Int32 = 1, user = uid_t.max, group = gid_t.max
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        guard getpeereid(fd, &user, &group) == 0, user == getuid(), let request = ControlSocket.readLine(fd, limit: 4 << 20) else { close(fd); return }
        Task {
            let reply = await handle(request)
            Thread.detachNewThread { _ = ControlSocket.writeLine(reply, to: fd); close(fd) }
        }
    }

    /// Stops accepting connections. Safe to call more than once.
    public func stop(removingFile: Bool = true) {
        guard lock.withLock({ defer { stopped = true }; return !stopped }) else { return }
        if removingFile { unlink(path) }
        shutdown(fd, SHUT_RDWR)
        close(fd)
    }
}
