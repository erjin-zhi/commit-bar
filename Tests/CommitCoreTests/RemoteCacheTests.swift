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

    func testTokenRejectsInvalidCredentialsAndWrongGitLabInstanceBeforeRunningGit() throws {
        let server = try ForgeServer(forge: .gitlab, address: "https://git.example.org:8443/lab")
        for (login, token) in [("", "token"), ("name:pass", "token"), ("name", ""), ("name", "token\n")] {
            XCTAssertThrowsError(try GitAuthorization(server: server, username: login, token: token))
        }
        let auth = try GitAuthorization(server: server, username: "oauth2", token: "fake-test-token")
        let cache = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: cache) }
        for address in [
            "https://git.example.org:8443/lab2/team/project.git",
            "https://git.example.org/lab/team/project.git",
            "https://git.example.org.other:8443/lab/team/project.git",
            "git@git.example.org:lab/team/project.git",
            "https://git.example.org:8443/lab/../team/project.git"
        ] {
            XCTAssertThrowsError(try RemoteCache.synchronize(address: address, directory: cache, authorization: auth) { _ in
                XCTFail("Git must not run for \(address)")
            }) { error in
                XCTAssertFalse(error.localizedDescription.contains("fake-test-token"))
            }
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache.path))
    }

    func testTokenHeaderIsScopedByGitAndAbsentFromArguments() throws {
        for (server, login, project) in [
            (try ForgeServer(forge: .github), "developer", "owner/project"),
            (try ForgeServer(forge: .gitlab, address: "https://git.example.org:8443/lab"), "oauth2", "team/sub/project")
        ] {
            let address = "\(server.baseURL.absoluteString)/\(project).git"
            let cache = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: cache) }
            let token = "fake-test-token"
            let encoded = Data("\(login):\(token)".utf8).base64EncodedString()
            let auth = try GitAuthorization(server: server, username: login, token: token)
            for operation in ["clone", "fetch"] {
                try RemoteCache.synchronize(address: address, directory: cache, authorization: auth) { process in
                    let args = try XCTUnwrap(process.arguments)
                    XCTAssertTrue(args.contains(operation))
                    XCTAssertFalse(args.contains { $0.contains(token) || $0.contains(encoded) })
                    XCTAssertEqual(process.environment?["GIT_ALLOW_PROTOCOL"], "https")
                    XCTAssertEqual(process.environment?["GIT_CONFIG_GLOBAL"], "/dev/null")
                    XCTAssertEqual(process.environment?["GIT_CONFIG_NOSYSTEM"], "1")
                    XCTAssertEqual(process.environment?["GIT_CONFIG_KEY_0"], "credential.helper")
                    XCTAssertEqual(process.environment?["GIT_CONFIG_VALUE_0"], "")
                    // Ask real Git to resolve this process's configuration without using the network.
                    func config(_ target: String) throws -> String {
                        let git = Process()
                        git.executableURL = process.executableURL
                        git.currentDirectoryURL = process.currentDirectoryURL
                        git.environment = process.environment
                        git.arguments = ["config", "--get-urlmatch", "http", target]
                        let pipe = Pipe()
                        git.standardOutput = pipe
                        try git.run()
                        let data = pipe.fileHandleForReading.readDataToEndOfFile()
                        git.waitUntilExit()
                        return String(decoding: data, as: UTF8.self)
                    }
                    let result = try config(address)
                    XCTAssertTrue(result.contains("http.extraheader Authorization: Basic \(encoded)"))
                    XCTAssertTrue(result.contains("http.followredirects false"))
                    XCTAssertFalse(try config(address + "-other").contains(encoded))
                }
                XCTAssertEqual(try Data(contentsOf: cache.appendingPathComponent("commitbar-source")), Data(address.utf8))
            }
        }
    }

    func testBareCacheTracksBranchesAndKeepsOldRefsOnFailure() throws {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let source = temp.appendingPathComponent("source")
        let cache = temp.appendingPathComponent("cache/nested.git")
        let address = "https://example.invalid/team/demo.git"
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

        func sync(authorization: GitAuthorization? = nil) throws {
            try RemoteCache.synchronize(address: address, directory: cache, authorization: authorization) { process in
                _ = try git(XCTUnwrap(process.arguments))
            }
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

        // A stale origin URL must not override the URL chosen by the account.
        let auth = try GitAuthorization(server: ForgeServer(forge: .gitlab, address: "https://example.invalid"),
                                        username: "oauth2", token: "fake-test-token")
        try git(["-C", cache.path, "remote", "set-url", "origin", "https://other.invalid/unrelated.git"])
        try sync(authorization: auth)
        XCTAssertEqual(try git(["-C", cache.path, "remote"]), "origin")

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
