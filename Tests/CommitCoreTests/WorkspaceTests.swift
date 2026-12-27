import Foundation
import XCTest
@testable import CommitCore

final class WorkspaceTests: XCTestCase {
    func testAutomaticSyncIsOptInAndBacksOffAfterFailure() throws {
        var project = try Project(remote: "git@host:org/core.git")
        let now = Date()
        XCTAssertFalse(project.needsSync(now: now, lastAttempt: nil))
        project.automaticSync = true
        XCTAssertTrue(project.needsSync(now: now, lastAttempt: nil))
        project.synchronizedAt = now
        XCTAssertFalse(project.needsSync(now: now.addingTimeInterval(299), lastAttempt: nil))
        XCTAssertTrue(project.needsSync(now: now.addingTimeInterval(300), lastAttempt: nil))
        XCTAssertFalse(project.needsSync(now: now.addingTimeInterval(450), lastAttempt: now.addingTimeInterval(300)))
    }

    func testRememberSourcesAndProjectSelection() throws {
        var prefs = Preferences()
        var original = Project(folder: URL(filePath: "/sample/a/core"))
        original.source = .tracking
        prefs.add(original)
        let remote = try Project(remote: "  git@host:org/core.git \n")
        prefs.add(remote)
        prefs.add(Project(folder: URL(filePath: "/sample/a/core")))
        XCTAssertEqual(prefs.projects.count, 2)
        XCTAssertEqual(prefs.project, original)
        XCTAssertEqual(prefs.visible, [original])
        XCTAssertNotEqual(prefs.projects.label(for: original), prefs.projects.label(for: remote))
        prefs.selection = nil
        XCTAssertEqual(prefs.visible.count, 2)
        let saved = try JSONEncoder().encode(prefs)
        XCTAssertEqual(try JSONDecoder().decode(Preferences.self, from: saved), prefs)
        prefs.selection = remote.id
        prefs.removeSelection()
        XCTAssertEqual(prefs.visible, [original])
        XCTAssertEqual(prefs.projects, [original])
    }

    func testShallowBranchDoesNotBorrowParentsFromFullClone() {
        let shallow = Project(folder: URL(filePath: "/sample/shallow"))
        let full = Project(folder: URL(filePath: "/sample/full"))
        let now = Date()
        func commit(_ id: String, parents: [String] = []) -> Commit {
            Commit(id: id, parents: parents, date: now, author: id, email: "\(id)@example.org", title: id)
        }
        let branches = [Branch(name: "main", tip: "b")]
        let partial = History(commits: [commit("b")], branches: branches, email: nil, shallow: true)
        let complete = History(commits: [commit("b", parents: ["a"]), commit("a")],
                               branches: branches, email: nil, shallow: false)
        func stats(_ branch: String? = nil, email: String? = nil) -> Statistics {
            Report(entries: [(shallow, partial), (full, complete)],
                   query: Query(projects: [shallow, full], span: .week, branch: branch, email: email),
                   errors: [], now: now, calendar: .current).stats
        }
        XCTAssertEqual(stats().lifetime, 2)
        XCTAssertEqual(stats().branches, [BranchCount(name: "full / main", count: 2),
                                          BranchCount(name: "shallow / main", count: 1)])
        XCTAssertEqual(stats("shallow / main").records.map(\.id), ["b"])
        XCTAssertEqual(stats("full / main").lifetime, 2)
        XCTAssertEqual(stats("shallow / main", email: "a@example.org").lifetime, 0)
        XCTAssertEqual(stats("full / main", email: "a@example.org").records.map(\.id), ["a"])
    }

    func testSharedHistoryAcrossProjects() throws {
        let first = Project(folder: URL(filePath: "/sample/a"))
        let second = Project(folder: URL(filePath: "/sample/b"))
        let now = Date()
        let a = Commit(id: "a", parents: [], date: now, author: "A", email: "a@example.org", title: "A")
        let b = Commit(id: "b", parents: ["a"], date: now, author: "B", email: "b@example.org", title: "B")
        let log1 = History(commits: [a], branches: [Branch(name: "main", tip: "a")], email: a.email, shallow: false)
        let log2 = History(commits: [b, a], branches: [Branch(name: "main", tip: "b")], email: b.email, shallow: false)
        func report(_ branch: String? = nil, _ email: String? = nil) -> Report {
            Report(entries: [(first, log1), (second, log2)],
                   query: Query(projects: [first, second], span: .week, branch: branch, email: email),
                   errors: [], now: now, calendar: .current)
        }
        let all = report()
        XCTAssertEqual(all.origins["a"], "a、b")
        XCTAssertEqual(all.stats.today, 2)
        XCTAssertEqual(all.stats.branches.map(\.count), [2, 1])
        XCTAssertNil(all.identity)
        XCTAssertEqual(report("a / main").stats.records, [a])
        XCTAssertEqual(report("b / main", "B@example.org").stats.records, [b])
        XCTAssertEqual(report("old").stats.today, 2)
    }
}
