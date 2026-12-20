import Foundation
import Testing
@testable import TimelapseControl

@Suite struct ProtocolTests {
    func ask(_ text: String, call: @escaping (String, [String: Any]) -> [String: Any] = { _, _ in MCP.text("ok") }) -> [String: Any]? {
        MCP.respond(to: Data(text.utf8), call: call).map { try! JSONSerialization.jsonObject(with: $0) as! [String: Any] }
    }
    func code(_ r: [String: Any]?) -> Int? { (r?["error"] as? [String: Any])?["code"] as? Int }

    @Test func handshakeDoesNotNeedTheApp() {
        let r = ask(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-03-26"}}"#) { _, _ in Issue.record("called the app"); return [:] }
        let result = r?["result"] as? [String: Any]
        #expect(r?["id"] as? Int == 1 && result?["protocolVersion"] as? String == "2025-03-26" && result?["capabilities"] != nil)
        let odd = ask(#"{"jsonrpc":"2.0","id":"a","method":"initialize","params":{"protocolVersion":"1999-01-01"}}"#)
        #expect(odd?["id"] as? String == "a" && (odd?["result"] as? [String: Any])?["protocolVersion"] as? String == MCP.versions[0])
        let list = ask(#"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#)?["result"] as? [String: Any]
        #expect((list?["tools"] as? [[String: Any]])?.count == Tool.all.count)
    }

    @Test func notificationsGetNoReply() {
        #expect(ask(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#) == nil)
    }

    @Test func mistakesGetTheRightError() {
        #expect(code(ask("{oops")) == -32700)
        #expect(code(ask("[]")) == -32600)
        #expect(code(ask(#"{"jsonrpc":"2.0","id":1,"method":"nope"}"#)) == -32601)
        #expect(code(ask(#"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"nope"}}"#)) == -32602)
    }

    @Test func badArgumentsNeverReachTheApp() {
        for args in [#"{"deflicker":{"strength":5}}"#, #"{"deflicker":{"strength":true}}"#, #"{"fps":"24"}"#, #"{"fps":23}"#, #"{"speed":1}"#, #"{"codec":"av1"}"#, #"{"deflicker":{"method":"mean"}}"#] {
            let r = ask(#"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"update_settings","arguments":\#(args)}}"#) { _, _ in Issue.record("accepted \(args)"); return [:] }
            #expect((r?["result"] as? [String: Any])?["isError"] as? Bool == true)
        }
        var got: [String: Any] = [:]
        _ = ask(#"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"update_settings","arguments":{"fps":30,"deflicker":{"strength":1}}}}"#) { _, a in got = a; return MCP.text("ok") }
        #expect(got["fps"] as? Int == 30)
    }
}

@Suite struct SocketTests {
    let path = "/tmp/tl-\(UUID().uuidString.prefix(8)).sock"

    @Test func carriesLargeMessagesAndParallelCalls() async throws {
        let server = try ControlServer(path: path) { $0 + $0 }
        defer { server.stop() }
        let mode = try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
        await withTaskGroup(of: Bool.self) { g in
            for i in 0..<8 { g.addTask { [path] in
                let big = Data(repeating: 65 + UInt8(i), count: 300_000)
                return (try? ControlClient.send(big, to: path)) == big + big
            } }
            for await ok in g { #expect(ok) }
        }
    }

    @Test func aLeftoverSocketIsReplacedButALiveOneIsNot() throws {
        let first = try ControlServer(path: path) { _ in Data("1".utf8) }
        #expect(throws: ControlError.self) { try ControlServer(path: path) { _ in Data("2".utf8) } }
        #expect(try ControlClient.send(Data("x".utf8), to: path) == Data("1".utf8))
        first.stop(removingFile: false) // as after a crash
        #expect(throws: ControlError.self) { try ControlClient.send(Data("x".utf8), to: path) }
        let second = try ControlServer(path: path) { _ in Data("2".utf8) }
        defer { second.stop() }
        #expect(try ControlClient.send(Data("x".utf8), to: path) == Data("2".utf8))
    }
}
