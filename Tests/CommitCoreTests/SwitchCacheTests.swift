import CommitCore
import Foundation
import XCTest

@MainActor
final class SwitchCacheTests: XCTestCase {
    // One second before midnight UTC. Advance the query clock without sleeping.
    private let start = Date(timeIntervalSince1970: 1_727_999_999)

    private func git(_ folder: URL, _ args: String...) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["-C", folder.path, "-c", "core.hooksPath=/dev/null",
                             "-c", "user.name=Test", "-c", "user.email=test@example.org"] + args
        process.environment = [
            "PATH": "/usr/bin:/bin", "HOME": folder.path, "GIT_CONFIG_GLOBAL": "/dev/null",
            "GIT_CONFIG_NOSYSTEM": "1", "GIT_AUTHOR_DATE": "1727999999 +0000",
            "GIT_COMMITTER_DATE": "1727999999 +0000"
        ]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
    }

    func testSwitchBackExpiryAndForceInvalidateAllDependentReports() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let a = root.appending(path: "one"), b = root.appending(path: "two")
        defer { try? FileManager.default.removeItem(at: root) }
        for folder in [a, b] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try git(folder, "init", "-q", "-b", "main")
        }
        let one = Project(folder: a), two = Project(folder: b)
        let single = Query(projects: [one], span: .week, branch: nil, email: nil)
        let both = Query(projects: [one, two], span: .week, branch: nil, email: nil)
        let workspace = Workspace(cache: root)
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        func read(_ query: Query, at offset: TimeInterval, force: Bool = false) async throws -> Report {
            try await workspace.report(for: query, force: force, now: start.addingTimeInterval(offset), calendar: utc)
        }

        try git(a, "commit", "-q", "--allow-empty", "-m", "first")
        let initial = try await read(single, at: 0)
        XCTAssertEqual(initial.stats.today, 1)
        let firstAggregate = try await read(both, at: 0)
        XCTAssertEqual(firstAggregate.available, 2)

        try git(a, "commit", "-q", "--allow-empty", "-m", "second")
        let quickSwitch = try await read(single, at: 2)
        XCTAssertEqual(quickSwitch.stats.today, 0, "Midnight must invalidate date counts")
        XCTAssertEqual(quickSwitch.stats.lifetime, 1, "Quick switches reuse the last Git check")
        let expired = try await read(single, at: 8)
        XCTAssertEqual(expired.stats.lifetime, 2)
        let updatedAggregate = try await read(both, at: 9)
        XCTAssertEqual(updatedAggregate.stats.lifetime, 2)

        try git(a, "commit", "-q", "--allow-empty", "-m", "third")
        let refreshed = try await read(single, at: 10, force: true)
        XCTAssertEqual(refreshed.stats.lifetime, 3)
        let afterForce = try await read(both, at: 10)
        XCTAssertEqual(afterForce.stats.lifetime, 3)

        try FileManager.default.moveItem(at: a, to: root.appending(path: "moved"))
        let missing = try await read(both, at: 11)
        XCTAssertEqual(missing.errors.count, 1)
        XCTAssertEqual(missing.available, 1)
        XCTAssertEqual(missing.stats.lifetime, 0)
    }
}
