import CommitCore
import SwiftUI

struct ProjectStrip: View {
    @Environment(\.accessibilityReduceMotion) private var reduced
    let model: AppModel
    @Environment(\.palette) private var palette
    @Environment(\.panelWidth) private var panelWidth

    var body: some View {
        let projects = model.ordered
        let compact = panelWidth < 420
        let slots = min(max(2, projects.count), panelWidth >= 580 ? 5 : panelWidth >= 490 ? 4 : 3)
        let gap: CGFloat = compact ? 4 : 5
        HStack(spacing: compact ? 4 : 6) {
            Button { model.select(nil) } label: {
                HStack(spacing: 5) {
                    Image(systemName: "square.stack.3d.up.fill")
                    Text(model.subset.isEmpty ? "全部" : "已选 \(model.compared.count)")
                }
                .padding(.horizontal, compact ? 6 : 9)
                .stripStyle(selected: model.project == nil, palette: palette, id: nil)
            }
            .fixedSize()
            .help("多仓对比  ⌘0")
            .accessibilityLabel("对比所选仓库")
            Divider().frame(height: 16)
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    HStack(spacing: gap) {
                        ForEach(Array(projects.enumerated()), id: \.element.id) { index, project in
                            let name = model.prefs.projects.label(for: project)
                            let pinned = model.pinned.contains(project.id)
                            Button {
                                if model.project != project { model.select(project.id) }
                            } label: {
                                HStack(spacing: compact ? 3 : 4) {
                                    if pinned {
                                        Image(systemName: "pin.fill").font(.system(size: 9))
                                    } else if index < 9 {
                                        Text(String(index + 1)).font(.system(size: 10, weight: .semibold, design: .rounded))
                                            .fixedSize().opacity(0.72)
                                    }
                                    Text(name).lineLimit(1).minimumScaleFactor(0.9).truncationMode(.middle)
                                }
                                .padding(.horizontal, compact ? 4 : 5)
                                .containerRelativeFrame(.horizontal, count: slots, span: 1, spacing: gap)
                                .stripStyle(selected: model.project?.id == project.id, palette: palette, id: project.id)
                            }
                            .help(name + (index < 9 ? "  ⌘\(index + 1)" : "") + "\n" + project.location + "\n右键可置顶")
                            .accessibilityLabel(name)
                            .accessibilityAddTraits(model.project?.id == project.id ? .isSelected : [])
                            .contextMenu {
                                PinAction(model: model, item: project)
                                CleanupMenu(model: model, item: project)
                            }
                            .id(project.id)
                        }
                        if projects.count == 1 {
                            Button(action: model.chooseFolders) {
                                Label("多选添加", systemImage: "folder.badge.plus")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(palette.ink)
                                    .padding(.horizontal, 8).frame(height: 26)
                                    .contentShape(.rect)
                            }.help("按住 Command 可一次选中多个本地仓库")
                        }
                    }
                    .scrollTargetLayout()
                }
                .transformAnchorPreference(key: StripPosition.self, value: .bounds) { layout, anchor in layout.viewport = anchor }
                .scrollTargetBehavior(.viewAligned)
                .scrollIndicators(.never)
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                .onAppear {
                    if let id = model.project?.id { proxy.scrollTo(id, anchor: .center) }
                }
                .onChange(of: model.project?.id) { _, id in
                    if let id = id ?? projects.first?.id {
                        withAnimation(reduced ? nil : .snappy(duration: 0.30)) { proxy.scrollTo(id, anchor: .center) }
                    }
                }
                .onChange(of: slots) {
                    if let id = model.project?.id { proxy.scrollTo(id, anchor: .center) }
                }
                .onChange(of: model.pinned) {
                    if let first = model.ordered.first { proxy.scrollTo(first.id, anchor: .leading) }
                }
            }
            if projects.count > slots {
                Menu {
                    ForEach(projects) { item in
                        Button(model.prefs.projects.label(for: item)) { model.select(item.id) }
                    }
                } label: {
                    Image(systemName: "chevron.down.circle").frame(width: 19, height: 23)
                }.menuStyle(.button).menuIndicator(.hidden)
                    .help("切换仓库，也可以在项目栏横向滚动")
                    .accessibilityLabel("其他仓库")
            }
        }
        .buttonStyle(MotionButtonStyle(pressedScale: 0.93))
        .backgroundPreferenceValue(StripPosition.self) { layout in
            GeometryReader { proxy in
                if let anchor = layout.selected {
                    let frame = proxy[anchor]
                    let visible = layout.id == nil ? frame : layout.viewport.map { frame.intersection(proxy[$0]) } ?? frame
                    if !visible.isNull && visible.width > 1 {
                        SelectionLens()
                            .frame(width: visible.width, height: frame.height)
                            .offset(x: visible.minX, y: frame.minY)
                            .animation(reduced ? nil : .spring(duration: 0.36, bounce: 0.16), value: layout.id)
                    }
                }
            }.allowsHitTesting(false)
        }
        .animation(reduced ? nil : .spring(duration: 0.36, bounce: 0.18), value: model.project?.id)
        .animation(reduced ? nil : .snappy(duration: 0.26), value: model.pinned)
        .frame(height: 28).padding(.bottom, 9)
    }
}

// Draw the glass below the entire strip. Nested scroll-view glass can sample
// the labels above it, so use the selected button's anchor in strip coordinates.
private struct StripPosition: PreferenceKey {
    var selected: Anchor<CGRect>?
    var id: UUID?
    var viewport: Anchor<CGRect>?

    static var defaultValue: StripPosition { StripPosition() }
    static func reduce(value: inout StripPosition, nextValue: () -> StripPosition) {
        let next = nextValue()
        if next.selected != nil { value.selected = next.selected; value.id = next.id }
        if let view = next.viewport { value.viewport = view }
    }
}

private extension View {
    func stripStyle(selected: Bool, palette: Palette, id: UUID?) -> some View {
        self.font(.system(size: 12, weight: selected ? .semibold : .medium))
            .foregroundStyle(selected ? palette.ink : Color.primary.opacity(0.79))
            .frame(height: 26)
            .background(.primary.opacity(0.045), in: .capsule)
            .anchorPreference(key: StripPosition.self, value: .bounds) { anchor in
                selected ? StripPosition(selected: anchor, id: id) : .defaultValue
            }
            .hoverLight()
            .contentShape(.capsule)
    }
}

struct PinAction: View {
    let model: AppModel
    let item: Project
    var body: some View {
        let active = model.pinned.contains(item.id)
        Button(active ? "取消置顶" : "置顶项目", systemImage: active ? "pin.slash" : "pin") {
            model.togglePin(item.id)
        }
    }
}

struct ScopeMenu: View {
    let model: AppModel
    var body: some View {
        Button {
            model.choosingScope = true
        } label: {
            FilterLabel(symbol: "checklist", text: "仓库 \(model.compared.count)/\(model.prefs.projects.count)",
                        active: !model.subset.isEmpty)
        }
        .buttonStyle(MotionButtonStyle()).fixedSize().help("选择要一起对比的仓库")
    }
}

struct ScopeChooser: View {
    let model: AppModel
    @State var picked: Set<UUID>
    @State private var search = ""
    @Environment(\.palette) private var palette
    @Environment(\.panelWidth) private var panelWidth

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 6) {
                SectionHeading(icon: "checklist", title: "选择对比仓库")
                Spacer()
                Button("全选") { picked = Set(model.prefs.projects.map(\.id)) }
                if !model.pinned.isEmpty {
                    Button("只选置顶") { picked = model.pinned }
                }
                Button("清空") { picked.removeAll() }
            }.controlSize(panelWidth < 400 ? .small : .regular)
            TextField("搜索仓库", text: $search)
                .textFieldStyle(.roundedBorder)
            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(model.ordered.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }) { item in
                        let selected = picked.contains(item.id)
                        Button {
                            if !picked.insert(item.id).inserted { picked.remove(item.id) }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(selected ? palette.ink : Color.secondary)
                                    .font(.system(size: 16))
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(model.prefs.projects.label(for: item)).font(.headline)
                                    Text(item.location).font(.caption).foregroundStyle(.secondary)
                                }.lineLimit(1).truncationMode(.middle)
                                Spacer()
                                if model.pinned.contains(item.id) {
                                    Image(systemName: "pin.fill").foregroundStyle(palette.ink)
                                }
                            }
                            .padding(11).frame(maxWidth: .infinity, alignment: .leading)
                            .frosted(12).contentShape(.rect)
                        }
                        .buttonStyle(MotionButtonStyle()).help(item.location)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
            }
            .scrollIndicators(.never)
            HStack {
                Text("已选 \(picked.count) / \(model.prefs.projects.count)").foregroundStyle(.secondary)
                Spacer()
                Button("取消") { model.choosingScope = false }.keyboardShortcut(.cancelAction)
                Button("查看对比") {
                    model.choosingScope = false
                    model.tab = .compare
                    model.setScope(picked)
                }.disabled(picked.isEmpty).keyboardShortcut(.defaultAction)
            }
        }
        .padding(.vertical, 8)
    }
}
