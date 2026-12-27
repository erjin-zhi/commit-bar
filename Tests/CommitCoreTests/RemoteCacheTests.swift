import Foundation
import XCTest
@testable import CommitCore

final class RemoteCacheTests: XCTestCase {
    func testProjectNames() throws {
        for (address, name) in [
            ("https://git.example.org/team/repo.git", "repo"),
            ("https://git.example.org:8443/sub/team/项目/", "项目"),
            ("ssh://git@example.org:2222/a/b.git", "b"),
            ("ssh://work/team/core-kit", "core-kit"),
            ("git@github.com:owner/project.swift.git", "project.swift"),
            ("git@work:/srv/git/repository.git", "repository"),
            ("work_alias:repo.git", "repo")
        ] {
            XCTAssertEqual(try RemoteCache.projectName(for: address), name)
        }
    }

    func testRejectsCredentialsUnsupportedTransportsAndPaths() {
        for address in [
            "", "/tmp/repository", "file:///tmp/repo", "file:repo", "../repo", "git://example.org/a",
            "ssh://example.org:0/repo", "https://example.org:65536/repo",
            "https://name:secret@example.org/x", "https://token@example.org/repo",
            "ssh://git:secret@example.org/a.git", "https://example.org/r?token=secret",
            "https://example.org/r#fragment", "https://example.org/", "https://host/%2e%2e/a",
            "https://example.org/.git", "git@host:../repo", "ext::bad arg", "helper::repo",
            "--upload-pack=program", "-oProxyCommand=program:repo", "git@host:repo\n"
        ] {
            XCTAssertThrowsError(try RemoteCache.projectName(for: address), address) { error in
                XCTAssertFalse(error.localizedDescription.contains("secret"))
            }
        }
    }

    func testBareCacheTracksBranchesAndKeepsOldRefsOnFailure() throws {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let source = temp.appendingPathComponent("source")
        let cache = temp.appendingPathComponent("cache/nested.git")
        let address = "https://example.invalid/demo.git"
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }

        // Restrict Git to the local file transport even if a URL rewrite fails.
        @discardableResult
        func git(_ args: [String]) throws -> String {
            let git = Process()
            git.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            git.currentDirectoryURL = temp
            git.environment = [
                "PATH": "/usr/bin:/bin", "HOME": temp.path, "GIT_ALLOW_PROTOCOL": "file",
                "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": "/dev/null"
            ]
            git.arguments = ["-c", "url.\(source.absoluteString).insteadOf=\(address)",
                             "-c", "clone.defaultRemoteName=upstream",
                             "-c", "user.name=Fixture", "-c", "user.email=test@example.invalid"] + args
            let pipe = Pipe()
            git.standardOutput = pipe
            git.standardError = FileHandle.nullDevice
            try git.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            git.waitUntilExit()
            guard git.terminationStatus == 0 else { throw CocoaError(.fileReadUnknown) }
            return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        }

        func sync() throws {
            try RemoteCache.synchronize(address: address, directory: cache) { _ = try git($0) }
        }
        func refs() throws -> String {
            try git(["-C", cache.path, "for-each-ref", "--format=%(refname)"])
        }

        XCTAssertThrowsError(try sync())
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache.path))

        let local = ["-C", source.path]
        try git(local + ["init", "-b", "main"])
        try git(local + ["config", "uploadpack.allowFilter", "true"])
        try git(local + ["commit", "--allow-empty", "-m", "first"])
        try git(local + ["branch", "topic"])
        try git(local + ["tag", "release"])
        try sync()
        XCTAssertEqual(try git(["-C", cache.path, "rev-parse", "--is-bare-repository"]), "true")
        XCTAssertEqual(try git(["-C", cache.path, "remote"]), "origin")
        try sync()
        XCTAssertEqual(try git(["-C", cache.path, "remote"]), "origin")
        XCTAssertEqual(try refs(), "refs/heads/main\nrefs/heads/topic")
        XCTAssertThrowsError(try RemoteCache.update(address: address, directory: source))
        XCTAssertThrowsError(try RemoteCache.update(address: "work:other", directory: cache))

        // Simulate a cache created before the remote alias was fixed at clone time.
        try git(["-C", cache.path, "remote", "rename", "origin", "upstream"])
        try git(local + ["branch", "-D", "topic"])
        try git(local + ["commit", "--allow-empty", "-m", "second"])
        try git(local + ["branch", "feature/one"])
        try sync()
        XCTAssertEqual(try git(["-C", cache.path, "remote"]), "upstream")
        XCTAssertEqual(try refs(), "refs/heads/feature/one\nrefs/heads/main")
        XCTAssertEqual(try git(["-C", cache.path, "rev-parse", "main"]), try git(local + ["rev-parse", "main"]))

        try FileManager.default.moveItem(at: source, to: temp.appendingPathComponent("offline"))
        XCTAssertThrowsError(try sync())
        XCTAssertEqual(try refs(), "refs/heads/feature/one\nrefs/heads/main")
        let offline = try GitReader.read(at: cache, source: .local)
        XCTAssertEqual(offline.branches.map(\.name), ["feature/one", "main"])
        let stats = Statistics(history: offline, days: nil, email: nil, branch: nil)
        XCTAssertEqual(offline.currentBranch, "main")
        let tip = try XCTUnwrap(offline.branches.last?.tip)
        XCTAssertEqual(stats.branchNames(containing: tip), ["main", "feature/one"])
        XCTAssertEqual(Set(offline.commits.map(\.title)), ["first", "second"])
    }
}
