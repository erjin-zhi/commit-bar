import AppKit
import SwiftUI

@MainActor @Observable
final class PanelPin: NSObject, NSPopoverDelegate {
    private static let key = "ui.panelPinned"
    private let defaults: UserDefaults
    private(set) var isPinned: Bool
    @ObservationIgnored private weak var popover: NSPopover?
    @ObservationIgnored private weak var configuredWindow: NSWindow?
    @ObservationIgnored private var original: (level: NSWindow.Level, hides: Bool, spaces: NSWindow.CollectionBehavior)?

    init(popover: NSPopover, defaults: UserDefaults = .standard) {
        self.popover = popover
        self.defaults = defaults
        isPinned = defaults.bool(forKey: Self.key)
        super.init()
        popover.delegate = self
        apply()
    }

    func toggle() {
        isPinned.toggle()
        defaults.set(isPinned, forKey: Self.key)
        apply()
    }

    func popoverShouldClose(_ popover: NSPopover) -> Bool { !isPinned }

    func popoverDidShow(_ notification: Notification) { apply() }

    func popoverDidClose(_ notification: Notification) { restoreWindow() }

    private func apply() {
        guard let popover else { return }
        popover.behavior = isPinned ? .applicationDefined : .transient
        guard isPinned else { restoreWindow(); return }
        guard popover.isShown, let window = popover.contentViewController?.view.window else { return }
        if configuredWindow !== window {
            configuredWindow = window
            original = (window.level, window.hidesOnDeactivate, window.collectionBehavior)
        }
        // Keep the anchored popover visible without ever reactivating CommitBar.
        window.hidesOnDeactivate = false
        if window.level.rawValue < NSWindow.Level.floating.rawValue { window.level = .floating }
        var spaces = window.collectionBehavior
        spaces.subtract([.moveToActiveSpace, .primary, .auxiliary, .fullScreenPrimary, .fullScreenNone])
        spaces.formUnion([.canJoinAllSpaces, .canJoinAllApplications, .fullScreenAuxiliary])
        window.collectionBehavior = spaces
    }

    private func restoreWindow() {
        if let original, let window = configuredWindow {
            window.level = original.level
            window.hidesOnDeactivate = original.hides
            window.collectionBehavior = original.spaces
        }
        original = nil
        configuredWindow = nil
    }
}

struct PanelPinButton: View {
    let pin: PanelPin
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var hovering = false

    var body: some View {
        let on = pin.isPinned
        Button(action: pin.toggle) {
            Image(systemName: on ? "pin.fill" : "pin")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(on || hovering ? palette.ink : .primary)
                .rotationEffect(.degrees(on || reduced ? 0 : hovering ? 12 : 32))
                .scaleEffect(hovering && !reduced ? 1.12 : 1)
                .frame(width: 30, height: 30)
                .background {
                    Circle().fill(palette.ink.opacity(on ? 0.2 : 0))
                        .overlay { Circle().strokeBorder(palette.ink.opacity(on ? 0.26 : 0), lineWidth: 0.8) }
                }
                .hoverLight(lift: 1)
                .contentShape(.rect)
                .animation(reduced ? nil : .spring(duration: 0.29, bounce: 0.22), value: on)
                .animation(reduced ? nil : .easeOut(duration: 0.16), value: hovering)
        }
        .onHover { hovering = $0 }
        .accessibilityLabel(on ? "取消固定面板" : "固定面板")
        .accessibilityValue(on ? "已固定" : "未固定")
        .help(on ? "取消固定，切换应用时自动收起" : "固定面板，切换应用时保持可见")
    }
}
