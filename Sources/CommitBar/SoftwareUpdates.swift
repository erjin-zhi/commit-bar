import AppKit
import Sparkle
import SwiftUI

/// Single updater per process. Scheduled checks should never interrupt the foreground app.
@MainActor
final class SoftwareUpdates: NSObject, ObservableObject, @preconcurrency SPUStandardUserDriverDelegate {
    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    private var controller: SPUStandardUpdaterController?
    @Published private(set) var canCheck = false
    @Published private(set) var autoCheck = false
    @Published private(set) var autoDownload = false
    @Published private(set) var available: String?

    func start() {
        // A SwiftPM debug executable is not an installable bundle.
        guard controller == nil, version != nil,
              Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil else { return }
        let controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil,
                                                       userDriverDelegate: self)
        self.controller = controller
        controller.startUpdater()
        let updater = controller.updater
        updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheck)
        updater.publisher(for: \.automaticallyChecksForUpdates).assign(to: &$autoCheck)
        updater.publisher(for: \.automaticallyDownloadsUpdates).assign(to: &$autoDownload)
    }

    func check() {
        guard canCheck else { return }
        NSApp.activate(ignoringOtherApps: true)
        controller?.checkForUpdates(nil)
    }

    func setAutoCheck(_ enabled: Bool) {
        controller?.updater.automaticallyChecksForUpdates = enabled
    }

    func setAutoDownload(_ enabled: Bool) {
        controller?.updater.automaticallyDownloadsUpdates = enabled
    }

    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverShouldHandleShowingScheduledUpdate(
        _ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool
    ) -> Bool { false }

    func standardUserDriverWillHandleShowingUpdate(
        _ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState
    ) {
        available = handleShowingUpdate ? nil : update.displayVersionString
    }

    func standardUserDriverWillFinishUpdateSession() { available = nil }
}

struct UpdateCommands: View {
    @EnvironmentObject private var updates: SoftwareUpdates

    var body: some View {
        Button("检查更新…", action: updates.check).disabled(!updates.canCheck)
        Toggle("自动检查更新", isOn: Binding(get: { updates.autoCheck }, set: updates.setAutoCheck))
        Toggle("自动下载更新", isOn: Binding(get: { updates.autoDownload }, set: updates.setAutoDownload))
            .disabled(!updates.autoCheck)
    }
}

struct VersionButton: View {
    @EnvironmentObject private var updates: SoftwareUpdates
    @Environment(\.palette) private var palette
    @State private var over = false

    var body: some View {
        let label = updates.version.map { "v\($0)" } ?? "开发版"
        let hint = updates.available.map { "发现 v\($0)，点击查看更新" } ?? "检查更新…"
        Button(action: updates.check) {
            HStack(spacing: 3) {
                Image(systemName: updates.available == nil ? "arrow.down.circle" : "arrow.down.circle.fill")
                Text(label).monospacedDigit()
            }
            .fontWeight(.medium)
            .foregroundStyle(over || updates.available != nil ? palette.ink : .secondary)
            .padding(.horizontal, 4).frame(height: 22)
            .contentShape(.rect).hoverLight()
        }
        .fixedSize()
        .buttonStyle(MotionButtonStyle())
        .disabled(!updates.canCheck)
        .help(hint).accessibilityLabel("\(label)，\(hint)")
        .onHover { over = $0 }
        .contextMenu { UpdateCommands() }
    }
}
