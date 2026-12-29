import CommitCore
import SwiftUI

struct NavigationHeader: View {
    let model: AppModel
    let pin: PanelPin
    @Environment(\.palette) private var palette

    private var title: String {
        if model.managing { return "管理项目" }
        switch model.accountPage {
        case .login: return "账号登录"
        case .projects: return "选择项目"
        case .disconnect: return "退出登录"
        case nil: return "添加项目"
        }
    }

    private var showsManagement: Bool {
        guard !model.managing, !model.prefs.projects.isEmpty else { return false }
        switch model.accountPage {
        case .login, .disconnect: return false
        case .projects, nil: return true
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            Button(action: model.back) {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.left").fontWeight(.bold)
                    Text("返回")
                }
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(palette.ink)
                .padding(.horizontal, 12).frame(height: 33)
                .background(palette.ink.opacity(0.13), in: .capsule)
                .contentShape(.capsule)
            }
            .buttonStyle(MotionButtonStyle())
            .keyboardShortcut(.cancelAction)
            .help("返回上一级（Esc 或 ⌘[）")
            Text(title).font(.system(size: 17, weight: .bold))
            Spacer(minLength: 0)
            if showsManagement {
                ManageProjectsButton(model: model)
            }
            PanelPinButton(pin: pin).buttonStyle(MotionButtonStyle())
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(height: 53)
    }
}

struct ManageProjectsButton: View {
    let model: AppModel
    var compact = false
    @Environment(\.palette) private var palette

    var body: some View {
        Button { model.managing = true } label: {
            Text(compact ? "管理" : "管理项目").font(.system(size: 12, weight: .semibold))
                .foregroundStyle(palette.ink).padding(.horizontal, 5).frame(height: 30)
                .contentShape(.rect)
        }
        .fixedSize().buttonStyle(MotionButtonStyle()).accessibilityLabel("管理项目")
        .help("移除已添加的项目或清除同步缓存")
    }
}

struct RemoveProjectButton: View {
    let model: AppModel
    let id: UUID
    let name: String

    var body: some View {
        Button(role: .destructive) { model.requestCleanup([id], action: .remove) } label: {
            Image(systemName: "trash").frame(width: 32, height: 34).contentShape(.rect)
        }
        .buttonStyle(MotionButtonStyle()).foregroundStyle(.red)
        .disabled(model.fetching.contains(id))
        .help(model.fetching.contains(id) ? "正在同步，请稍后移除" : "从提交簿移除「\(name)」")
        .accessibilityLabel("移除 \(name)")
    }
}

struct CleanupMenu: View {
    let model: AppModel
    let item: Project

    var body: some View {
        Divider()
        if item.isRemote {
            Button("清除同步缓存…", systemImage: "externaldrive.badge.minus") {
                model.requestCleanup([item.id], action: .clearCache)
            }.disabled(model.fetching.contains(item.id))
        }
        Button("移除项目…", systemImage: "trash", role: .destructive) {
            model.requestCleanup([item.id], action: .remove)
        }.disabled(model.fetching.contains(item.id))
    }
}

struct CacheUsage {
    let sizes: [UUID: Int64]

    private func format(_ bytes: Int64) -> String {
        bytes == 0 ? "0 B" : ByteCountFormatter.string(fromByteCount: bytes, countStyle: .memory)
    }

    func size(of id: UUID) -> String {
        sizes[id].map(format) ?? "无法读取"
    }

    func total(for ids: Set<UUID>) -> String {
        let known = ids.compactMap { sizes[$0] }
        if !ids.isEmpty && known.isEmpty { return "无法读取" }
        let value = format(known.reduce(0, +))
        return known.count == ids.count ? value : "≥ \(value)"
    }
}

private struct ProjectManagementTools: View {
    @Binding var filter: ProjectFilter
    let total: String
    let allPicked: Bool
    let canPick: Bool
    let selectAll: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            Picker("项目来源", selection: $filter.source) {
                ForEach(ProjectFilter.Source.allCases, id: \.self) { source in
                    Text(source.rawValue).tag(source)
                }
            }
            .pickerStyle(.segmented).labelsHidden()
            .help("远程包含 GitHub、GitLab 和其他远程仓库，GitLab 包含自建实例")
            HStack {
                TextField("搜索项目或路径", text: $filter.search).textFieldStyle(.roundedBorder)
                let filtered = filter.source != .all || !filter.search.isEmpty
                Button(allPicked ? "取消全选" : (filtered ? "全选结果" : "全选"), action: selectAll)
                    .disabled(!canPick).help("仅选择当前列表中未在同步的项目")
            }
            HStack {
                Menu {
                    Picker("排序方式", selection: $filter.order) {
                        ForEach(ProjectFilter.Order.allCases, id: \.self) { order in
                            Text(order.rawValue).tag(order)
                        }
                    }.pickerStyle(.inline)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.up.arrow.down")
                        Text(filter.order.rawValue)
                        Image(systemName: "chevron.down").imageScale(.small)
                    }.frame(height: 21).contentShape(.rect)
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                .help("调整管理列表的排序，不影响主面板")
                .accessibilityLabel("项目排序，\(filter.order.rawValue)")
                Spacer(minLength: 0)
                Text("缓存总计 \(total)")
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.85)
                    .help("所有项目在本机的同步缓存，不含本地源码及废纸篓。≥ 表示部分项目无法读取。")
            }.font(.callout.weight(.semibold))
        }
    }
}

struct ProjectManager: View {
    let model: AppModel
    @State private var filter = ProjectFilter()
    @State private var picked: Set<UUID> = []
    @State private var usage: CacheUsage?

    var body: some View {
        let projects = model.prefs.projects
        let items = filter.items(in: projects, accounts: model.accountStore.accounts, pinned: model.pinned,
                                 sizes: usage?.sizes ?? [:])
        let available = Set(items.lazy.filter { !model.fetching.contains($0.id) }.map(\.id))
        let selected = available.intersection(picked)
        let remote = Set(items.lazy.filter { $0.isRemote && selected.contains($0.id) }.map(\.id))
        VStack(spacing: 8) {
            ProjectManagementTools(filter: $filter, total: usage?.total(for: Set(projects.map(\.id))) ?? "计算中…",
                                   allPicked: selected == available && !selected.isEmpty, canPick: !available.isEmpty) {
                picked = selected == available ? [] : available
            }
            if items.isEmpty {
                EmptyPanel(symbol: "magnifyingglass", title: "没有匹配的项目", message: "请调整筛选范围或搜索关键词。")
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(items) { item in
                            ManagedProjectRow(model: model, item: item, selected: selected.contains(item.id),
                                              size: usage?.size(of: item.id) ?? "计算中…") {
                                if !picked.insert(item.id).inserted { picked.remove(item.id) }
                            }
                        }
                    }
                }.frame(maxHeight: .infinity).id(filter)
            }
            Divider()
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("已选 \(selected.count) / \(items.count)").font(.callout)
                    if !selected.isEmpty, let usage {
                        Text("缓存 \(usage.total(for: selected))").font(.caption).foregroundStyle(.secondary)
                    }
                }.monospacedDigit().lineLimit(1).frame(height: 32)
                Spacer()
                Button("清除缓存") { model.requestCleanup(remote, action: .clearCache, in: items) }
                    .disabled(remote.isEmpty).help("保留项目，只清除所选远程项目的快照")
                Button("移除项目", role: .destructive) { model.requestCleanup(selected, action: .remove, in: items) }
                    .disabled(selected.isEmpty)
            }
            Text("清除缓存会保留项目并关闭自动同步。移除项目也会清除其缓存。两种操作都不会删除源码或远端仓库。")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 7)
        .task(id: model.cleaning ? [] : projects) {
            guard !model.cleaning else { return }
            // Coalesce rapid batch completions. Search and selection reuse the same scan.
            if usage != nil, model.isSyncing {
                try? await Task.sleep(for: .milliseconds(300))
            }
            guard !Task.isCancelled, let sizes = try? await model.cacheSizes(for: projects),
                  !Task.isCancelled else { return }
            usage = CacheUsage(sizes: sizes)
        }
        .onChange(of: filter.source) { picked.removeAll() }
        .onChange(of: filter.search) { picked.removeAll() }
        .onChange(of: available) { picked.formIntersection(available) }
        .onChange(of: model.cleanupRequest == nil) {
            if model.cleanupRequest == nil { picked.removeAll() }
        }
    }
}

private struct ManagedProjectRow: View {
    let model: AppModel
    let item: Project
    let selected: Bool
    let size: String
    let toggle: () -> Void
    @Environment(\.palette) private var palette

    private var status: String {
        if model.fetching.contains(item.id) { return "同步中" }
        guard item.isRemote else { return "本地" }
        return item.synchronizedAt == nil ? "无快照" : "已同步"
    }

    var body: some View {
        HStack(spacing: 2) {
            Button(action: toggle) {
                HStack(spacing: 8) {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 16)).foregroundStyle(selected ? palette.ink : Color.secondary)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(item.name).font(.headline).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 4)
                            Text("\(status) · \(size)").font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary).fixedSize()
                        }
                        Text(item.location).lineLimit(1).truncationMode(.middle).font(.caption).foregroundStyle(.secondary)
                    }
                }.padding(.leading, 10).padding(.vertical, 9).contentShape(.rect)
            }
            .buttonStyle(MotionButtonStyle()).help(item.location).disabled(model.fetching.contains(item.id))
            .accessibilityAddTraits(selected ? .isSelected : [])
            RemoveProjectButton(model: model, id: item.id, name: item.name)
        }
        .padding(.trailing, 3)
        .background(palette.ink.opacity(selected ? 0.12 : 0), in: .rect(cornerRadius: 12))
        .frosted(12)
        .contextMenu { CleanupMenu(model: model, item: item) }
    }
}

struct CleanupConfirmation: View {
    let model: AppModel
    let request: CleanupRequest
    @State private var listHeight: CGFloat?

    private var explanation: String {
        if request.failed { return "未能安全移到废纸篓。以下项目已保留，请检查缓存目录和文件权限后重试。" }
        if request.action == .clearCache {
            return "缓存将移到废纸篓。保留项目和账号，关闭自动同步。手动刷新包含这些项目的范围时，会重新下载缓存。"
        }
        if request.projects.contains(where: \.isRemote) {
            return "从提交簿移除所列项目，并将远程项目的缓存移到废纸篓。本地源码、远端仓库和登录账号都会保留。"
        }
        return "仅从提交簿的项目列表中移除。本地仓库和所有文件都会保留。"
    }

    var body: some View {
        let busy = request.projects.contains { model.fetching.contains($0.id) }
        VStack(spacing: 15) {
            Image(systemName: request.action == .remove ? "trash" : "externaldrive.badge.minus")
                .font(.system(size: 26, weight: .medium)).foregroundStyle(.red)
            Text(request.failed ? "有 \(request.projects.count) 个项目未处理" :
                 (request.action == .remove ? "移除 \(request.projects.count) 个项目？" : "清除 \(request.projects.count) 个项目的缓存？"))
                .font(.title3.bold())
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(request.projects) { item in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.name).font(.headline)
                            Text(item.location).font(.caption).foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }.padding(12)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: listHeight)
            .frosted(14)
            Text(explanation).font(.callout).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            if busy { Text("所选项目正在同步，请稍后再试。").font(.caption).foregroundStyle(.orange) }
            HStack(spacing: 14) {
                Button(request.failed ? "关闭" : "取消", action: model.back).keyboardShortcut(.cancelAction)
                if model.cleaning {
                    ProgressView().controlSize(.small)
                } else {
                    Button(role: .destructive) {
                        Task { await model.confirmCleanup() }
                    } label: {
                        Text(request.failed ? "重试" : request.action.rawValue)
                            .fontWeight(.semibold).foregroundStyle(.white)
                            .padding(.horizontal, 15).frame(height: 31)
                            .background(Color(red: 0.79, green: 0.15, blue: 0.16), in: .capsule)
                            .contentShape(.capsule)
                    }.buttonStyle(MotionButtonStyle()).disabled(busy).opacity(busy ? 0.45 : 1)
                }
            }.disabled(model.cleaning)
        }
        .padding(16)
        .frame(maxHeight: .infinity)
    }
}
