import SwiftUI

struct AddProject: View {
    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var scheme
    @Bindable var model: AppModel
    @State private var page: AccountPage?

    var body: some View {
        switch page {
        case .login(let forge, let account):
            TokenLogin(store: model.accountStore, forge: forge, replacing: account, page: $page)
        case .projects(let account, let initial):
            AccountProjects(model: model, account: account, initial: initial, page: $page)
        case .disconnect(let account):
            DisconnectAccount(store: model.accountStore, account: account, page: $page)
        case nil:
            GeometryReader { area in
                ScrollView {
                    form(showPattern: area.size.height >= 555 && model.accountStore.accounts.isEmpty)
                        .frame(minHeight: area.size.height)
                }
                .scrollIndicators(.never)
                .scrollBounceBehavior(.basedOnSize)
            }
        }
    }

    private func form(showPattern: Bool) -> some View {
        VStack(alignment: .leading, spacing: 15) {
            Spacer(minLength: 0)
            if showPattern {
                WelcomePattern().frame(maxWidth: 390).frame(maxWidth: .infinity)
            }
            VStack(alignment: .leading, spacing: 7) {
                Text(model.prefs.projects.isEmpty ? "今天提交了几次？" : "添加 Git 项目")
                    .font(.system(size: 22, weight: .bold))
                Text("连接账号读取项目列表，或按住 ⌘ 多选本地仓库，一起查看提交趋势。")
                    .font(.callout).lineSpacing(3).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            AccountButtons(accounts: model.accountStore.accounts, page: $page)
            Button(action: model.chooseFolders) {
                Label("选择本地项目（可多选）", systemImage: "folder.badge.plus")
                    .font(.system(size: 14, weight: .semibold))
                    .frame(maxWidth: .infinity).frame(height: 40)
                    .foregroundStyle(scheme == .dark ? Color.black.opacity(0.84) : Color.white)
                    .background(palette.ink.gradient, in: .capsule)
                    .contentShape(.capsule)
            }
            .buttonStyle(MotionButtonStyle())
            .padding(.vertical, 5)
            VStack(alignment: .leading, spacing: 9) {
                Label("手动添加远程仓库", systemImage: "cloud").font(.headline)
                HStack {
                    TextField("输入 HTTPS 或 SSH 克隆地址", text: $model.draft)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { if canSync { model.addRemote() } }
                        .onChange(of: model.draft) { model.inputError = nil }
                    Button("同步", action: model.addRemote).disabled(!canSync)
                }
                if let error = model.inputError {
                    Text(error).foregroundStyle(.orange).font(.caption).fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("沿用本机的 Git 凭据。请勿在地址中填写令牌。\n首次同步会下载历史，后续可手动刷新。")
                        .font(.caption).foregroundStyle(.secondary).lineSpacing(3)
                }
            }
            .padding(16).frosted()
            if !model.prefs.projects.isEmpty {
                Button("返回") { model.adding = false }.keyboardShortcut(.cancelAction)
            }
            Spacer(minLength: 0)
        }.padding(.horizontal, 14)
    }

    private var canSync: Bool {
        model.fetching == nil && !model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

struct Removal: View {
    let model: AppModel

    var body: some View {
        VStack(spacing: 16) {
            Spacer()
            Text("从提交簿移除「\(model.title)」？").font(.headline)
            Text(model.project?.location ?? "").font(.caption).foregroundStyle(.secondary)
            Text(model.project?.isRemote == true
                 ? "独立的本机缓存会移到废纸篓，远程仓库保持原样。"
                 : "仅从项目列表移除，本地仓库和文件都会保留。")
                .foregroundStyle(.secondary)
            HStack {
                Button("取消") { model.confirmRemoval = false }.keyboardShortcut(.cancelAction)
                Button("移除", role: .destructive, action: model.remove)
            }
            Spacer()
        }.multilineTextAlignment(.center)
    }
}

/// Decorative calendar pattern on the welcome page. No example commits are saved.
private struct WelcomePattern: View {
    @Environment(\.palette) private var palette
    var body: some View {
        Canvas { context, size in
            let side = size.width / 26
            for column in 0..<26 {
                for row in 0..<7 {
                    let value = (column * 17 + row * 23 + column * row * 7) % 13
                    let strength = value < 5 || row == 6 ? 0.08 : Double(value - 3) / 10
                    let rect = CGRect(x: CGFloat(column) * side, y: CGFloat(row) * side, width: side - 3, height: side - 3)
                    context.fill(Path(roundedRect: rect, cornerRadius: 3), with: .color(palette.ink.opacity(strength)))
                }
            }
        }
        .frame(height: 104)
        .mask(LinearGradient(colors: [.black.opacity(0.28), .black, .black.opacity(0.78)],
                             startPoint: .leading, endPoint: .trailing))
        .accessibilityHidden(true)
    }
}
