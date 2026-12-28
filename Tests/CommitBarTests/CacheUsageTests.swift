import Foundation
import XCTest
@testable import CommitBar

final class CacheUsageTests: XCTestCase {
    func testSelectedSubtotalAndFullTotalUseUnroundedBytes() {
        let local = UUID(), first = UUID(), second = UUID()
        let usage = CacheUsage(sizes: [local: 0, first: 524_288, second: 524_288])
        XCTAssertEqual(usage.size(of: local), "0 B")
        XCTAssertEqual(usage.total(for: []), "0 B")
        XCTAssertEqual(usage.total(for: [local, second]), usage.size(of: second))
        XCTAssertEqual(usage.total(for: [local, first, second]),
                       ByteCountFormatter.string(fromByteCount: 1_048_576, countStyle: .memory))
    }

    func testUnreadableCacheIsNotReportedAsZero() {
        let first = UUID(), unreadable = UUID()
        let usage = CacheUsage(sizes: [first: 4096])
        XCTAssertEqual(usage.size(of: unreadable), "无法读取")
        XCTAssertEqual(usage.total(for: [unreadable]), "无法读取")
        XCTAssertEqual(usage.total(for: [first, unreadable]), "≥ " + usage.size(of: first))
    }
}
