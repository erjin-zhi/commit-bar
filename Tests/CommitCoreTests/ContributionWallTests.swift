import CommitCore
import Foundation
import XCTest

final class ContributionWallTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        calendar.firstWeekday = 1
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    private func commit(_ id: String, _ when: Date, parents: [String] = [], author: String = "me") -> Commit {
        Commit(id: id, parents: parents, date: when, author: author, email: author + "@example.org", title: id)
    }

    func testMondayBoundaryAndEmptyDaysAcrossYearChange() {
        let history = History(commits: [], branches: [], email: nil, shallow: false)
        let sunday = Statistics(history: history, days: 7, email: nil, branch: nil,
                                now: date(2026, 1, 4, 13), calendar: calendar)
        XCTAssertEqual(sunday.wall.count, 182)
        XCTAssertEqual(sunday.wall.first?.date, date(2025, 7, 7))
        XCTAssertEqual(sunday.wall.last?.date, date(2026, 1, 4))
        XCTAssertTrue(sunday.wall.allSatisfy { $0.count == 0 })
        let monday = Statistics(history: history, days: nil, email: nil, branch: nil,
                                now: date(2026, 1, 5), calendar: calendar)
        XCTAssertEqual(monday.wall.count, 176)
        XCTAssertEqual(monday.wall.first?.date, date(2025, 7, 14))
        XCTAssertEqual(monday.wall.last?.date, date(2026, 1, 5))
        XCTAssertEqual(monday.daily.count, 1)
    }

    func testClickOutsideSelectedWeekRespectsBranchAndAuthor() {
        let now = date(2026, 1, 1, 20)
        let old = date(2025, 7, 7)
        let history = History(commits: [
            commit("tomorrow", date(2026, 1, 2), parents: ["today"]),
            commit("today", now, parents: ["last"]),
            commit("elsewhere", date(2025, 7, 7, 20), parents: ["early"]),
            commit("last", date(2025, 7, 7, 19), parents: ["other"]),
            commit("other", date(2025, 7, 7, 12), parents: ["early"], author: "other"),
            commit("early", old, parents: ["before"]),
            commit("before", date(2025, 7, 6, 23))
        ], branches: [Branch(name: "main", tip: "tomorrow"), Branch(name: "topic", tip: "elsewhere")],
           email: nil, shallow: false)
        let week = Statistics(history: history, days: 7, email: "ME@example.org", branch: "main",
                              now: now, calendar: calendar)
        XCTAssertEqual(week.wall.first, DayCount(date: old, count: 2))
        XCTAssertEqual(week.wall.reduce(0) { $0 + $1.count }, 3)
        XCTAssertEqual(week.records.map(\.id), ["today"])
        XCTAssertEqual(week.daily.map(\.count), [0, 0, 0, 0, 0, 0, 1])
        XCTAssertEqual(week.hours.reduce(0, +), 1)
        XCTAssertEqual(week.branches.first?.count, 1)
        XCTAssertEqual(week.lifetime, 4)
        XCTAssertEqual(week.commits(on: date(2025, 7, 7, 10), calendar: calendar).map(\.id), ["last", "early"])
        XCTAssertEqual(week.commits(on: now, calendar: calendar).map(\.id), ["today"])
        XCTAssertTrue(week.commits(on: date(2025, 7, 6), calendar: calendar).isEmpty)
        XCTAssertTrue(week.commits(on: date(2025, 7, 8), calendar: calendar).isEmpty)
        XCTAssertTrue(week.commits(on: date(2026, 1, 2), calendar: calendar).isEmpty)
        let all = Statistics(history: history, days: nil, email: "me@example.org", branch: "main",
                             now: now, calendar: calendar)
        XCTAssertEqual(all.wall, week.wall)
        XCTAssertEqual(all.commits(on: date(2025, 7, 6), calendar: calendar).map(\.id), ["before"])
        for day in all.wall {
            XCTAssertEqual(all.commits(on: day.date, calendar: calendar), week.commits(on: day.date, calendar: calendar))
        }
    }

    func testWallThroughRepeatedHourAndTimeZoneChange() {
        var pacific = Calendar(identifier: .gregorian)
        pacific.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let first = Date(timeIntervalSince1970: 1_730_622_600) // 2024-11-03 01:30 PDT
        let second = first.addingTimeInterval(3600) // 2024-11-03 01:30 PST
        let tomorrow = pacific.date(from: DateComponents(year: 2024, month: 11, day: 4))!
        let history = History(commits: [
            commit("next", tomorrow), commit("second", second), commit("first", first)
        ], branches: [], email: nil, shallow: false)
        let result = Statistics(history: history, days: 1, email: nil, branch: nil, now: tomorrow, calendar: pacific)
        XCTAssertEqual(result.wall.count, 176)
        XCTAssertTrue(result.wall.allSatisfy { pacific.component(.hour, from: $0.date) == 0 })
        XCTAssertEqual(result.wall.suffix(2).map(\.count), [2, 1])
        XCTAssertEqual(result.commits(on: second, calendar: pacific).map(\.id), ["second", "first"])
        XCTAssertEqual(result.commits(on: tomorrow, calendar: pacific).map(\.id), ["next"])
    }
}
