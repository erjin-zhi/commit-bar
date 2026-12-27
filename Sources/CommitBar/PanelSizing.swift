import AppKit
import SwiftUI

extension EnvironmentValues {
    @Entry var panelWidth: CGFloat = 400
}

@MainActor
final class PanelSizing {
    static let standard = CGSize(width: 400, height: 677)
    private static let key = "ui.panelSize"
    private weak var popover: NSPopover?
    private let defaults: UserDefaults
    var contentSize: CGSize? { popover?.contentSize }

    init(popover: NSPopover, defaults: UserDefaults = .standard) {
        self.popover = popover
        self.defaults = defaults
    }

    static func constrained(_ wanted: CGSize, screen: CGSize) -> CGSize {
        // Leave room for the popover's arrow and rounded frame on this display.
        CGSize(width: min(620, screen.width - 36, max(360, wanted.width.rounded())),
               height: min(960, screen.height - 36, max(500, wanted.height.rounded())))
    }

    func prepare(on screen: NSScreen?) {
        var requested = Self.standard
        if let size = defaults.array(forKey: Self.key) as? [Double],
           size.count == 2, size.allSatisfy({ $0.isFinite && $0 > 0 }) {
            requested = CGSize(width: size[0], height: size[1])
        }
        apply(requested, on: screen)
    }

    func apply(_ requested: CGSize, on screen: NSScreen?) {
        let space = (screen ?? NSScreen.main)?.visibleFrame.size ?? Self.standard
        let size = Self.constrained(requested, screen: space)
        guard let popover, popover.contentSize != size else { return }
        // Keep tracking the grip exactly, even when opening/closing is animated.
        let animates = popover.animates
        popover.animates = false
        popover.contentSize = size
        popover.animates = animates
    }

    func save() {
        guard let size = popover?.contentSize else { return }
        defaults.set([Double(size.width), Double(size.height)], forKey: Self.key)
    }

    func reset() {
        defaults.removeObject(forKey: Self.key)
        apply(Self.standard, on: popover?.contentViewController?.view.window?.screen)
    }
}

struct ResizeGrip: NSViewRepresentable {
    let left: Bool
    let sizing: PanelSizing

    func makeNSView(context: Context) -> GripView {
        GripView(left: left, sizing: sizing)
    }
    func updateNSView(_ view: GripView, context: Context) {}
}

final class GripView: NSView {
    let left: Bool
    private let sizing: PanelSizing
    private var start: (point: CGPoint, size: CGSize)?

    init(left: Bool, sizing: PanelSizing) {
        self.left = left
        self.sizing = sizing
        super.init(frame: .zero)
        toolTip = "拖动调整面板大小，双击恢复默认大小"
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("恢复面板默认大小")
        setAccessibilityHelp(toolTip)
    }

    required init?(coder: NSCoder) { nil }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func accessibilityPerformPress() -> Bool {
        sizing.reset()
        return true
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        if #available(macOS 15.0, *) {
            addCursorRect(bounds, cursor: .frameResize(position: left ? .bottomLeft : .bottomRight,
                                                      directions: .all))
        } else {
            addCursorRect(bounds, cursor: .crosshair)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let lines = NSBezierPath()
        lines.lineWidth = 1.5
        lines.lineCapStyle = .round
        let x = bounds.midX + (left ? -5 : 5)
        let y = bounds.midY - 5
        for length: CGFloat in [5, 10] {
            lines.move(to: CGPoint(x: x, y: y + length))
            lines.line(to: CGPoint(x: x + (left ? length : -length), y: y))
        }
        NSColor.secondaryLabelColor.setStroke()
        lines.stroke()
    }

    override func mouseDown(with event: NSEvent) {
        start = nil
        if event.clickCount == 2 { sizing.reset(); return }
        guard let window, let size = sizing.contentSize else { return }
        start = (window.convertPoint(toScreen: event.locationInWindow), size)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start, let window else { return }
        // The popover moves as it grows. Measure from the initial screen point.
        let point = window.convertPoint(toScreen: event.locationInWindow)
        let size = CGSize(width: start.size.width + (left ? -1 : 1) * (point.x - start.point.x),
                          height: start.size.height + start.point.y - point.y)
        sizing.apply(size, on: window.screen)
    }

    override func mouseUp(with event: NSEvent) {
        if let start, start.size != sizing.contentSize { sizing.save() }
        start = nil
    }
}
