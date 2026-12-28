import CommitCore
import SwiftUI

enum AccountPage {
    case login(Forge, Account?)
    case projects(Account, [ForgeRepository]?)
    case disconnect(Account)
}

extension Forge {
    var name: String { self == .github ? "GitHub" : "GitLab" }
}

struct AccountButtons: View {
    let accounts: [Account]
    @Binding var page: AccountPage?
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(spacing: 8) {
            ForEach(accounts) { account in
                Button { page = .projects(account, nil) } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "person.crop.circle.fill").font(.title2).foregroundStyle(palette.ink)
                        AccountLabel(account: account)
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(10).frosted(12).contentShape(.rect)
                }.help("读取最新项目列表或管理登录")
            }
            HStack(spacing: 10) {
                ForEach(Forge.allCases, id: \.self) { forge in
                    Button { page = .login(forge, nil) } label: {
                        Label("连接 \(forge.name)", systemImage: forge == .github ? "chevron.left.forwardslash.chevron.right" : "point.3.connected.trianglepath.dotted")
                            .font(.system(size: 13, weight: .semibold))
                            .frame(maxWidth: .infinity).frame(height: 40)
                            .foregroundStyle(palette.ink)
                            .background(palette.ink.opacity(0.09), in: .rect(cornerRadius: 13))
                            .frosted(13).contentShape(.rect)
                    }.help(forge == .github ? "使用个人访问令牌登录 GitHub" : "登录 GitLab.com 或自建 GitLab")
                }
            }
        }.buttonStyle(MotionButtonStyle())
    }
}

struct AccountLabel: View {
    let account: Account

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(account.server.forge.name)  \(account.title)").font(.headline)
            Text(account.server.baseURL.absoluteString).foregroundStyle(.secondary).font(.caption)
        }
        .lineLimit(1).truncationMode(.middle)
        .help("\(account.title)\n\(account.server.baseURL.absoluteString)")
    }
}

struct TokenLogin: View {
    let store: AccountStore
    let forge: Forge
    let replacing: Account?
    @Binding var page: AccountPage?
    @State private var address = "https://gitlab.com"
    @State private var token = ""
    @State private var label = ""
    @State private var error: String?
    @State private var pending: Task<Void, Never>?
    @FocusState private var tokenFocused: Bool
    @Environment(\.palette) private var palette

    private func server() throws -> ForgeServer {
        if let replacing { return replacing.server }
        if forge == .gitlab && address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw LoginError.emptyAddress
        }
        return try ForgeServer(forge: forge, address: forge == .github ? "" : address)
    }

    private enum LoginError: LocalizedError {
        case emptyAddress
        var errorDescription: String? { "请填写 GitLab 的 HTTPS 实例地址。" }
    }

    private func login() {
        guard pending == nil, !token.isEmpty else { return }
        error = nil
        pending = Task {
            defer { pending = nil }
            do {
                let result = try await store.connect(server: server(), token: token, label: label, replacing: replacing)
                try Task.checkCancellation()
                token = ""
                page = .projects(result.0, result.1)
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Label(replacing == nil ? "连接 \(forge.name)" : "更新 \(forge.name) Token", systemImage: "key.fill")
                    .font(.system(size: 20, weight: .bold))
                Text("登录后自动读取有权限的项目，选中并同步后才会下载提交历史。")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 10) {
                    if let replacing {
                        AccountLabel(account: replacing)
                    } else if forge == .gitlab {
                        Text("GitLab 实例地址").font(.headline)
                        TextField("https://git.example.com", text: $address)
                            .onChange(of: address) { token = ""; error = nil }
                        Text("自建服务请填 HTTPS 根地址，可含端口和子路径，无需填写 /api/v4。")
                            .foregroundStyle(.secondary).font(.caption).fixedSize(horizontal: false, vertical: true)
                    }
                    HStack {
                        Text("个人访问令牌").font(.headline)
                        Spacer()
                        if let server = try? server(), let url = server.createTokenURL {
                            Link("创建 Token ↗", destination: url).font(.callout)
                        }
                    }
                    SecureField("粘贴 Token", text: $token)
                        .privacySensitive()
                        .focused($tokenFocused)
                        .onSubmit(login)
                        .onChange(of: token) { error = nil }
                    if forge == .github && replacing == nil {
                        TextField("备注（选填，如个人、组织名）", text: $label)
                    }
                    Text(forge == .github
                         ? "选择仓库范围，Metadata 和 Contents 均设为只读。不同组织可用不同备注，同账号同备注会更新原令牌。"
                         : "需要 read_api 和 read_repository 两项只读权限。")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .textFieldStyle(.roundedBorder).disabled(pending != nil)
                .padding(14).frosted(15)
                Label("令牌保存在这台 Mac 的钥匙串中。", systemImage: "lock.shield")
                    .font(.caption).foregroundStyle(.secondary)
                if let error {
                    Text(error).font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Button("返回") { page = nil }.keyboardShortcut(.cancelAction)
                    Spacer()
                    if pending != nil {
                        ProgressView().controlSize(.small)
                        Text("正在读取全部项目…").foregroundStyle(.secondary)
                    } else {
                        Button("登录并读取项目", action: login).keyboardShortcut(.defaultAction)
                            .buttonStyle(.borderedProminent).tint(palette.ink)
                            .disabled(token.isEmpty || store.saving)
                    }
                }
            }.padding(12)
        }
        .scrollBounceBehavior(.basedOnSize)
        .onAppear { tokenFocused = forge == .github || replacing != nil }
        .onDisappear { pending?.cancel(); token = "" }
    }
}

private extension ForgeServer {
    var createTokenURL: URL? {
        let path = forge == .github
            ? "/settings/personal-access-tokens/new?name=CommitBar&contents=read&metadata=read"
            : "/-/user_settings/personal_access_tokens?name=CommitBar&scopes=read_api,read_repository"
        return URL(string: baseURL.absoluteString + path)
    }
}

struct DisconnectAccount: View {
    let store: AccountStore
    let account: Account
    @Binding var page: AccountPage?
    @State private var error: String?

    var body: some View {
        VStack(spacing: 15) {
            Spacer()
            Text("退出 \(account.title)？").font(.headline)
            Text(account.server.baseURL.absoluteString).font(.caption).foregroundStyle(.secondary)
            Text("将删除本机钥匙串中的 Token，保留已添加的项目和快照。重新登录并选中这些项目后可恢复同步。")
                .foregroundStyle(.secondary)
            if let error { Text(error).foregroundStyle(.orange) }
            HStack {
                Button("取消") { page = nil }.keyboardShortcut(.cancelAction)
                Button("退出登录", role: .destructive) {
                    Task {
                        do {
                            try await store.disconnect(account)
                            page = nil
                        } catch { self.error = error.localizedDescription }
                    }
                }
            }.disabled(store.saving)
            Spacer()
        }.padding().multilineTextAlignment(.center)
    }
}
