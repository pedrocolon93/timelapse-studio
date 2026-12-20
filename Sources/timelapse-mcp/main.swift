// Started by an AI assistant. Speaks MCP on stdin and stdout, and passes tool calls to the app,
// opening the app first if needed. Listing the tools doesn't open it.
import Foundation
import TimelapseControl

private let launch = NSLock()

/// Timelapse Studio.app/Contents/Helpers/timelapse-mcp
private let app: URL? = {
    guard let me = Bundle.main.executableURL?.resolvingSymlinksInPath() else { return nil }
    let url = me.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    return url.pathExtension == "app" ? url : nil
}()

/// Whether the app answers on its control socket.
private func isListening() -> Bool { (try? ControlClient.send(Data(#"{"tool":"ping"}"#.utf8))) != nil }

/// Opens the app in the background and waits for it to listen. Only one thread does this at a time.
private func openApp() throws {
    try launch.withLock {
        if isListening() { return }
        guard let app else { throw ControlError.notRunning }
        let open = Process()
        open.executableURL = URL(filePath: "/usr/bin/open")
        open.arguments = ["-g", app.path] // in the background
        open.standardOutput = FileHandle.nullDevice // stdout belongs to MCP
        try open.run()
        open.waitUntilExit()
        for _ in 0..<100 { if isListening() { return }; usleep(200_000) }
        throw ControlError.failed("Timelapse Studio didn’t answer. If an older version is open, quit it and try again.")
    }
}

/// Passes a tool call to the app, opening it first if needed. Failures become error results.
private func call(_ name: String, _ arguments: [String: Any]) -> [String: Any] {
    do {
        let request = MCP.encode(["tool": name, "arguments": arguments])
        let reply: Data
        do { reply = try ControlClient.send(request) } catch ControlError.notRunning { try openApp(); reply = try ControlClient.send(request) }
        guard let result = try JSONSerialization.jsonObject(with: reply) as? [String: Any] else { throw ControlError.failed("The app sent a reply that can’t be read.") }
        return result
    } catch { return MCP.text(error.localizedDescription, isError: true) }
}

private let output = NSLock()
private let running = DispatchGroup()
setvbuf(stdout, nil, _IOFBF, 1 << 16)
while let line = readLine() {
    if line.allSatisfy(\.isWhitespace) { continue }
    running.enter()
    // One thread each, so a long wait doesn't hold up other calls.
    Thread.detachNewThread {
        if let reply = MCP.respond(to: Data(line.utf8), call: call) {
            output.withLock { reply.withUnsafeBytes { _ = fwrite($0.baseAddress, 1, $0.count, stdout) }; putchar(10); fflush(stdout) }
        }
        running.leave()
    }
}
running.wait()
