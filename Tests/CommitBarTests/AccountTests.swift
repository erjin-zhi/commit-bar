import CommitCore
import Foundation
import XCTest
@testable import CommitBar

private final class MemoryVault: TokenVault, @unchecked Sendable {
    private let lock = NSLock()
    private var items: [UUID: String] = [:]

    func read(for id: UUID) throws -> String {
        guard let value = lock.withLock({ items[id] }) else { throw AccountError.disconnected }
        return value
    }
    func save(_ token: String, for id: UUID) throws { lock.withLock { items[id] = token } }
    func remove(for id: UUID) throws { lock.withLock { items[id] = nil } }
}

private final class Downloads: @unchecked Sendable {
    private let lock = NSLock()
    private var calls: [(String, Bool)] = []
    var urls: [String] { lock.withLock { calls.map(\.0) } }
    var usingToken: [Bool] { lock.withLock { calls.map(\.1) } }

    func sync(_ address: String, _ folder: URL, _ auth: GitAuthorization?) throws {
        lock.withLock { calls.append((address, auth != nil)) }
        if address.hasSuffix("offline.git") { throw CocoaError(.fileReadUnknown) }
    }
}

private let directory: AccountStore.Discover = { server, token in
    if token == "denied" { throw AccountError.disconnected }
    let user = ForgeUser(id: token == "another" ? 34 : 12, username: "demo")
    let repos = ["team/first", "team/offline", "team/last"].enumerated().map { index, path in
        ForgeRepository(id: Int64(index + 1), path: path, cloneURL: server.baseURL.absoluteString + "/" + path + ".git",
                        isPrivate: true, archived: false)
    }
    return DirectoryListing(user: user, repositories: repos)
}

@MainActor
final class AccountTests: XCTestCase {
    private func waitForSync(_ model: AppModel) async throws {
        for _ in 0..<300 where model.isSyncing || model.reading {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertFalse(model.isSyncing)
        XCTAssertFalse(model.reading)
    }

    func testLoginReadsAllProjectsAndRestoresAccountsWithoutPlaintextToken() async throws {
        let suite = "AccountTest.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let vault = MemoryVault()
        let store = AccountStore(defaults: defaults, vault: vault, discover: directory)
        let github = try ForgeServer(forge: .github)
        let (personal, repos) = try await store.connect(server: github, token: "  secret-value\n")
        XCTAssertEqual(repos.count, 3)
        XCTAssertEqual(try personal.token(in: vault), "secret-value")
        XCTAssertFalse(String(decoding: try XCTUnwrap(defaults.data(forKey: "accounts.v1")), as: UTF8.self)
            .contains("secret-value"))
        let (organization, _) = try await store.connect(server: github, token: "second", label: "team")
        XCTAssertNotEqual(personal.id, organization.id)
        let gitlab = try ForgeServer(forge: .gitlab, address: "https://git.example.org:8080/scm")
        let (company, _) = try await store.connect(server: gitlab, token: "third")
        let restored = AccountStore(defaults: defaults, vault: vault, discover: directory)
        XCTAssertEqual(restored.accounts, [personal, organization, company])
        let fetched = try await restored.repositories(for: company)
        XCTAssertEqual(fetched.first?.cloneURL, "https://git.example.org:8080/scm/team/first.git")
        let tampered = Account(id: personal.id, server: gitlab, user: personal.user, label: "")
        XCTAssertThrowsError(try tampered.token(in: vault))
        try await restored.disconnect(organization)
        XCTAssertThrowsError(try vault.read(for: organization.id))
        XCTAssertEqual(try personal.token(in: vault), "secret-value")
        XCTAssertEqual(AccountStore(defaults: defaults, vault: vault).accounts, [personal, company])
    }

    func testTokenReplacementKeepsIdentityAndRejectsFailedLoginOrWrongAccount() async throws {
        let suite = "AccountTest.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let vault = MemoryVault()
        let store = AccountStore(defaults: defaults, vault: vault, discover: directory)
        let server = try ForgeServer(forge: .github)
        let (account, _) = try await store.connect(server: server, token: "original")
        for token in ["denied", "another"] {
            do {
                _ = try await store.connect(server: server, token: token, replacing: account)
                XCTFail("Login should have failed")
            } catch {}
            XCTAssertEqual(try account.token(in: vault), "original")
            XCTAssertEqual(store.accounts, [account])
        }
        let (replacement, _) = try await store.connect(server: server, token: "new", replacing: account)
        XCTAssertEqual(account.id, replacement.id)
        XCTAssertEqual(try account.token(in: vault), "new")
        XCTAssertEqual(store.accounts.count, 1)
    }

    func testBatchContinuesOnFailureAndDisconnectedSyncNeverUsesLocalCredentials() async throws {
        let suite = "AccountTest.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = AccountStore(defaults: defaults, vault: MemoryVault(), discover: directory)
        let server = try ForgeServer(forge: .gitlab)
        let (account, repos) = try await store.connect(server: server, token: "sample")
        let downloads = Downloads()
        let cache = FileManager.default.temporaryDirectory.appending(path: suite)
        let model = AppModel(defaults: defaults, accountStore: store, cache: cache, synchronize: downloads.sync)
        let bad = ForgeRepository(id: 4, path: "team/wrong", cloneURL: "https://other.example/team/wrong.git",
                                  isPrivate: true, archived: false)
        XCTAssertThrowsError(try model.importRepositories(repos + [bad], from: account))
        XCTAssertTrue(model.prefs.projects.isEmpty)
        try model.importRepositories(repos + [repos[0]], from: account)
        try await waitForSync(model)
        XCTAssertEqual(downloads.urls, repos.map(\.cloneURL))
        XCTAssertEqual(downloads.usingToken, [true, true, true])
        XCTAssertTrue(model.warning?.contains("offline") == true)
        XCTAssertEqual(model.prefs.projects.map { $0.synchronizedAt != nil }, [true, false, true])
        XCTAssertNil(model.batchProgress)
        let first = try XCTUnwrap(model.prefs.projects.first)
        XCTAssertEqual(first.accountID, account.id)
        model.togglePin(first.id)
        try await store.disconnect(account)
        let restored = AppModel(defaults: defaults, accountStore: store, cache: cache, synchronize: downloads.sync)
        restored.select(first.id)
        restored.refresh()
        try await waitForSync(restored)
        XCTAssertTrue(restored.warning?.contains("断开") == true)
        XCTAssertEqual(downloads.urls.count, 3)
        let (newAccount, _) = try await store.connect(server: server, token: "new")
        try restored.importRepositories([repos[0]], from: newAccount)
        try await waitForSync(restored)
        XCTAssertEqual(restored.project?.accountID, newAccount.id)
        XCTAssertEqual(restored.project?.id, first.id)
        XCTAssertTrue(restored.pinned.contains(first.id))
        XCTAssertEqual(restored.prefs.projects.count, 3)
        restored.draft = first.location
        restored.addRemote()
        try await waitForSync(restored)
        XCTAssertNil(restored.project?.accountID)
        XCTAssertEqual(restored.project?.id, first.id)
        XCTAssertEqual(downloads.usingToken.suffix(2), [true, false])
    }

    func testRefreshUsesEachAccountAndNeverFallsBackForDisconnectedProjects() async throws {
        let suite = "AccountTest.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = AccountStore(defaults: defaults, vault: MemoryVault(), discover: directory)
        let (hub, _) = try await store.connect(server: ForgeServer(forge: .github), token: "sample")
        let labServer = try ForgeServer(forge: .gitlab, address: "https://git.example.org:8443/lab")
        let (lab, _) = try await store.connect(server: labServer, token: "sample")
        let github = try Project(remote: "https://github.com/team/app.git", accountID: hub.id)
        let gitlab = try Project(remote: "https://git.example.org:8443/lab/team/app.git", accountID: lab.id)
        let manual = try Project(remote: "git@host:team/app.git")
        var disconnected = try Project(remote: "https://github.com/other/repo.git", accountID: UUID())
        disconnected.synchronizedAt = .distantPast
        var prefs = Preferences()
        prefs.projects = [github, gitlab, manual, disconnected]
        defaults.set(try JSONEncoder().encode(prefs), forKey: "workspace.v1")
        let model = AppModel(defaults: defaults, accountStore: store,
                             cache: FileManager.default.temporaryDirectory.appending(path: suite),
                             synchronize: { address, _, auth in
            XCTAssertNotEqual(address, "https://github.com/other/repo.git")
            XCTAssertEqual(auth != nil, address != manual.location)
        })
        model.refresh()
        try await waitForSync(model)
        XCTAssertEqual(model.lastSync?.succeeded, 3)
        XCTAssertEqual(model.lastSync?.failed, 1)
        XCTAssertEqual(model.prefs.projects.last, disconnected)
        XCTAssertTrue(model.warning?.contains("断开") == true)
    }

    func testStoppingBatchLeavesRemainingProjectsAvailableForRetry() async throws {
        let suite = "AccountTest.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = AccountStore(defaults: defaults, vault: MemoryVault(), discover: directory)
        let (account, repos) = try await store.connect(server: ForgeServer(forge: .github), token: "sample")
        let downloads = Downloads()
        let gate = DispatchSemaphore(value: 0)
        let model = AppModel(defaults: defaults, accountStore: store,
                             cache: FileManager.default.temporaryDirectory.appending(path: suite),
                             synchronize: { address, folder, auth in
            try downloads.sync(address, folder, auth)
            if address == repos[0].cloneURL { _ = gate.wait(timeout: .now() + 3) }
        })
        try model.importRepositories(repos, from: account)
        for _ in 0..<100 where downloads.urls.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertNotNil(model.batchProgress)
        XCTAssertThrowsError(try model.importRepositories([repos[2]], from: account))
        model.stopBatch()
        gate.signal()
        try await waitForSync(model)
        XCTAssertEqual(downloads.urls, [repos[0].cloneURL])
        XCTAssertEqual(model.prefs.projects.map { $0.synchronizedAt != nil }, [true, false, false])
        let id = model.prefs.projects[2].id
        model.select(id)
        model.refresh()
        try await waitForSync(model)
        XCTAssertEqual(downloads.urls, [repos[0].cloneURL, repos[2].cloneURL])
        XCTAssertNotNil(model.project?.synchronizedAt)
    }

    func testOldWorkspaceDecodesWithoutAccountInformation() throws {
        let old = """
        {"projects":[{"id":"624BF308-534E-4465-9DED-B184E7076B43","name":"tools","location":"git@host:team/tools.git",
        "source":"local","isRemote":true,"automaticSync":true}],"span":7}
        """
        let saved = try JSONDecoder().decode(Preferences.self, from: Data(old.utf8))
        let oldRemote = try XCTUnwrap(saved.projects.first)
        XCTAssertNil(oldRemote.accountID)
        XCTAssertTrue(oldRemote.automaticSync)
    }
}
