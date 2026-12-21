import Foundation

/// Links to the project on GitHub. Bug reports carry only the app and macOS versions.
enum GitHubLinks {
    static let repository = URL(string: "https://github.com/pedrocolon93/timelapse-studio")!

    /// This copy's version, such as "1.0 (3)", and the macOS version, such as "15.2.0".
    static var appVersion: String {
        let info = Bundle.main.infoDictionary ?? [:]
        return "\(info["CFBundleShortVersionString"] as? String ?? "?") (\(info["CFBundleVersion"] as? String ?? "?"))"
    }
    static var macOSVersion: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
    }

    static func bugReport(appVersion: String = appVersion, macOS: String = macOSVersion) -> URL {
        newIssue(template: "bug_report.yml", ["version": appVersion, "macos": macOS])
    }
    static func featureRequest(appVersion: String = appVersion) -> URL {
        newIssue(template: "feature_request.yml", ["version": appVersion])
    }

    /// A new-issue link that fills in the form's fields by their ids.
    static func newIssue(template: String, _ fields: KeyValuePairs<String, String>) -> URL {
        var c = URLComponents(url: repository.appending(path: "issues/new"), resolvingAgainstBaseURL: false)!
        let items = [("template", template)] + fields.map { ($0.key, $0.value) }
        c.percentEncodedQuery = items.map { "\(encode($0.0))=\(encode($0.1))" }.joined(separator: "&")
        return c.url!
    }

    /// Escapes everything except letters, digits and `-._~`.
    private static func encode(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")) ?? ""
    }
}
