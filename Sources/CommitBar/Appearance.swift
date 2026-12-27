import SwiftUI
import AppKit

enum Palette: String, CaseIterable, Identifiable {
    case blue = "海蓝", violet = "藤紫", mint = "松绿", rose = "玫瑰", amber = "琥珀", graphite = "石墨"
    var id: String { rawValue }

    private var colors: (Int, Int, Int) {
        switch self {
        case .blue: (0x1663D7, 0x72B9FF, 0x63D4FC)
        case .violet: (0x7145CF, 0xBE9BFF, 0xCB9EFF)
        case .mint: (0x007F65, 0x5DDFC4, 0x52E1B2)
        case .rose: (0xC83362, 0xFF92AF, 0xFFAB99)
        case .amber: (0xB95A02, 0xFFC25E, 0xFFCB67)
        case .graphite: (0x384659, 0xD7E2EF, 0xAFBACD)
        }
    }

    var ink: Color { Color.pair(colors.0, colors.1) }
    var glow: Color { Color.pair(colors.2, colors.2) }
    var tile: LinearGradient {
        .init(colors: [glow, Color.pair(colors.0, colors.0)], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

extension Color {
    static func pair(_ light: Int, _ dark: Int) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let value = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(value >> 16) / 255,
                           green: CGFloat((value >> 8) & 255) / 255,
                           blue: CGFloat(value & 255) / 255, alpha: 1)
        })
    }
}

extension EnvironmentValues {
    @Entry var palette = Palette.blue
}

enum MenuGlyph: String, CaseIterable, Identifiable {
    case branch = "分支", grid = "提交墙", pulse = "脉冲", chart = "柱状图", code = "代码", timeline = "时间轴"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .branch: "arrow.triangle.branch"
        case .grid: "square.grid.3x3.fill"
        case .pulse: "waveform.path.ecg"
        case .chart: "chart.bar.fill"
        case .code: "chevron.left.forwardslash.chevron.right"
        case .timeline: "clock.arrow.circlepath"
        }
    }
}

struct StyleMenu: View {
    let model: AppModel
    var body: some View {
        Menu {
            Section("强调色") {
                ForEach(Palette.allCases) { option in
                    Button {
                        model.setPalette(option)
                    } label: {
                        Label(option.rawValue, systemImage: model.palette == option ? "checkmark.circle.fill" : "circle.fill")
                            .foregroundStyle(option.ink)
                    }
                }
            }
            Divider()
            Menu("菜单栏图标", systemImage: "menubar.rectangle") {
                ForEach(MenuGlyph.allCases) { glyph in
                    Button {
                        model.setGlyph(glyph)
                    } label: {
                        Label(glyph.rawValue + (glyph == model.glyph ? "  ✓" : ""), systemImage: glyph.symbol)
                    }
                }
            }
            Divider()
            Menu("软件更新", systemImage: "arrow.down.circle") { UpdateCommands() }
        } label: {
            ToolIcon(name: "paintpalette")
        }
        .menuStyle(.button).buttonStyle(MotionButtonStyle(pressedScale: 0.84)).menuIndicator(.hidden)
        .accessibilityLabel("外观").help("配色、菜单栏图标和软件更新")
    }
}

/// Use the backdrop behind this window, including the desktop or editor underneath the popover.
private struct FrostedWindow: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .popover
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

struct Backdrop: View {
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceTransparency) private var reduced
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        ZStack {
            if reduced {
                Color(nsColor: .windowBackgroundColor)
            } else {
                // A native light material stays readable over dark wallpaper. In dark mode
                // preserve the modern popover’s own blur and add just a midnight tint.
                if #available(macOS 26, *), scheme == .dark {
                    Color(red: 0.028, green: 0.082, blue: 0.149).opacity(0.34)
                } else {
                    FrostedWindow()
                    Color.pair(0xF5F9FF, 0x071526).opacity(scheme == .dark ? 0.46 : 0.24)
                }
                LinearGradient(colors: [palette.ink.opacity(scheme == .dark ? 0.09 : 0.055), .clear,
                                        palette.glow.opacity(0.06)], startPoint: .top, endPoint: .bottom)
                RadialGradient(colors: [palette.glow.opacity(0.24), .clear], center: .topLeading,
                               startRadius: 2, endRadius: 314)
                RadialGradient(colors: [palette.ink.opacity(0.09), .clear], center: .trailing,
                               startRadius: 1, endRadius: 280)
            }
        }.ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// Keep the data on a quieter translucent surface. Reserve Liquid Glass for controls.
private struct FrostedCard: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduced
    let radius: CGFloat
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background {
                if reduced { shape.fill(Color(nsColor: .controlBackgroundColor)) }
                else {
                    shape.fill(LinearGradient(colors: [
                        .white.opacity(scheme == .dark ? 0.096 : 0.55),
                        .white.opacity(scheme == .dark ? 0.038 : 0.28)
                    ], startPoint: .topLeading, endPoint: .bottomTrailing))
                }
            }
            .overlay {
                shape.strokeBorder(.linearGradient(colors: [
                    .white.opacity(scheme == .dark ? 0.21 : 0.96),
                    .white.opacity(scheme == .dark ? 0.04 : 0.33)
                ], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.8)
                .allowsHitTesting(false)
            }
    }
}

extension View {
    func frosted(_ radius: CGFloat = 17) -> some View { modifier(FrostedCard(radius: radius)) }

    @ViewBuilder
    func glassControl() -> some View {
        if #available(macOS 26, *) {
            self.glassEffect(.regular.interactive(), in: Capsule())
        } else {
            self.background(.thinMaterial, in: Capsule())
                .overlay { Capsule().strokeBorder(.white.opacity(0.32)).allowsHitTesting(false) }
        }
    }
}

struct AppMark: View {
    let project: UUID?
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var over = false
    @Environment(\.palette) private var palette
    var body: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(palette.tile)
            .overlay {
                Image(nsImage: StatusController.mark()).resizable().scaledToFit()
                    .frame(width: 19, height: 19).foregroundStyle(.white)
            }
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(0.42), lineWidth: 0.8) }
            .frame(width: 33, height: 33)
            .shadow(color: palette.ink.opacity(over ? 0.36 : 0.2), radius: over ? 7 : 4, y: 2)
            .rotationEffect(.degrees(over && !reduced ? -8 : 0))
            .scaleEffect(over && !reduced ? 1.09 : 1)
            .animation(reduced ? nil : .spring(duration: 0.32, bounce: 0.33), value: over)
            .onHover { over = $0 }
            .keyframeAnimator(initialValue: 1.0, trigger: reduced ? nil : project) { content, amount in
                content.scaleEffect(amount)
            } keyframes: { _ in
                CubicKeyframe(0.89, duration: 0.08)
                CubicKeyframe(1.1, duration: 0.11)
                SpringKeyframe(1, duration: 0.18)
            }
            .accessibilityHidden(true)
    }
}
