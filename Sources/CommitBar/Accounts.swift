import CommitCore
import Foundation
import Observation

/// Only this non-secret information is stored in UserDefaults.
struct Account: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let server: ForgeServer
    let user: ForgeUser
    let label: String

    var title: String {
        label.isEmpty ? "@\(user.username)" : "@\(user.username) · \(label)"
    }

    // Bind the Keychain item to its issuer as well as to the local UUID. An edited
    // preferences file must never be able to redirect a saved token to another host.
    private struct Credential: Codable {
        let server: ForgeServer
        let userID: Int64
        let token: String
    }

    func save(_ token: String, in vault: any TokenVault) throws {
        let credential = Credential(server: server, userID: user.id, token: token)
        try vault.save(JSONEncoder().encode(credential).base64EncodedString(), for: id)
    }

    func token(in vault: any TokenVault) throws -> String {
        let value = try vault.read(for: id)
        guard let data = Data(base64Encoded: value),
              let credential = try? JSONDecoder().decode(Credential.self, from: data),
              credential.server == server, credential.userID == user.id else {
            throw AccountError.disconnected
        }
        return credential.token
    }

    func authorization(in vault: any TokenVault) throws -> GitAuthorization {
        try GitAuthorization(server: server, username: server.forge == .github ? user.username : "oauth2",
                             token: token(in: vault))
    }
}

enum AccountError: LocalizedError {
    case disconnected, wrongUser, busy, invalidProject

    var errorDescription: String? {
        switch self {
        case .disconnected: "账号已断开，请在「添加项目」中重新登录并选择该仓库。"
        case .wrongUser: "Token 所属账号不一致，请为新账号单独登录。"
        case .busy: "正在处理其他账号请求，请稍后重试。"
        case .invalidProject: "项目地址与当前服务器不匹配，请刷新列表。"
        }
    }
}

struct DirectoryListing: Sendable {
    let user: ForgeUser
    let repositories: [ForgeRepository]
}

@MainActor @Observable
final class AccountStore {
    typealias Discover = @Sendable (ForgeServer, String) async throws -> DirectoryListing

    private(set) var accounts: [Account]
    private let defaults: UserDefaults
    private let key = "accounts.v1"
    let vault: any TokenVault
    private let discover: Discover
    private(set) var saving = false
    private static let credentialQueue = DispatchQueue(label: "my.commit-bar.credentials", qos: .userInitiated)
    @ObservationIgnored private var syncReads: [UUID: Task<GitAuthorization, Error>] = [:]
    @ObservationIgnored private var changingCredential: UUID?

    init(defaults: UserDefaults, vault: any TokenVault = KeychainTokenVault(),
         discover: @escaping Discover = { server, token in
             let client = try ForgeClient(server: server, token: token)
             let user = try await client.user()
             try Task.checkCancellation()
             return try await DirectoryListing(user: user, repositories: client.repositories())
         }) {
        self.defaults = defaults
        self.vault = vault
        self.discover = discover
        accounts = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([Account].self, from: $0) } ?? []
    }

    func account(for id: UUID) -> Account? {
        accounts.first { $0.id == id }
    }

    // Share in-flight reads as well as results, including a cancelled Keychain
    // prompt. One cancelled prompt should not cause the next project to ask again.
    func syncAuthorization(for id: UUID) async throws -> GitAuthorization {
        guard let account = account(for: id) else { throw AccountError.disconnected }
        guard changingCredential != id else { throw AccountError.busy }
        let read: Task<GitAuthorization, Error>
        if let existing = syncReads[id] {
            read = existing
        } else {
            read = Task { [vault] in
                try await withCheckedThrowingContinuation { continuation in
                    Self.credentialQueue.async {
                        continuation.resume(with: Result { try account.authorization(in: vault) })
                    }
                }
            }
            syncReads[id] = read
        }
        let result = await read.result
        guard self.account(for: id) == account else { throw AccountError.disconnected }
        // Replacing a token can leave all of the account metadata unchanged.
        guard syncReads[id] == read else { throw AccountError.busy }
        return try result.get()
    }

    func endSync() {
        syncReads.removeAll()
    }

    private func updateAccounts(_ next: [Account], changing id: UUID,
                                write: @escaping @Sendable (any TokenVault) throws -> Void) async throws {
        let data = try JSONEncoder().encode(next)
        changingCredential = id
        syncReads[id] = nil
        defer { changingCredential = nil }
        try await Task.detached(priority: .userInitiated) { [vault] in
            try write(vault)
        }.value
        accounts = next
        defaults.set(data, forKey: key)
    }

    /// Discover every page before saving. Failed logins and partial lists leave an
    /// existing connection intact. A label allows one GitHub token per organization.
    func connect(server: ForgeServer, token: String, label: String = "", replacing: Account? = nil)
        async throws -> (Account, [ForgeRepository]) {
        guard !saving else { throw AccountError.busy }
        saving = true
        defer { saving = false }
        if let replacing, replacing.server != server || !accounts.contains(replacing) {
            throw AccountError.disconnected
        }
        let token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        let listing = try await discover(server, token)
        try Task.checkCancellation()
        if let replacing, replacing.user.id != listing.user.id { throw AccountError.wrongUser }
        let label = replacing?.label ?? label.trimmingCharacters(in: .whitespacesAndNewlines)
        let old = accounts.first { $0.server == server && $0.user.id == listing.user.id && $0.label == label }
        let account = Account(id: old?.id ?? UUID(), server: server, user: listing.user, label: label)
        var next = accounts
        if let i = next.firstIndex(where: { $0.id == account.id }) { next[i] = account }
        else { next.append(account) }
        try await updateAccounts(next, changing: account.id) { vault in
            try account.save(token, in: vault)
        }
        return (account, listing.repositories)
    }

    func repositories(for account: Account) async throws -> [ForgeRepository] {
        guard accounts.contains(account) else { throw AccountError.disconnected }
        let token = try await Task.detached(priority: .userInitiated) { [vault] in
            try account.token(in: vault)
        }.value
        try Task.checkCancellation()
        let listing = try await discover(account.server, token)
        guard listing.user.id == account.user.id, accounts.contains(account) else { throw AccountError.wrongUser }
        return listing.repositories
    }

    func disconnect(_ account: Account) async throws {
        guard !saving else { throw AccountError.busy }
        saving = true
        defer { saving = false }
        let next = accounts.filter { $0.id != account.id }
        try await updateAccounts(next, changing: account.id) { vault in
            try vault.remove(for: account.id)
        }
    }
}
