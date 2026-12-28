import AppKit
import QuartzCore
import SwiftUI

@main @MainActor
struct CommitBar {
    static func main() {
        let application = NSApplication.shared
        let delegate = StatusController()
        application.setActivationPolicy(.accessory)
        application.delegate = delegate
        withExtendedLifetime(delegate) { application.run() }
    }
}

@MainActor
final class StatusController: NSObject, NSApplicationDelegate {
    private let model = AppModel()
    private let updates = SoftwareUpdates()
    private let panel = NSPopover()
    private lazy var pin = PanelPin(popover: panel)
    private lazy var sizing = PanelSizing(popover: panel)
    private var item: NSStatusItem?
    private var polling: Task<Void, Never>?
    private var keyMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        updates.start()
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.item = item
        if let button = item.button {
            model.updateGlyph = { [weak button] glyph in
                if let button, button.image != nil { Self.pulse(button) }
                let icon = NSImage(systemSymbolName: glyph.symbol, accessibilityDescription: "提交簿")?
                    .withSymbolConfiguration(.init(pointSize: 14, weight: .medium))
                button?.image = glyph == .branch ? Self.mark(side: 16) : icon ?? Self.mark(side: 16)
            }
            model.updateGlyph(model.glyph)
            button.imagePosition = .imageLeading
            button.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
            button.toolTip = "提交簿 · 添加 Git 项目"
            button.setAccessibilityLabel("提交簿")
            button.action = #selector(toggle)
            button.target = self
        }
        model.updateBadge = { [weak item] number, name in
            guard let button = item?.button else { return }
            if let number, !button.title.isEmpty, button.title != " \(number)" { Self.pulse(button) }
            button.title = number.map { " \($0)" } ?? ""
            button.toolTip = number.map { "提交簿 · \(name) · 今天 \($0) 次" } ?? "提交簿 · \(name)"
        }
        model.chooseFolders = { [weak self] in self?.chooseFolders() }
        let host = NSHostingController(rootView: Panel(model: model, sizing: sizing, pin: pin).environmentObject(updates))
        host.sizingOptions = []
        panel.contentViewController = host
        sizing.prepare(on: item.button?.window?.screen)
        // Only consume shortcuts in this popover. Finder and the file picker keep theirs.
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.panel.isShown,
                  event.window === self.panel.contentViewController?.view.window else { return event }
            let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
            // Give the input method first chance to dismiss the candidate list.
            if (self.model.canGoBack || self.model.cleanupRequest != nil),
               (modifiers.isEmpty && event.keyCode == 53 || modifiers == .command && event.charactersIgnoringModifiers == "["),
               (event.window?.firstResponder as? NSTextView)?.hasMarkedText() != true {
                if !event.isARepeat { self.model.back() }
                return nil
            }
            guard modifiers == .command, let text = event.charactersIgnoringModifiers else { return event }
            // The status item has no Edit menu to dispatch these shortcuts. Let
            // AppKit's field editor paste into SecureField without reading the clipboard here.
            if let editor = event.window?.firstResponder as? NSTextView, editor.isFieldEditor {
                if text == "v" { editor.paste(nil); return nil }
                if text == "a" { editor.selectAll(nil); return nil }
            }
            guard let digit = Int(text), self.model.shortcut(digit) else { return event }
            return nil
        }
        model.check()
        if CommandLine.arguments.contains("--show-panel") {
            // Allow AppKit to position the status item before anchoring the popover.
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(350))
                guard let self, !self.panel.isShown else { return }
                self.showPanel()
            }
        }
        polling = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
                self?.model.check()
            }
        }
    }

    @objc private func toggle() {
        if panel.isShown { panel.close() }
        else { showPanel() }
    }

    private func showPanel() {
        guard let button = item?.button else { return }
        model.check()
        NSApp.activate(ignoringOtherApps: true)
        sizing.prepare(on: button.window?.screen)
        panel.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        Self.pulse(button)
        panel.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        panel.contentViewController?.view.window?.makeKey()
    }

    private static func pulse(_ button: NSStatusBarButton) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        button.wantsLayer = true
        let hop = CAKeyframeAnimation(keyPath: "transform.translation.y")
        hop.values = [0, -1, 1.8, -0.4, 0]
        hop.duration = 0.32
        button.layer?.add(hop, forKey: "badgeFeedback")
    }

    private func chooseFolders() {
        panel.close()
        let picker = NSOpenPanel()
        picker.title = "选择 Git 项目"
        picker.message = "按住 Command 多选仓库文件夹，添加后直接对比。"
        picker.prompt = "添加"
        picker.canChooseFiles = false
        picker.canChooseDirectories = true
        picker.canCreateDirectories = false
        picker.allowsMultipleSelection = true
        picker.begin { [weak self] response in
            if response == .OK { self?.model.addFolders(picker.urls) }
            self?.showPanel()
        }
    }

    /// Three commit nodes connected by a fork, drawn as a monochrome status item.
    static func mark(side: CGFloat = 18) -> NSImage {
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            let scale = rect.width / 18
            NSGraphicsContext.current?.cgContext.scaleBy(x: scale, y: scale)
            NSColor.black.setStroke()
            let line = NSBezierPath()
            line.lineWidth = 1.65
            line.move(to: .init(x: 4, y: 5))
            line.line(to: .init(x: 4, y: 13))
            line.move(to: .init(x: 4, y: 6))
            line.curve(to: .init(x: 14, y: 11),
                       controlPoint1: .init(x: 6, y: 10), controlPoint2: .init(x: 14, y: 6))
            for (x, y) in [(4.0, 3.4), (4, 14.5), (14, 13)] {
                line.appendOval(in: .init(x: x - 2, y: y - 2, width: 4, height: 4))
            }
            line.stroke()
            return true
        }
        image.isTemplate = true
        return image
    }
}
