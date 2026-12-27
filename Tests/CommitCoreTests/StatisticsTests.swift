import Foundation
import XCTest
import CommitCore

final class StatisticsTests: XCTestCase {
    private var calendar: Calendar {
        var result = Calendar(identifier: .gregorian)
        result.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        return result
    }

    private func time(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private func commit(
        _ id: String, _ date: Date, _ parents: [String] = [], email: String = "me@example.org"
    ) -> Commit {
        Commit(id: id, parents: parents, date: date, author: "Author", email: email, title: id)
    }

    func testMergedHistoryAndAuthorFilteringDoNotDoubleCountSharedAncestors() {
        let history = History(commits: [
            commit("merge", time(28, 18), ["left", "right"], email: "other@example.org"),
            commit("root", time(28, 9), ["outside-shallow-history"]), // clock skew
            commit("left", time(28, 8), ["root"]),
            commit("right", time(27, 22), ["root"])
        ], branches: [
            Branch(name: "right", tip: "right"), Branch(name: "left", tip: "left"),
            Branch(name: "main", tip: "merge")
        ], email: nil, shallow: true)
        let all = Statistics(history: history, days: nil, email: nil, branch: nil,
                             now: time(28, 19), calendar: calendar)
        XCTAssertEqual(all.records.count, 4)
        XCTAssertEqual(all.branches, [
            BranchCount(name: "main", count: 4), BranchCount(name: "left", count: 2),
            BranchCount(name: "right", count: 2)
        ])
        XCTAssertEqual(all.daily.map(\.count), [1, 3])

        let filtered = Statistics(history: history, days: 1, email: "ME@Example.org", branch: "right",
                                  now: time(28, 19), calendar: calendar)
        XCTAssertEqual(filtered.records.map(\.id), ["root"])
        XCTAssertEqual(filtered.today, 1)
        XCTAssertEqual(filtered.lifetime, 2)
        XCTAssertEqual(filtered.branches, [
            BranchCount(name: "left", count: 2), BranchCount(name: "main", count: 2),
            BranchCount(name: "right", count: 1)
        ])
    }

    func testCalendarWindowIncludesFullFirstDayAndFillsGaps() {
        let history = History(commits: [
            commit("future", time(29, 0), ["a"]),
            commit("a", time(28, 11), ["b"]),
            commit("b", time(28, 11, 20), ["c"]),
            commit("c", time(22, 0), ["d"]),
            commit("d", time(21, 23, 59))
        ].sorted { $0.date > $1.date }, branches: [Branch(name: "main", tip: "future")],
        email: nil, shallow: false)
        let stats = Statistics(history: history, days: 7, email: nil, branch: nil,
                               now: time(28, 12), calendar: calendar)
        XCTAssertEqual(stats.daily.map(\.count), [1, 0, 0, 0, 0, 0, 2])
        XCTAssertEqual(stats.daily.first?.date, time(22, 0))
        XCTAssertEqual(stats.daily.last?.date, time(28, 0))
        XCTAssertEqual(stats.records.map(\.id), ["b", "a", "c"])
        XCTAssertEqual(stats.today, 2)
        XCTAssertEqual(stats.lifetime, 4)
        XCTAssertEqual(stats.hours.count, 24)
        XCTAssertEqual(stats.hours[0], 1)
        XCTAssertEqual(stats.hours[11], 2)
        XCTAssertEqual(stats.hours.reduce(0, +), 3)
        XCTAssertEqual(stats.branches.first?.count, 3)
    }

    func testRepeatedLocalHourOnDaylightSavingTransition() {
        var pacific = calendar
        pacific.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let first = Date(timeIntervalSince1970: 1_730_622_600) // 2024-11-03 08:30 UTC
        let second = first.addingTimeInterval(3600)
        let history = History(commits: [commit("b", second, ["a"]), commit("a", first)],
                              branches: [Branch(name: "main", tip: "b")], email: nil, shallow: false)
        let stats = Statistics(history: history, days: 3, email: nil, branch: nil,
                               now: second.addingTimeInterval(86400), calendar: pacific)
        XCTAssertEqual(stats.daily.map(\.count), [0, 2, 0])
        XCTAssertEqual(stats.hours[1], 2)
        XCTAssertEqual(stats.today, 0)
    }

    func testManyBranchesIncludingSharedTipsAndUnknownSelection() {
        var branches = (0..<65).map { Branch(name: "ref-\($0)", tip: "a") }
        branches.append(Branch(name: "selected", tip: "b"))
        let history = History(commits: [
            commit("b", time(28, 12), ["a"]), commit("a", time(27, 12))
        ], branches: branches, email: nil, shallow: false)
        let stats = Statistics(history: history, days: nil, email: nil, branch: "selected",
                               now: time(28, 17), calendar: calendar)
        XCTAssertEqual(stats.branches.first, BranchCount(name: "selected", count: 2))
        XCTAssertEqual(stats.branches.filter { $0.count == 1 }.count, 65)
        XCTAssertEqual(stats.records.map(\.id), ["b", "a"])
        let unknown = Statistics(history: history, days: nil, email: nil, branch: "gone",
                                 now: time(28, 17), calendar: calendar)
        XCTAssertEqual(unknown.records, [])
        XCTAssertEqual(unknown.daily, [DayCount(date: time(28, 0), count: 0)])
        XCTAssertEqual(unknown.branches, stats.branches)
    }

    func testEmptyRepositoryPreservesSelectedPeriod() {
        let history = History(commits: [], branches: [], email: nil, shallow: false)
        let stats = Statistics(history: history, days: 90, email: nil, branch: nil,
                               now: time(28, 17), calendar: calendar)
        XCTAssertEqual(stats.daily.count, 90)
        XCTAssertTrue(stats.daily.allSatisfy { $0.count == 0 })
        XCTAssertEqual(stats.hours, [Int](repeating: 0, count: 24))
        XCTAssertEqual(stats.today, 0)
        XCTAssertEqual(stats.lifetime, 0)
    }
}
