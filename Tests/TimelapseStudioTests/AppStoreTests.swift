import Foundation
import Testing
import TimelapseCore
@testable import TimelapseStudio

@Suite struct AppStoreTests {
    @Test func tipProductIDsFollowTheBundleID() {
        #expect(Tip.productIDs(bundleID: "com.example.app") == ["com.example.app.tip.small", "com.example.app.tip.large", "com.example.app.tip.cake"])
    }

    @Test func purchaseOutcomesMapToStates() {
        #expect(TipState.after(.bought(verified: true)) == .thanks)
        if case .failed = TipState.after(.bought(verified: false)) {} else { Issue.record("an unverified purchase should fail") }
        #expect(TipState.after(.pending) == .pending)
        #expect(TipState.after(.cancelled) == .ready)
        #expect(TipState.after(.failed("No network")) == .failed("No network"))
        #expect(TipState.buying("x").isBusy && !TipState.ready.isBusy)
    }

    @Test func bugReportLinkIsPrefilledAndEncoded() {
        let url = GitHubLinks.bugReport(appVersion: "1.0 (7)", macOS: "15.2.0")
        #expect(url.absoluteString == "https://github.com/pedrocolon93/timelapse-studio/issues/new?template=bug_report.yml&version=1.0%20%287%29&macos=15.2.0")
        let odd = GitHubLinks.newIssue(template: "t.yml", ["a": "x&y=z+/é"])
        #expect(odd.query == "template=t.yml&a=x%26y%3Dz%2B%2F%C3%A9")
        let items = URLComponents(url: odd, resolvingAgainstBaseURL: false)?.queryItems
        #expect(items?.last?.value == "x&y=z+/é")
    }

    @Test func featureLinkUsesItsTemplate() {
        #expect(GitHubLinks.featureRequest(appVersion: "2.0 (1)").absoluteString.hasSuffix("issues/new?template=feature_request.yml&version=2.0%20%281%29"))
    }

    @Test func exportFolderIsRememberedWithABookmark() throws {
        let defaults = UserDefaults(suiteName: "tl-\(UUID().uuidString)")!
        let dir = FileManager.default.temporaryDirectory.appending(path: "export-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        ExportDestination.choose(dir, defaults: defaults)
        #expect(defaults.string(forKey: ExportDestination.folderKey) == dir.path)
        #expect(defaults.data(forKey: ExportDestination.bookmarkKey) != nil)
        #expect(ExportDestination.folder("").path.hasSuffix("/Movies/Timelapse Studio"))
        #expect(!ExportDestination.folder("").path.contains("/Library/Containers/"))
    }

    @Test func projectBookmarksOpenTheFolder() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "photos-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        var project = Project(folder: dir)
        #expect(project.bookmark != nil)
        let access = try #require(project.accessFolder())
        #expect(access.url.standardizedFileURL.resolvingSymlinksInPath() == dir.standardizedFileURL.resolvingSymlinksInPath())
        access.stop()
        // An older plain bookmark still works, and comes back with a replacement.
        project.bookmark = try dir.bookmarkData()
        project.folder = URL(filePath: "/nowhere")
        let old = try #require(project.accessFolder())
        #expect(old.url.lastPathComponent == dir.lastPathComponent && old.newBookmark != nil)
    }
}
