import AppKit
import XCTest
@testable import CommitBar

@MainActor
final class PanelSizingTests: XCTestCase {
    func testPanelBounds() async {
        let large = CGSize(width: 1920, height: 1050)
        XCTAssertEqual(PanelSizing.standard, CGSize(width: 400, height: 677))
        XCTAssertEqual(PanelSizing.constrained(.zero, screen: large), CGSize(width: 360, height: 500))
        XCTAssertEqual(PanelSizing.constrained(large, screen: large), CGSize(width: 620, height: 960))
        XCTAssertEqual(PanelSizing.constrained(large, screen: CGSize(width: 580, height: 700)),
                       CGSize(width: 544, height: 664))
    }

    func testRecentCommitsFitWholeRowsBelowTheCharts() {
        let headerBottom: CGFloat = 316
        func rows(_ height: CGFloat) -> Int {
            RecentCommitLayout.limit(viewportHeight: height, headerBottom: headerBottom)
        }

        XCTAssertEqual(rows(226), 3) // Compact panels scroll the entire overview.
        XCTAssertEqual(rows(403), 3)
        XCTAssertEqual(rows(409.5), 3)
        XCTAssertEqual(rows(410), 4)
        XCTAssertEqual(rows(618), 13)
        XCTAssertEqual(RecentCommitLayout.limit(viewportHeight: 618, headerBottom: 340), 12)
    }

    func testComparisonArrowTracksResizeAndScrollPosition() {
        func showsArrow(_ content: CGFloat, height: CGFloat, offset: CGFloat = 0) -> Bool {
            Comparison.hasMoreBelow(contentHeight: content, viewport: CGRect(x: 0, y: offset, width: 332, height: height))
        }

        XCTAssertTrue(showsArrow(362, height: 142))
        XCTAssertFalse(showsArrow(362, height: 534))
        XCTAssertTrue(showsArrow(362, height: 142, offset: 219))
        XCTAssertFalse(showsArrow(362, height: 142, offset: 219.75))
        XCTAssertFalse(showsArrow(362, height: 142, offset: 220))
        XCTAssertFalse(showsArrow(362, height: 142, offset: 230))
        XCTAssertFalse(showsArrow(142, height: 142, offset: -12))
    }

    func testRestoreAndReset() async throws {
        let name = "CommitBar.SizeTest.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let panel = NSPopover()
        let sizing = PanelSizing(popover: panel, defaults: defaults)
        let screen = NSScreen.main
        let available = screen?.visibleFrame.size ?? PanelSizing.standard
        let changed = CGSize(width: 385, height: 535)
        sizing.apply(changed, on: screen)
        sizing.save()

        let other = NSPopover()
        let restored = PanelSizing(popover: other, defaults: defaults)
        restored.prepare(on: screen)
        XCTAssertEqual(other.contentSize, PanelSizing.constrained(changed, screen: available))
        restored.reset()
        XCTAssertNil(defaults.object(forKey: "ui.panelSize"))
        sizing.prepare(on: screen)
        XCTAssertEqual(panel.contentSize, PanelSizing.constrained(PanelSizing.standard, screen: available))
    }
}
