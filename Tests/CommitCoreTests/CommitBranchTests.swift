import Foundation
import XCTest
@testable import CommitCore

final class CommitBranchTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_750_000_000)
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private func commit(
        _ id: String, _ parents: [String] = [], age: Int = 0, email: String = "me@example.org"
    ) -> Commit {
        Commit(id: id, parents: parents, date: now.addingTimeInterval(-Double(age) * 86_400),
               author: "Author", email: email, title: id)
    }

    func testMergeListsEveryContainingBranchExactlyOnce() {
        let history = History(commits: [
            commit("merge", ["left", "right"]), commit("left", ["base"]),
            commit("right", ["base"]), commit("base")
        ], branches: [
            Branch(name: "main", tip: "merge"), Branch(name: "feature/left", tip: "left"),
            Branch(name: "feature/right", tip: "right")
        ], email: nil, shallow: false)
        let stats = Statistics(history: history, days: nil, email: nil, branch: nil,
                               now: now, calendar: calendar)

        XCTAssertEqual(stats.branchNames(containing: "merge"), ["main"])
        XCTAssertEqual(stats.branchNames(containing: "left"), ["feature/left", "main"])
        XCTAssertEqual(stats.branchNames(containing: "right").sorted(), ["feature/right", "main"])
        XCTAssertEqual(stats.branchNames(containing: "base").sorted(), ["feature/left", "feature/right", "main"])
        XCTAssertTrue(stats.branchNames(containing: "unknown").isEmpty)
    }

    func testSelectionInSecondBatchLeadsWithoutHidingOtherBranches() {
        let refs = (0..<65).map { Branch(name: "origin/topic/\($0)", tip: "base") }
        let selected = Branch(name: "origin/selected", tip: "tip")
        let history = History(commits: [commit("tip", ["base"]), commit("base")],
                              branches: refs + [selected], email: nil, shallow: false)
        let stats = Statistics(history: history, days: nil, email: nil, branch: selected.name,
                               now: now, calendar: calendar)

        let names = stats.branchNames(containing: "base")
        XCTAssertEqual(names.first, selected.name)
        XCTAssertEqual(names.sorted(), history.branches.map(\.name).sorted())
        XCTAssertEqual(stats.branchNames(containing: "tip"), [selected.name])
    }

    func testWallRecordKeepsBranchesThroughFilteredCommits() {
        let older = commit("older", age: 20)
        let history = History(commits: [
            commit("recent", ["bridge"]), commit("bridge", ["older"], age: 1, email: "other@example.org"), older
        ], branches: [
            Branch(name: "main", tip: "recent"), Branch(name: "release", tip: "bridge")
        ], email: nil, shallow: false)
        let stats = Statistics(history: history, days: 7, email: "me@example.org", branch: nil,
                               now: now, calendar: calendar)

        XCTAssertEqual(stats.records.map(\.id), ["recent"])
        XCTAssertEqual(stats.branchNames(containing: "recent"), ["main"])
        XCTAssertEqual(stats.commits(on: older.date, calendar: calendar), [older])
        XCTAssertEqual(stats.branchNames(containing: older.id).sorted(), ["main", "release"])
    }

    func testSharedHashKeepsProjectNamesAndRespectsShallowBoundary() {
        let partial = Project(folder: URL(filePath: "/sample/partial"))
        let full = Project(folder: URL(filePath: "/sample/full"))
        let refs = [Branch(name: "main", tip: "tip")]
        let shallow = History(commits: [commit("tip")], branches: refs, email: nil, shallow: true)
        let complete = History(commits: [commit("tip", ["base"]), commit("base", age: 1)],
                               branches: refs, email: nil, shallow: false)
        let query = Query(projects: [partial, full], span: .week, branch: "full / main", email: nil)
        let stats = Report(entries: [(partial, shallow), (full, complete)], query: query,
                           errors: [], now: now, calendar: calendar).stats

        XCTAssertEqual(stats.records.map(\.id), ["tip", "base"])
        XCTAssertEqual(stats.branchNames(containing: "tip"), ["full / main", "partial / main"])
        XCTAssertEqual(stats.branchNames(containing: "base"), ["full / main"])
    }
}
