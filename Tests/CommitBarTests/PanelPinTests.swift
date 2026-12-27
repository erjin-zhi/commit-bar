import AppKit
import XCTest
@testable import CommitBar

@MainActor
final class PanelPinTests: XCTestCase {
    func testPinRestoresAcrossPopoversAndCanBeTurnedOff() async throws {
        let name = "CommitBar.PinTest.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let projects = [UUID().uuidString]
        defaults.set(projects, forKey: "ui.pinned")
        defaults.set([400, 677], forKey: "ui.panelSize")

        let panel = NSPopover()
        let pin = PanelPin(popover: panel, defaults: defaults)
        XCTAssertFalse(pin.isPinned)
        XCTAssertEqual(panel.behavior, .transient)

        pin.toggle()
        XCTAssertTrue(pin.isPinned)
        XCTAssertEqual(panel.behavior, .applicationDefined)
        XCTAssertTrue(defaults.bool(forKey: "ui.panelPinned"))
        XCTAssertEqual(defaults.stringArray(forKey: "ui.pinned"), projects)

        let other = NSPopover()
        let restored = PanelPin(popover: other, defaults: defaults)
        XCTAssertTrue(restored.isPinned)
        XCTAssertEqual(other.behavior, .applicationDefined)

        restored.toggle()
        XCTAssertFalse(restored.isPinned)
        XCTAssertEqual(other.behavior, .transient)
        XCTAssertFalse(defaults.bool(forKey: "ui.panelPinned"))
        XCTAssertFalse(PanelPin(popover: NSPopover(), defaults: defaults).isPinned)
        XCTAssertEqual(defaults.stringArray(forKey: "ui.pinned"), projects)
        XCTAssertEqual(defaults.array(forKey: "ui.panelSize") as? [Int], [400, 677])
    }
}
