import SwiftUI

/// Keep press feedback independent of hit testing and layout.
struct MotionButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduced
    var pressedScale: CGFloat = 0.96

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.72 : 1)
            .scaleEffect(configuration.isPressed && !reduced ? pressedScale : 1)
            .animation(reduced ? nil : .spring(duration: configuration.isPressed ? 0.12 : 0.26,
                                                bounce: configuration.isPressed ? 0 : 0.32), value: configuration.isPressed)
    }
}

/// One material surface for the selection. The labels stay sharp during movement.
struct SelectionLens: View {
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.accessibilityReduceMotion) private var reduced
    var held = false

    var body: some View {
        Group {
            if opaque {
                Capsule().fill(Color(nsColor: .controlBackgroundColor))
            } else if #available(macOS 26, *) {
                Capsule().fill(.clear)
                    .glassEffect(.regular.tint(palette.glow.opacity(held ? 0.24 : 0.095)).interactive(!reduced),
                                 in: .capsule)
            } else {
                Capsule().fill(.regularMaterial)
                    .overlay { Capsule().fill(palette.ink.opacity(0.1)) }
            }
        }
        .overlay {
            Capsule().strokeBorder(.linearGradient(colors: [.white.opacity(held ? 0.82 : 0.43),
                                                            palette.ink.opacity(0.09), .white.opacity(0.22)],
                                                     startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.8)
        }
        .shadow(color: palette.ink.opacity(held ? 0.20 : 0.08), radius: held ? 6 : 2, y: 1)
        .accessibilityHidden(true)
    }
}

/// A small highlight tracks the pointer, including on pre-Liquid Glass systems.
private struct HoverLight: ViewModifier {
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.isEnabled) private var enabled
    @State private var point: CGPoint?
    var lift: CGFloat

    func body(content: Content) -> some View {
        let over = point != nil && enabled
        content
            .background {
                GeometryReader { geo in
                    let center = UnitPoint(x: (point?.x ?? 0) / max(1, geo.size.width),
                                           y: (point?.y ?? 0) / max(1, geo.size.height))
                    Capsule()
                        .fill(palette.ink.opacity(0.09))
                        .overlay {
                            if !opaque && !reduced {
                                Capsule().fill(.radialGradient(colors: [.white.opacity(0.28), palette.glow.opacity(0.08), .clear],
                                                              center: center, startRadius: 0, endRadius: 36))
                            }
                        }
                        .opacity(over ? 1 : 0)
                }
                .allowsHitTesting(false)
            }
            .scaleEffect(over && !reduced ? lift : 1)
            .animation(reduced ? nil : .spring(duration: 0.21, bounce: 0.22), value: over)
            .onContinuousHover { phase in
                switch phase {
                case .active(let location): point = location
                case .ended: point = nil
                }
            }
    }
}

extension View {
    func hoverLight(lift: CGFloat = 1.025) -> some View { modifier(HoverLight(lift: lift)) }


}

struct ToolIcon: View {
    let name: String
    var turn: Double = 0
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.palette) private var palette
    @State private var over = false

    var body: some View {
        Image(systemName: name)
            .rotationEffect(.degrees(!reduced && over ? (name == "plus" ? 90 : name == "paintpalette" ? -14 : 28) : 0))
            .scaleEffect(!reduced && over ? 1.18 : 1)
            .foregroundStyle(over ? palette.ink : .primary)
            .animation(reduced ? nil : .spring(duration: 0.29, bounce: 0.24), value: over)
            .rotationEffect(.degrees(reduced ? 0 : turn * 360))
            .animation(reduced ? nil : .easeInOut(duration: 0.53), value: turn)
            .frame(width: 30, height: 30)
            .contentShape(.rect)
            .hoverLight(lift: 1)
            .onHover { over = $0 }
    }
}

struct SectionPicker: View {
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduced
    @GestureState private var finger: CGFloat?
    private let tabs = SectionTab.allCases
    let model: AppModel

    var body: some View {
        GeometryReader { area in
            let step = area.size.width / CGFloat(tabs.count)
            let position = min(max((finger ?? 0) / max(1, step) - 0.5, 0), CGFloat(tabs.count - 1))
            let selected = tabs.firstIndex(of: model.tab) ?? 0
            let preview = finger == nil ? selected : Int(position.rounded())
            let tracking = finger != nil
            let x = tracking && !reduced ? position : CGFloat(preview)
            let spring: Animation? = reduced ? nil : .spring(duration: 0.36, bounce: 0.19)

            ZStack(alignment: .leading) {
                SelectionLens(held: tracking)
                    .frame(width: step, height: 29)
                    .scaleEffect(x: tracking && !reduced ? 1.08 : 1, y: tracking && !reduced ? 1.13 : 1)
                    .offset(x: step * x)
                    .animation(spring, value: selected)
                    .animation(spring, value: tracking)
                    .allowsHitTesting(false)
                HStack(spacing: 0) {
                    ForEach(tabs.indices, id: \.self) { index in
                        let tab = tabs[index]
                        let active = index == preview
                        Button {
                            if model.tab != tab { model.selectTab(tab) }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: tab.icon)
                                    .scaleEffect(active && !reduced ? 1.11 : 1)
                                    .symbolEffect(.bounce, options: .speed(1.25), value: active && !reduced)
                                Text(tab.rawValue)
                            }
                            .foregroundStyle(active ? palette.ink : .primary.opacity(0.72))
                            .font(.system(size: 12, weight: active ? .semibold : .medium))
                            .frame(width: step, height: 29)
                            .contentShape(.rect)
                            .hoverLight()
                            .animation(reduced ? nil : .easeOut(duration: 0.17), value: active)
                        }
                        .buttonStyle(MotionButtonStyle(pressedScale: 0.91))
                        .accessibilityAddTraits(tab == model.tab ? .isSelected : [])
                    }
                }
            }
            .contentShape(.rect)
            .highPriorityGesture(DragGesture(minimumDistance: 4)
                .updating($finger) { value, state, _ in state = value.location.x }
                .onEnded { value in
                    let i = max(0, min(tabs.count - 1, Int(value.location.x / max(1, step))))
                    if tabs[i] != model.tab { model.selectTab(tabs[i]) }
                })
        }
        .frame(height: 29)
        .padding(3).background(.primary.opacity(0.075), in: Capsule())
        .accessibilityElement(children: .contain)
    }
}
