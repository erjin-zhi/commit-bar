import CommitCore
import SwiftUI

struct AccountProjects: View {
    let model: AppModel
    let account: Account
    let initial: [ForgeRepository]?
    @Binding var page: AccountPage?
    @State private var repositories: [ForgeRepository] = []
    @State private var search = ""
    @State private var picked: Set<Int64> = []
    @State private var revision = 0
    @State private var loading = true
    @State private var error: String?

    private func load() async {
        loading = true
        error = nil
        do {
            let result: [ForgeRepository]
            if revision == 0, let initial { result = initial }
            else { result = try await model.accountStore.repositories(for: account) }
            try Task.checkCancellation()
            repositories = result
            picked.formIntersection(result.lazy.filter { $0.canImport }.map(\.id))
        } catch {
            if Task.isCancelled { return }
            self.error = error.localizedDescription
        }
        loading = false
    }

    private func add() {
        do {
            try model.importRepositories(repositories.filter { picked.contains($0.id) }, from: account)
        } catch { self.error = error.localizedDescription }
    }

    var body: some View {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = query.isEmpty ? repositories : repositories.filter { $0.path.localizedCaseInsensitiveContains(query) }
        let existing = Dictionary(model.prefs.projects.filter(\.isRemote).map { ($0.location, $0.id) },
                                  uniquingKeysWith: { first, _ in first })
        VStack(spacing: 12) {
            HStack {
                AccountLabel(account: account)
                Spacer()
                Button("刷新项目", systemImage: "arrow.clockwise") { revision += 1 }
                    .labelStyle(.iconOnly).disabled(loading).help("重新读取全部项目")
                Menu {
                    Button("更新 Token…") { page = .login(account.server.forge, account) }
                    Button("退出登录…", role: .destructive) { page = .disconnect(account) }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }.menuIndicator(.hidden).menuStyle(.button).help("管理账号").fixedSize()
            }
            if loading {
                Spacer()
                ProgressView().controlSize(.small)
                Text("正在读取全部项目…").foregroundStyle(.secondary)
                Spacer()
            } else if let error {
                Spacer()
                EmptyPanel(symbol: "exclamationmark.triangle", title: "无法读取项目", message: error)
                HStack {
                    Button("更新 Token") { page = .login(account.server.forge, account) }
                    Button("重试") { revision += 1 }
                }
                Spacer()
            } else if repositories.isEmpty {
                EmptyPanel(symbol: "tray", title: "没有可访问的项目",
                           message: "请检查 Token 的仓库范围、组织授权和成员权限。")
            } else {
                HStack {
                    TextField("搜索项目、组织或群组", text: $search).textFieldStyle(.roundedBorder)
                    Button(query.isEmpty ? "全选" : "全选结果") {
                        picked.formUnion(matches.lazy.filter { $0.canImport }.map(\.id))
                    }.disabled(matches.isEmpty)
                    Button("取消选择") { picked.removeAll() }.disabled(picked.isEmpty)
                }.controlSize(.small)
                if matches.isEmpty {
                    EmptyPanel(symbol: "magnifyingglass", title: "没有匹配的项目", message: "请更换关键词。")
                } else {
                    ScrollView {
                        LazyVStack(spacing: 5) {
                            ForEach(matches) { repo in
                                let id = existing[repo.cloneURL]
                                HStack(spacing: 6) {
                                    RepositoryRow(repo: repo, selected: picked.contains(repo.id), added: id != nil) {
                                        if !picked.insert(repo.id).inserted { picked.remove(repo.id) }
                                    }
                                    if let id {
                                        RemoveProjectButton(model: model, id: id, name: repo.path)
                                    }
                                }
                            }
                        }
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(maxHeight: .infinity)
                }
                VStack(alignment: .leading, spacing: 7) {
                    Text(model.fetching == nil ? "仅同步勾选项目。已添加的同地址项目会改用此账号。" : "请等待当前同步完成后再添加。")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Text("已选 \(picked.count) / 共 \(repositories.count) 个").monospacedDigit().foregroundStyle(.secondary)
                        Spacer()
                        Button("添加并同步", action: add).keyboardShortcut(.defaultAction)
                            .buttonStyle(.borderedProminent).disabled(picked.isEmpty || model.fetching != nil)
                    }
                }
            }
        }
        .padding(.vertical, 8)
        .task(id: revision) { await load() }
        .onChange(of: existing) { old, new in
            for repo in repositories where old[repo.cloneURL] != nil && new[repo.cloneURL] == nil {
                picked.remove(repo.id)
            }
        }
    }
}

private struct RepositoryRow: View {
    let repo: ForgeRepository
    let selected: Bool
    let added: Bool
    let toggle: () -> Void
    @Environment(\.palette) private var palette

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 8) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 16)).foregroundStyle(selected ? palette.ink : Color.secondary)
                VStack(alignment: .leading, spacing: 3) {
                    Text(repo.path).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                    HStack(spacing: 8) {
                        Label(repo.isPrivate ? "非公开" : "公开", systemImage: repo.isPrivate ? "lock" : "globe")
                        if repo.archived { Text("已归档") }
                        if added { Text("已添加").foregroundStyle(palette.ink) }
                        if !repo.canImport { Text("地址不支持").foregroundStyle(.orange) }
                    }.font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(10).background(palette.ink.opacity(selected ? 0.08 : 0), in: .rect(cornerRadius: 12))
            .frosted(12).contentShape(.rect)
        }
        .buttonStyle(MotionButtonStyle()).disabled(!repo.canImport).help(repo.path)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
