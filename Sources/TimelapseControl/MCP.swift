import Foundation

/// The Model Context Protocol, as far as a server that only offers tools needs it.
public enum MCP {
    /// Protocol versions this server speaks, newest first.
    public static let versions = ["2025-06-18", "2025-03-26", "2024-11-05"]

    /// Sent to the assistant when it connects.
    static let instructions = """
    Timelapse Studio turns a folder of Lightroom-exported photos into a timelapse video; edits show live in the app, can be undone there, and never change the photos. \
    Frames count from 1, and a typical order is open_folder, get_status (to wait for measuring), check_sequence, get_frame, update_settings, export_video, get_status.
    """

    /// The reply to one message, or nil if it needs none. `call` gets a tool's name and checked arguments, and returns an MCP tool result.
    public static func respond(to message: Data, call: (String, [String: Any]) -> [String: Any]) -> Data? {
        guard let parsed = try? JSONSerialization.jsonObject(with: message, options: .fragmentsAllowed) else { return error(nil, -32700, "Not valid JSON.") }
        guard let m = parsed as? [String: Any], let method = m["method"] as? String else {
            // Replies to requests we never make are ignored.
            if let m = parsed as? [String: Any], m["result"] != nil || m["error"] != nil { return nil }
            return error(nil, -32600, "Not a valid request.")
        }
        guard let id = m["id"], !(id is NSNull) else { return nil }
        let params = m["params"] as? [String: Any] ?? [:]
        switch method {
        case "initialize":
            let asked = params["protocolVersion"] as? String ?? ""
            return reply(id, ["protocolVersion": versions.contains(asked) ? asked : versions[0], "capabilities": ["tools": [String: Any]()],
                              "serverInfo": ["name": "timelapse-studio", "title": "Timelapse Studio", "version": "1.0"], "instructions": instructions])
        case "ping": return reply(id, [:])
        case "tools/list": return reply(id, ["tools": Tool.all.map(\.listing)])
        case "tools/call":
            guard let name = params["name"] as? String, let tool = Tool.all.first(where: { $0.name == name }) else { return error(id, -32602, "There is no such tool.") }
            let arguments = params["arguments"] as? [String: Any] ?? [:]
            if let problem = Schema.problem(arguments, tool.schema, "") { return reply(id, text(problem, isError: true)) }
            return reply(id, call(name, arguments))
        default: return error(id, -32601, "“\(method)” isn’t supported.")
        }
    }

    /// A tool result holding one piece of text.
    public static func text(_ s: String, isError: Bool = false) -> [String: Any] {
        ["content": [["type": "text", "text": s]], "isError": isError]
    }

    /// Compact JSON with sorted keys.
    public static func encode(_ object: [String: Any]) -> Data {
        (try? JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes, .sortedKeys])) ?? Data("{}".utf8)
    }

    private static func reply(_ id: Any, _ result: [String: Any]) -> Data { encode(["jsonrpc": "2.0", "id": id, "result": result]) }
    private static func error(_ id: Any?, _ code: Int, _ message: String) -> Data {
        encode(["jsonrpc": "2.0", "id": id ?? NSNull(), "error": ["code": code, "message": message]])
    }
}

/// Checks arguments against the small part of JSON Schema that the tools use.
enum Schema {
    /// What is wrong with `value`, in words for the assistant, or nil if it fits `schema`.
    static func problem(_ value: Any, _ schema: [String: Any], _ path: String) -> String? {
        let name = path.isEmpty ? "The arguments" : "“\(path)”"
        if let options = schema["anyOf"] as? [[String: Any]] {
            return options.contains { problem(value, $0, path) == nil } ? nil : "\(name) has the wrong type."
        }
        let isBool = CFGetTypeID(value as CFTypeRef) == CFBooleanGetTypeID()
        switch schema["type"] as? String {
        case "object":
            guard let object = value as? [String: Any] else { return "\(name) must be an object." }
            let known = schema["properties"] as? [String: [String: Any]] ?? [:]
            for key in schema["required"] as? [String] ?? [] where object[key] == nil { return "“\(join(path, key))” is missing." }
            for (key, v) in object.sorted(by: { $0.key < $1.key }) {
                guard let s = known[key] else { return "“\(join(path, key))” isn’t an option. Use: \(known.keys.sorted().joined(separator: ", "))." }
                if let p = problem(v, s, join(path, key)) { return p }
            }
        case "array":
            guard let list = value as? [Any] else { return "\(name) must be a list." }
            if let items = schema["items"] as? [String: Any] { for v in list { if let p = problem(v, items, path) { return p } } }
        case "boolean": if !isBool { return "\(name) must be true or false." }
        case "string": if !(value is String) { return "\(name) must be text." }
        case "integer", "number":
            guard !isBool, let n = value as? Double, n.isFinite else { return "\(name) must be a number." }
            if schema["type"] as? String == "integer", n != n.rounded() { return "\(name) must be a whole number." }
            if let low = schema["minimum"] as? Double, n < low { return "\(name) can’t be below \(low.formatted())." }
            if let high = schema["maximum"] as? Double, n > high { return "\(name) can’t be above \(high.formatted())." }
        default: break
        }
        if let allowed = schema["enum"] as? [AnyHashable], !allowed.contains(where: { $0 == value as? AnyHashable }) {
            return "\(name) must be one of: \(allowed.map { "\($0)" }.joined(separator: ", "))."
        }
        return nil
    }
    private static func join(_ a: String, _ b: String) -> String { a.isEmpty ? b : a + "." + b }
}
