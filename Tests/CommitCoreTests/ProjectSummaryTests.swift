import XCTest
import Foundation
@testable import CommitCore

final class ProjectSummaryTests: XCTestCase {
    private let first = Project(folder: URL(filePath: "/sample/one/api"))
    private let second = Project(folder: URL(filePath: "/sample/two/api"))
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return calendar
    }()

    // The week includes a 23-hour Sunday, March 8.
    private var now: Date {
        calendar.date(from: DateComponents(year: 2026, month: 3, day: 10, hour: 12))!
    }

    private func commit(_ id: String, _ offset: Int, email: String = "me@example.org") -> Commit {
        let date = calendar.date(byAdding: .day, value: offset, to: now)!
        return Commit(id: id, parents: [], date: calendar.startOfDay(for: date),
                      author: "Test", email: email, title: id)
    }

    private func history(_ commits: [Commit]) -> History {
        let branches = commits.first.map { [Branch(name: "main", tip: $0.id)] } ?? []
        return History(commits: commits, branches: branches, email: nil, shallow: false)
    }

    func testSharedHistoryCountsOncePerRepositoryAndMissingRowsKeepTheirPlace() {
        let missing = Project(folder: URL(filePath: "/sample/missing"))
        let empty = Project(folder: URL(filePath: "/sample/empty"))
        let projects = [first, missing, second, empty]
        let shared = commit("shared", 0)
        let older = commit("old", -1)
        let report = Report(entries: [(second, history([shared, older, older])),
                                      (empty, history([])), (first, history([shared]))],
                            query: Query(projects: projects, span: .week, branch: nil, email: nil),
                            errors: ["missing"], now: now, calendar: calendar)
        XCTAssertEqual(report.summaries.map(\.id), projects.map(\.id))
        XCTAssertEqual(report.summaries.map(\.available), [true, false, true, true])
        XCTAssertEqual(report.summaries.map(\.today), [1, 0, 1, 0])
        XCTAssertEqual(report.summaries.map(\.total), [1, 0, 2, 0])
        XCTAssertNil(report.summaries[1].latest)
        XCTAssertNil(report.summaries[3].latest)
        XCTAssertEqual(report.stats.today, 1)
        XCTAssertEqual(report.stats.records.count, 2)
    }

    func testAuthorFilterLatestOutsidePeriodAndCalendarBoundaries() {
        let recent = [commit("tomorrow", 1), commit("today", 0, email: "other@example.org"),
                      commit("sunday", -2), commit("first", -6), commit("before", -7)]
        let quiet = commit("quiet", -12)
        let report = Report(entries: [(first, history(recent)), (second, history([quiet]))],
                            query: Query(projects: [first, second], span: .week, branch: nil, email: "ME@EXAMPLE.ORG"),
                            errors: [], now: now, calendar: calendar)
        let rows = report.summaries
        XCTAssertEqual(rows.map(\.total), [2, 0])
        XCTAssertEqual(rows.map(\.today), [0, 0])
        XCTAssertEqual(rows[0].daily.map(\.count), [1, 0, 0, 0, 1, 0, 0])
        XCTAssertEqual(rows[0].daily.map(\.date), (-6...0).map { commit("boundary", $0).date })
        XCTAssertEqual(rows[0].latest?.id, "sunday")
        XCTAssertEqual(rows[1].latest, quiet)
        XCTAssertEqual(rows[1].daily.map(\.count), [Int](repeating: 0, count: 7))
    }

    func testTrendDoesNotTruncateLongerPeriodTotalsOrUseBranchSelection() {
        let log = history([0, -29, -30, -89, -90].map { commit(String($0), $0) })
        for (span, total) in [(Span.month, 2), (.quarter, 4), (.all, 5)] {
            let report = Report(entries: [(first, log)],
                                query: Query(projects: [first], span: span, branch: "main", email: nil),
                                errors: [], now: now, calendar: calendar)
            let row = report.summaries[0]
            XCTAssertEqual(row.today, 1)
            XCTAssertEqual(row.total, total)
            XCTAssertEqual(row.daily.count, 30)
            XCTAssertEqual(row.daily.first?.count, 1)
            XCTAssertEqual(row.daily.last?.count, 1)
            XCTAssertEqual(row.daily.map(\.count).reduce(0, +), 2)
            XCTAssertEqual(report.stats.records.count, 1)
        }
    }
}
