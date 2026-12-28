import CommitCore
import SwiftUI

struct Panel: View {
    @Bindable var model: AppModel
    let sizing: PanelSizing
    let pin: PanelPin
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        GeometryReader { bounds in
            contents
                .disabled(model.cleanupRequest != nil)
                .accessibilityHidden(model.cleanupRequest != nil)
                .opacity(model.cleanupRequest == nil ? 1 : 0)
                .overlay {
                    if let request = model.cleanupRequest {
                        CleanupConfirmation(model: model, request: request)
                    }
                }
                .padding(.horizontal, 14)
                .frame(width: bounds.size.width, height: bounds.size.height)
                .environment(\.panelWidth, bounds.size.width)
                .overlay(alignment: .bottom) {
                    HStack {
                        ResizeGrip(left: true, sizing: sizing).frame(width: 26, height: 26)
                        Spacer()
                        ResizeGrip(left: false, sizing: sizing).frame(width: 26, height: 26)
                    }
                    .padding(.horizontal, 5).padding(.bottom, 5)
                }
        }
        .background { Backdrop() }
        .animation(reduced ? nil : .smooth(duration: 0.28), value: model.palette)
        .tint(model.palette.ink)
        .environment(\.palette, model.palette)
        .environment(\.locale, Locale(identifier: "zh_CN"))
    }

    private var contents: some View {
        VStack(spacing: 0) {
            if model.canGoBack {
                NavigationHeader(model: model, pin: pin)
            } else {
                Header(model: model, pin: pin)
            }
            if model.adding || model.prefs.projects.isEmpty {
                AddProject(model: model)
                    .disabled(model.managing)
                    .accessibilityHidden(model.managing)
                    .opacity(model.managing ? 0 : 1)
                    .overlay { if model.managing { ProjectManager(model: model) } }
            } else if model.managing {
                ProjectManager(model: model)
            } else if model.choosingScope {
                ScopeChooser(model: model, picked: Set(model.compared.map(\.id)))
            } else {
                ProjectStrip(model: model)
                Filters(model: model)
                if let progress = model.batchProgress {
                    HStack {
                        ProgressView().controlSize(.mini)
                        Text(progress).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button("停止后续同步", action: model.stopBatch).controlSize(.small)
                    }.font(.caption).padding(.top, 6)
                }
                if let warning = model.warning {
                    Notice(text: warning) { model.warning = nil }
                }
                if model.batchProgress == nil, let report = model.report, !report.errors.isEmpty, report.available > 0 || model.comparing {
                    Notice(text: "仅统计了 \(report.available) 个项目。\(report.errors.joined(separator: " "))")
                }
                // Switching repository should not tear down the tabs or reset the number transitions.
                if let stats = model.report?.stats ?? model.pendingStats, model.report?.available != 0 {
                    Metrics(stats: stats, span: model.prefs.span, show: model.show)
                        .disabled(model.report == nil)
                        .opacity(model.report == nil ? 0 : 1)
                        .animation(reduced ? nil : .easeOut(duration: 0.18), value: model.report == nil)
                        .accessibilityHidden(model.report == nil)
                } else if model.report?.available == 0 {
                    Text("没有可统计的仓库").foregroundStyle(.secondary).frame(height: 76)
                } else {
                    Color.clear.frame(height: 76)
                }
                SectionPicker(model: model)
                    .onChange(of: model.tab) { _, newValue in
                        if newValue != .log { model.slice = nil }
                    }
                    .padding(.bottom, 12)
                Group {
                    detailContent
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
                .animation(reduced ? nil : .easeOut(duration: 0.19), value: model.tab)
                .animation(reduced ? nil : .easeOut(duration: 0.16), value: model.report != nil)
            }
            Footer(model: model).padding(.horizontal, 20)
        }
        .animation(reduced ? nil : .snappy(duration: 0.24), value: model.adding)
        .animation(reduced ? nil : .snappy(duration: 0.24), value: model.choosingScope)
    }

    @ViewBuilder
    private var detailContent: some View {
        if let report = model.report, report.available > 0 || model.comparing {
            if report.stats.branches.isEmpty && !model.comparing {
                EmptyPanel(symbol: "arrow.triangle.branch",
                           title: model.project?.source == .tracking ? "还没有远程跟踪分支" : "这个仓库还没有提交",
                           message: model.project?.source == .tracking
                           ? "仓库中没有已获取的远程分支。可以添加远程地址来独立同步，或在终端执行 git fetch 后刷新。"
                           : "完成第一次提交后，这里会自动显示统计。")
            } else {
                Details(model: model, report: report)
                    .scrollIndicators(.never)
                    .id(model.tab)
                    .transition(reduced ? .identity : .asymmetric(
                        insertion: .opacity.combined(with: .offset(y: 7)), removal: .opacity
                    ))
            }
        } else if let project = model.project, project.isRemote, project.synchronizedAt == nil,
                  model.report?.available == 0, model.fetching == nil {
            VStack(spacing: 12) {
                Label("尚无本机快照", systemImage: "icloud.and.arrow.down").font(.headline)
                Text("同步此项目后即可查看提交历史。").foregroundStyle(.secondary)
                Button("同步此项目", action: model.refresh)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let report = model.report, model.fetching == nil {
            EmptyPanel(symbol: "exclamationmark.triangle", title: "暂时读不到提交",
                       message: report.errors.joined(separator: "\n"))
        } else {
            ReadProgress(syncing: model.fetching != nil)
        }
    }
}

private struct ReadProgress: View {
    let syncing: Bool
    @State private var visible = false

    var body: some View {
        VStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text(syncing ? "正在同步远程分支…" : "正在读取提交…")
                .foregroundStyle(.secondary)
        }
        .opacity(visible ? 1 : 0)
        .task {
            do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
            visible = true
        }
    }
}

private struct Header: View {
    @State private var turns = 0.0
    @Environment(\.panelWidth) private var width
    let model: AppModel
    let pin: PanelPin

    var body: some View {
        HStack(spacing: 10) {
            AppMark(project: model.project?.id)
            if model.prefs.projects.isEmpty {
                Text("提交簿").font(.system(size: 17, weight: .bold))
            } else {
                Menu {
                    if model.prefs.projects.count > 1 {
                        Button("对比全部项目", systemImage: "square.stack.3d.up") { model.compareAll() }
                        Divider()
                    }
                    ForEach(model.ordered) { item in
                        Button {
                            model.select(item.id)
                        } label: {
                            Label(model.prefs.projects.label(for: item),
                                  systemImage: item.id == model.project?.id ? "checkmark" : (item.isRemote ? "cloud" : "folder"))
                        }
                        .help(item.location)
                    }
                    Divider()
                    Button("添加项目…", systemImage: "plus") { model.choosingScope = false; model.adding = true }
                    if let project = model.project {
                        PinAction(model: model, item: project)
                        if project.isRemote {
                            Toggle("选中时每 5 分钟同步", isOn: Binding(get: { project.automaticSync }, set: { _ in model.toggleAutoSync() }))
                        }
                        CleanupMenu(model: model, item: project)
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(model.title).font(.system(size: 17, weight: .bold)).lineLimit(1)
                            .minimumScaleFactor(0.85).truncationMode(.middle)
                        Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary)
                    }
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                .help(model.project?.location ?? "按提交哈希合并每个项目上次选择的来源")
            }
            Spacer(minLength: 0)
            HStack(spacing: 3) {
                StyleMenu(model: model)
                if !model.prefs.projects.isEmpty && !model.choosingScope {
                    ManageProjectsButton(model: model, compact: width < 390)
                    Button { model.adding = true } label: {
                        ToolIcon(name: "plus")
                    }.accessibilityLabel("添加项目").help("添加项目")
                    if model.fetching != nil && model.project?.isRemote == true {
                        ProgressView().controlSize(.small).frame(width: 30, height: 30).help("正在同步远程项目")
                    } else {
                        Button {
                            turns += 1
                            model.refresh()
                        } label: {
                            ToolIcon(name: "arrow.clockwise", turn: turns)
                        }
                        .accessibilityLabel("刷新")
                        .help(model.project?.isRemote == true ? "同步远程仓库" : "重新读取本地数据和已有快照")
                        .disabled(model.reading)
                    }
                }
                PanelPinButton(pin: pin)
            }
            .buttonStyle(MotionButtonStyle(pressedScale: 0.84)).font(.system(size: 14, weight: .medium))
            .padding(.horizontal, 3).padding(.vertical, 2).fixedSize().glassControl()
        }
        .frame(height: 53)
    }
}

private struct Filters: View {
    @Environment(\.panelWidth) private var width
    let model: AppModel
    var body: some View {
        HStack(spacing: width < 420 ? 3 : 5) {
            if let project = model.project, !project.isRemote {
                Menu {
                    Button("本地分支", systemImage: "internaldrive") { model.setSource(.local) }
                    Button("远程跟踪（上次 fetch）", systemImage: "cloud") { model.setSource(.tracking) }
                } label: {
                    FilterLabel(symbol: project.source == .local ? "laptopcomputer" : "cloud",
                                text: project.source == .local ? "本地" : "远程跟踪")
                }
                .fixedSize()
                .help("远程跟踪只读取该仓库已获取的远程分支")
            } else if model.project == nil {
                ScopeMenu(model: model)
            } else {
                Label("远程快照", systemImage: "cloud")
                    .fixedSize().foregroundStyle(.secondary)
            }
            if !model.comparing {
                Menu {
                    Button("全部分支") { model.setBranch(nil) }
                    Divider()
                    ForEach(model.report?.stats.branches ?? []) { branch in
                        Button(branch.name) { model.setBranch(branch.name) }
                    }
                } label: {
                    FilterLabel(symbol: "arrow.triangle.branch", text: model.branch ?? "全部分支", active: model.branch != nil)
                }
                .help(model.branch ?? "选择分支")
                .frame(maxWidth: 120, alignment: .leading)
            }
            Spacer(minLength: 0)
            Menu {
                Button("全部作者") { model.setEmail(nil) }
                if let me = model.report?.identity {
                    Button("只看我 · \(me)") { model.setEmail(me) }
                }
                Divider()
                ForEach(model.report?.authors ?? [], id: \.self) { email in
                    Button(email) { model.setEmail(email) }
                }
            } label: {
                FilterLabel(symbol: "person", text: model.email.map {
                    $0 == model.report?.identity ? "只看我" : String($0.prefix(while: { $0 != "@" }))
                } ?? "全部作者", active: model.email != nil)
            }
            .help(model.email ?? "按提交作者邮箱筛选")
            Menu {
                ForEach(Span.allCases, id: \.self) { span in
                    Button(span.label) { model.setSpan(span) }
                }
            } label: {
                FilterLabel(symbol: "calendar", text: model.prefs.span.label)
            }.fixedSize()
        }
        .font(.system(size: 11.5, weight: .medium))
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
    }
}

struct FilterLabel: View {
    @Environment(\.palette) private var palette
    @Environment(\.panelWidth) private var width
    var symbol: String
    var text: String
    var active = false

    var body: some View {
        HStack(spacing: width < 420 ? 3 : 4) {
            if width >= 390 { Image(systemName: symbol).imageScale(.medium) }
            Text(text).lineLimit(1).truncationMode(.middle)
            Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).opacity(0.65)
        }
        .foregroundStyle(active ? palette.ink : .primary.opacity(0.78))
        .padding(.horizontal, width < 420 ? 6 : 8).frame(height: 25)
        .background(active ? palette.ink.opacity(0.11) : Color.clear, in: Capsule())
        .frosted(14)
        .hoverLight()
        .contentShape(.rect)
    }
}

extension SectionTab {
    var icon: String {
        switch self {
        case .compare: "rectangle.split.3x1"
        case .overview: "square.grid.2x2"
        case .daily: "calendar"
        case .branches: "arrow.triangle.branch"
        case .log: "list.bullet.rectangle"
        }
    }
}

private struct Footer: View {
    @Environment(\.palette) private var palette
    let model: AppModel

    private var message: String {
        if let item = model.project, item.isRemote {
            let sync = item.automaticSync ? "自动同步" : "远程快照"
            return item.synchronizedAt.map { "\(sync) · \(Stamp.dateTime.string(from: $0))" } ?? "尚未同步"
        }
        if model.prefs.projects.isEmpty {
            return "提交簿 · CommitBar"
        }
        let time = model.updated.map { Stamp.time.string(from: $0) } ?? "…"
        if model.project == nil { return "各项目所选来源 · \(time) 检查" }
        if model.project?.source == .tracking { return "上次 fetch 的分支 · \(time) 检查" }
        return "本地 · \(time) 检查"
    }

    var body: some View {
        HStack(spacing: 6) {
            let ok = model.report?.errors.isEmpty != false && model.warning == nil
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(ok ? palette.ink : .orange)
            Text(message).lineLimit(1)
            if model.report?.shallow == true {
                Text("浅克隆").foregroundStyle(.orange).help("仅统计本机可见的历史")
            }
            Spacer()
            VersionButton()
            Divider().frame(height: 10)
            Button("退出提交簿", systemImage: "power") { NSApp.terminate(nil) }
                .buttonStyle(.plain).labelStyle(.iconOnly).help("退出提交簿")
                .keyboardShortcut("q")
        }
        .foregroundStyle(.secondary).font(.system(size: 11)).frame(height: 35)
    }
}

private struct Notice: View {
    let text: String
    var close: (() -> Void)?
    var body: some View {
        HStack {
            Image(systemName: "exclamationmark.circle").foregroundStyle(.orange)
            Text(text).lineLimit(2).help(text)
            Spacer()
            if let close { Button("关闭", systemImage: "xmark", action: close).labelStyle(.iconOnly).buttonStyle(.plain) }
        }.font(.caption).padding(.top, 6)
    }
}

struct EmptyPanel: View {
    let symbol: String
    let title: String
    let message: String
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.title).foregroundStyle(.secondary)
            Text(title).font(.headline)
            Text(message).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }.padding(.horizontal, 16).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
