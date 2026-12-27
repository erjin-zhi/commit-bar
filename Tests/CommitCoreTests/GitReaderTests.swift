@testable import CommitCore
import Foundation
import XCTest

final class GitReaderTests: XCTestCase {
    private func repository() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("提交 \(UUID())")
        let repo = root.appendingPathComponent("project")
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        try git(repo, "init", "-q", "-b", "main")
        try git(repo, "config", "user.name", "小 李")
        try git(repo, "config", "user.email", "li@example.com")
        return repo
    }

    @discardableResult
    private func git(_ repo: URL, _ args: String..., time: Int = 1_700_000_000) throws -> String {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        task.arguments = ["-C", repo.path, "-c", "core.hooksPath=/dev/null", "-c", "commit.gpgSign=false"] + args
        var environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("GIT_") }
        environment.merge([
            "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": "/dev/null",
            "GIT_AUTHOR_DATE": "1600000000 +0000", "GIT_COMMITTER_DATE": "\(time) +0000"
        ]) { _, value in value }
        task.environment = environment
        let pipe = Pipe()
        task.standardOutput = pipe
        try task.run()
        let data = try pipe.fileHandleForReading.readToEnd() ?? Data()
        task.waitUntilExit()
        XCTAssertEqual(task.terminationStatus, 0, "git \(args)")
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .newlines)
    }

    func testUnbornHeadAndIdentityChange() throws {
        let repo = try repository()
        XCTAssertThrowsError(try GitReader.read(at: repo.deletingLastPathComponent(), source: .local))
        let empty = try GitReader.read(at: repo, source: .local)
        XCTAssertTrue(empty.commits.isEmpty)
        XCTAssertTrue(empty.branches.isEmpty)
        XCTAssertEqual(empty.email, "li@example.com")
        let before = try GitReader.signature(at: repo, source: .local)
        XCTAssertNil(try GitReader.read(at: repo, source: .local, ifChangedFrom: before))
        try git(repo, "config", "user.email", "new@example.com")
        let updated = try XCTUnwrap(GitReader.read(at: repo, source: .local, ifChangedFrom: before))
        XCTAssertNotEqual(updated.signature, before)
        XCTAssertEqual(updated.history.email, "new@example.com")
    }

    func testMergedHistoryIsUniqueAndOrderedByCommitterTime() throws {
        let repo = try repository()
        try git(repo, "commit", "-q", "--allow-empty", "-m", "首次提交", time: 1_700_000_005)
        let root = try git(repo, "rev-parse", "HEAD")
        let before = try GitReader.signature(at: repo, source: .local)
        try git(repo, "checkout", "-qb", "topic/新功能")
        try git(repo, "commit", "-q", "--allow-empty", "-m", "添加 | 新功能 🔎", time: 1_700_000_001)
        let feature = try git(repo, "rev-parse", "HEAD")
        try git(repo, "checkout", "-q", "main")
        try git(repo, "merge", "-q", "--no-ff", "-m", "合并", "topic/新功能", time: 1_700_000_002)
        let merge = try git(repo, "rev-parse", "HEAD")
        XCTAssertNotEqual(try GitReader.signature(at: repo, source: .local), before)
        let child = repo.appendingPathComponent("子目录")
        try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
        let data = try GitReader.read(at: child, source: .local)
        XCTAssertFalse(data.shallow)
        XCTAssertEqual(data.branches, [Branch(name: "main", tip: merge), Branch(name: "topic/新功能", tip: feature)])
        XCTAssertEqual(data.commits.map(\.id), [root, merge, feature])
        XCTAssertEqual(data.commits.map(\.parents), [[], [root, feature], [root]])
        XCTAssertEqual(data.commits.map(\.title), ["首次提交", "合并", "添加 | 新功能 🔎"])
        XCTAssertEqual(data.commits.first?.author, "小 李")
        XCTAssertEqual(data.commits.first?.date.timeIntervalSince1970, 1_700_000_005)
    }

    func testPickedSubfoldersDeduplicateAndMissingNestedCheckoutCannotFallBackToParent() throws {
        let outer = try repository()
        try git(outer, "commit", "-q", "--allow-empty", "-m", "outer")
        let nested = outer.appendingPathComponent("nested")
        let child = nested.appendingPathComponent("Sources/Core")
        try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
        var prefs = Preferences()
        prefs.add(Project(folder: outer))
        prefs.add(Project(folder: child))
        XCTAssertEqual(prefs.projects.count, 1)
        XCTAssertEqual(prefs.project?.name, "project")

        try git(nested, "init", "-q", "-b", "main")
        prefs.add(Project(folder: child))
        XCTAssertEqual(prefs.projects.count, 2)
        XCTAssertEqual(prefs.project?.name, "nested")
        let signature = try GitReader.signature(at: nested, source: .local)
        try FileManager.default.moveItem(at: nested.appendingPathComponent(".git"),
                                         to: nested.appendingPathComponent("moved"))
        for source in GitSource.allCases {
            XCTAssertThrowsError(try GitReader.read(at: nested, source: source, ifChangedFrom: signature))
        }
    }

    func testTrackingExcludesSymbolicHeadAndLocalOnlyCommits() throws {
        let repo = try repository()
        try git(repo, "commit", "-q", "--allow-empty", "--allow-empty-message", "-m", "")
        let root = try git(repo, "rev-parse", "HEAD")
        try git(repo, "update-ref", "refs/remotes/origin/main", root)
        try git(repo, "symbolic-ref", "refs/remotes/origin/HEAD", "refs/remotes/origin/main")
        let remote = try GitReader.signature(at: repo, source: .tracking)
        try git(repo, "commit", "-q", "--allow-empty", "-m", "local")
        let data = try GitReader.read(at: repo, source: .tracking)
        XCTAssertEqual(data.branches, [Branch(name: "origin/main", tip: root)])
        XCTAssertEqual(data.commits.map(\.id), [root])
        XCTAssertEqual(data.commits.first?.title, "")
        XCTAssertEqual(try GitReader.signature(at: repo, source: .tracking), remote)
    }

    func testDetachedWorktreeAndShallowBareClone() throws {
        let repo = try repository()
        try git(repo, "commit", "-q", "--allow-empty", "-m", "root")
        try git(repo, "commit", "-q", "--allow-empty", "-m", "main")
        let root = repo.deletingLastPathComponent()
        let other = root.appendingPathComponent("另一份")
        try git(repo, "worktree", "add", "-q", "--detach", other.path, "HEAD")
        try git(other, "commit", "-q", "--allow-empty", "-m", "detached")
        let detached = try git(other, "rev-parse", "HEAD")
        let data = try GitReader.read(at: other, source: .local)
        let subfolder = other.appendingPathComponent("Sources")
        try FileManager.default.createDirectory(at: subfolder, withIntermediateDirectories: true)
        XCTAssertEqual(Project(folder: subfolder).location, Project(folder: other).location)
        XCTAssertNotNil(try GitReader.read(at: other, source: .local, ifChangedFrom: nil))
        XCTAssertTrue(data.branches.contains { $0.tip == detached })
        XCTAssertEqual(data.commits.count, 3)
        XCTAssertEqual(try GitReader.read(at: repo, source: .local).commits.count, 2)
        let bare = root.appendingPathComponent("bare.git")
        try git(repo, "clone", "-q", "--bare", "--depth=1", repo.absoluteString, bare.path)
        let shallow = try GitReader.read(at: bare, source: .local)
        XCTAssertEqual(Project(folder: bare.appendingPathComponent("refs")).location, Project(folder: bare).location)
        XCTAssertNotNil(try GitReader.read(at: bare, source: .local, ifChangedFrom: nil))
        XCTAssertTrue(shallow.shallow)
        XCTAssertEqual(shallow.commits.map(\.title), ["main"])
    }
}
