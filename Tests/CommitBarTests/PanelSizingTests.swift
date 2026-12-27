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
