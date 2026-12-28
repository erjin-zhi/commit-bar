import Foundation
import XCTest
@testable import CommitBar

@MainActor
final class RecordDateTests: XCTestCase {
    func testHeaderAndRowUseTheMacLocalCalendarYear() throws {
        let calendar = Calendar(identifier: .gregorian)
        let january = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 1, day: 1)))
        let december = january.addingTimeInterval(-60)

        XCTAssertEqual(Stamp.recordDay(december, now: december), "12 月 31 日")
        XCTAssertEqual(Stamp.recordTime(december, now: december), "12/31 23:59")
        XCTAssertEqual(Stamp.recordDay(december, now: january), "2026 年 12 月 31 日")
        XCTAssertEqual(Stamp.recordTime(december, now: january), "2026/12/31 23:59")
        XCTAssertEqual(Stamp.recordDay(january, now: january), "1 月 1 日")
        XCTAssertEqual(Stamp.recordTime(january, now: january), "1/1 00:00")
        XCTAssertEqual(Stamp.recordDay(january, now: december), "2027 年 1 月 1 日")
        XCTAssertEqual(Stamp.recordTime(january, now: december), "2027/1/1 00:00")
    }

    func testDayFilterUsesCompactDateOnlyForCurrentYear() throws {
        let calendar = Calendar(identifier: .gregorian)
        let year = calendar.component(.year, from: .now)
        let current = try XCTUnwrap(calendar.date(from: DateComponents(year: year, month: 12, day: 28)))
        let prior = try XCTUnwrap(calendar.date(byAdding: .year, value: -1, to: current))
        XCTAssertEqual(Slice.day(current).label, "12 月 28 日")
        XCTAssertEqual(Slice.day(prior).label, "\(year - 1) 年 12 月 28 日")
        XCTAssertEqual(Slice.hour(8).label, "08:00–09:00")
    }
}
