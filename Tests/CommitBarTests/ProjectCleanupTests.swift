import CommitCore
import Foundation
import os
import XCTest
@testable import CommitBar

private struct CleanupVault: TokenVault {
    let item = OSAllocatedUnfairLock(initialState: "")
    func save(_ token: String, for id: UUID) throws { item.withLock { $0 = token } }
    func read(for id: UUID) throws -> String { item.withLock { $0 } }
    func remove(for id: UUID) throws { XCTFail("Cleaning projects must not disconnect an account") }
}

@MainActor
private struct CleanupFixture {
    let suite = "CleanupTest.\(UUID())"
    let defaults: UserDefaults
    let root: URL
    let store: AccountStore
    var cache: URL { root.appending(path: "Remotes") }
    var bin: URL { root.appending(path: "Trash") }

    init() throws {
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        root = FileManager.default.temporaryDirectory.appending(path: suite)
        store = AccountStore(defaults: defaults, vault: CleanupVault()) { _, _ in
            DirectoryListing(user: ForgeUser(id: 1, username: "test"), repositories: [])
        }
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
    }

    func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }

    func remote(_ name: String, account: Account? = nil, automatic: Bool = false) throws -> Project {
        var project = try Project(remote: "https://github.com/test/\(name).git", accountID: account?.id)
        project.automaticSync = automatic
        project.synchronizedAt = .now
        let directory = project.repository(in: cache)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(project.location.utf8).write(to: directory.appending(path: "commitbar-source"))
        return project
    }

    func model(_ projects: [Project]? = nil, selection: UUID? = nil, deny: UUID? = nil,
               beforeTrash: @escaping @Sendable () -> Void = {},
               synchronize: @escaping AppModel.Synchronize = { _, _, _ in XCTFail("Unexpected synchronization") })
        throws -> AppModel {
        if let projects {
            var initial = Preferences()
            initial.projects = projects
            initial.selection = selection
            defaults.set(try JSONEncoder().encode(initial), forKey: "workspace.v1")
        }
        return AppModel(defaults: defaults, accountStore: store, cache: cache, trash: { [cache, bin] folder in
            guard folder.deletingLastPathComponent().standardizedFileURL.path == cache.standardizedFileURL.path,
                  let id = UUID(uuidString: folder.lastPathComponent) else {
                XCTFail("Unexpected trash destination")
                throw CocoaError(.fileWriteNoPermission)
            }
            guard id != deny else { throw CocoaError(.fileWriteNoPermission) }
            beforeTrash()
            try FileManager.default.moveItem(at: folder, to: bin.appending(path: id.uuidString))
        }, synchronize: synchronize)
    }
}

@MainActor
final class ProjectCleanupTests: XCTestCase {
    func testBackCancelsOneLevelAtATimeAndKeepsTheSelectedProject() async throws {
        let fixture = try CleanupFixture()
        defer { fixture.tearDown() }
        let (account, _) = try await fixture.store.connect(server: ForgeServer(forge: .github), token: "example")
        let item = try fixture.remote("app", account: account)
        let model = try fixture.model([item], selection: item.id)
        XCTAssertFalse(model.canGoBack)
        model.adding = true
        model.accountPage = .projects(account, [])
        model.managing = true
        model.requestCleanup([item.id], action: .remove)
        XCTAssertFalse(model.shortcut(0))
        model.back()
        XCTAssertNil(model.cleanupRequest)
        XCTAssertTrue(model.managing)
        model.back()
        XCTAssertFalse(model.managing)
        XCTAssertNotNil(model.accountPage)
        model.back()
        XCTAssertNil(model.accountPage)
        XCTAssertTrue(model.canGoBack)
        model.back()
        XCTAssertFalse(model.canGoBack)
        XCTAssertEqual(model.project, item)
        XCTAssertTrue(FileManager.default.fileExists(atPath: item.repository(in: fixture.cache).path))
    }

    private func waitForIdle(_ model: AppModel) async throws {
        for _ in 0..<500 where model.isSyncing || model.reading {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertFalse(model.isSyncing)
        XCTAssertFalse(model.reading)
    }

    func testBulkRemovalConfirmsOnlyDisplayedProjectsInTheirSortOrder() async throws {
        let fixture = try CleanupFixture()
        defer { fixture.tearDown() }
        let first = try fixture.remote("app")
        let last = try fixture.remote("app-web")
        let hidden = try fixture.remote("docs")
        let gitlab = try Project(remote: "https://gitlab.com/test/app.git")
        let local = Project(folder: fixture.root.appending(path: "app"))
        let model = try fixture.model([local, first, gitlab, last, hidden], selection: hidden.id)
        let filter = ProjectFilter(source: .github, search: "app", order: .newest)
        let shown = filter.items(in: model.prefs.projects)
        // Even stale selections must not include other sources or hidden search results.
        let ids = Set(model.prefs.projects.map(\.id))
        model.requestCleanup(ids, action: .remove, in: shown)
        XCTAssertEqual(model.cleanupRequest?.projects, [last, first])
        await model.confirmCleanup()
        try await waitForIdle(model)
        XCTAssertEqual(model.prefs.projects, [local, gitlab, hidden])
        XCTAssertTrue(FileManager.default.fileExists(atPath: hidden.repository(in: fixture.cache).path))
    }

    func testRemoveMixedSelectionPreservesLocalFilesAndCleansPersistedPinsAndScope() async throws {
        let fixture = try CleanupFixture()
        defer { fixture.tearDown() }
        let source = fixture.root.appending(path: "Work")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        let file = source.appending(path: "README.md")
        try Data("keep".utf8).write(to: file)
        let local = Project(folder: source)
        let remote = try fixture.remote("remove")
        let keep = try Project(remote: "https://github.com/test/keep.git")
        let other = try Project(remote: "https://github.com/test/other.git")
        let model = try fixture.model([local, remote, keep, other], selection: remote.id)
        model.requestCleanup([local.id, remote.id], action: .clearCache)
        XCTAssertEqual(model.cleanupRequest?.projects, [remote])
        model.back()
        XCTAssertNil(model.cleanupRequest)
        XCTAssertTrue(FileManager.default.fileExists(atPath: remote.repository(in: fixture.cache).path))
        for item in [local, remote, keep] { model.togglePin(item.id) }
        model.setScope([local.id, remote.id, keep.id])

        let failed = await model.cleanProjects([local.id, remote.id], action: .remove)
        XCTAssertTrue(failed.isEmpty)
        XCTAssertEqual(try Data(contentsOf: file), Data("keep".utf8))
        XCTAssertFalse(FileManager.default.fileExists(atPath: remote.repository(in: fixture.cache).path))
        let marker = remote.repository(in: fixture.bin).appending(path: "commitbar-source")
        XCTAssertEqual(try Data(contentsOf: marker), Data(remote.location.utf8))
        XCTAssertEqual(model.prefs.projects, [keep, other])
        XCTAssertNotEqual(model.prefs.selection, remote.id)
        XCTAssertEqual(model.pinned, [keep.id])
        XCTAssertEqual(model.subset, [keep.id])
        for key in ["ui.pinned", "ui.subset"] {
            XCTAssertEqual(fixture.defaults.stringArray(forKey: key), [keep.id.uuidString])
        }
        let restored = try fixture.model()
        XCTAssertEqual(restored.prefs, model.prefs)
        XCTAssertEqual(restored.pinned, model.pinned)
        XCTAssertEqual(restored.subset, model.subset)
        try await waitForIdle(model)

        // A project without a snapshot can still be removed, including the final entry.
        let remaining = await restored.cleanProjects([other.id], action: .remove)
        XCTAssertTrue(remaining.isEmpty)
        XCTAssertTrue(restored.subset.isEmpty)
        let last = await restored.cleanProjects([keep.id], action: .remove)
        XCTAssertTrue(last.isEmpty)
        XCTAssertTrue(restored.prefs.projects.isEmpty)
        XCTAssertNil(restored.prefs.selection)
        XCTAssertNil(restored.report)
        XCTAssertNil(restored.pendingStats)
        XCTAssertTrue(restored.pinned.isEmpty)
        XCTAssertTrue(try fixture.model().prefs.projects.isEmpty)
    }

    func testClearCacheKeepsAccountAndProjectDisablesAutomaticDownloadAndAllowsManualSync() async throws {
        let fixture = try CleanupFixture()
        defer { fixture.tearDown() }
        let (account, _) = try await fixture.store.connect(server: ForgeServer(forge: .github), token: "sample")
        let project = try fixture.remote("demo", account: account, automatic: true)
        let model = try fixture.model([project], selection: project.id)
        model.togglePin(project.id)
        let failed = await model.cleanProjects([project.id], action: .clearCache)
        XCTAssertTrue(failed.isEmpty)
        try await waitForIdle(model)
        XCTAssertFalse(FileManager.default.fileExists(atPath: project.repository(in: fixture.cache).path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: project.repository(in: fixture.bin).path))
        var cleared = project
        cleared.automaticSync = false
        cleared.synchronizedAt = nil
        XCTAssertEqual(model.prefs.projects, [cleared])
        XCTAssertEqual(model.project, cleared)
        XCTAssertEqual(fixture.store.accounts, [account])
        XCTAssertEqual(try account.token(in: fixture.store.vault), "sample")

        let restored = try fixture.model(synchronize: { address, _, auth in
            XCTAssertEqual(address, project.location)
            XCTAssertNotNil(auth)
        })
        XCTAssertEqual(restored.project, cleared)
        XCTAssertEqual(restored.pinned, [project.id])
        restored.refresh()
        try await waitForIdle(restored)
        XCTAssertNotNil(restored.project?.synchronizedAt)
        XCTAssertEqual(restored.project?.automaticSync, false)
    }

    func testPartialFailurePreservesFailedProjectsAndDoesNotTrashAnotherRepository() async throws {
        let fixture = try CleanupFixture()
        defer { fixture.tearDown() }
        let good = try fixture.remote("good")
        let denied = try fixture.remote("denied", automatic: true)
        let wrong = try fixture.remote("wrong", automatic: true)
        let marker = wrong.repository(in: fixture.cache).appending(path: "commitbar-source")
        try Data(good.location.utf8).write(to: marker)
        let model = try fixture.model([good, denied, wrong], selection: denied.id, deny: denied.id)
        model.togglePin(denied.id)
        model.requestCleanup([good.id, denied.id, wrong.id], action: .remove)
        await model.confirmCleanup()
        XCTAssertTrue(model.cleanupRequest?.failed == true)
        XCTAssertEqual(model.cleanupRequest?.projects, [denied, wrong])
        model.back()
        XCTAssertEqual(model.prefs.projects, [denied, wrong])
        XCTAssertEqual(model.project, denied)
        XCTAssertEqual(model.pinned, [denied.id])
        XCTAssertEqual(try fixture.model().prefs, model.prefs)
        XCTAssertTrue(FileManager.default.fileExists(atPath: denied.repository(in: fixture.cache).path))
        XCTAssertEqual(try Data(contentsOf: marker), Data(good.location.utf8))
        XCTAssertTrue(FileManager.default.fileExists(atPath: good.repository(in: fixture.bin).path))
        let retry = await model.cleanProjects([denied.id], action: .clearCache)
        XCTAssertEqual(retry, [denied.id])
        XCTAssertEqual(model.project, denied)
        try await waitForIdle(model)
    }

    func testConcurrentCleanupAndImportCannotRaceWithTrash() async throws {
        let fixture = try CleanupFixture()
        defer { fixture.tearDown() }
        let (account, _) = try await fixture.store.connect(server: ForgeServer(forge: .github), token: "sample")
        let project = try fixture.remote("busy", account: account)
        let repo = ForgeRepository(id: 1, path: "test/new", cloneURL: "https://github.com/test/new.git",
                                   isPrivate: true, archived: false)
        let entered = OSAllocatedUnfairLock(initialState: false)
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let model = try fixture.model([project], selection: project.id, beforeTrash: {
            entered.withLock { $0 = true }
            XCTAssertEqual(gate.wait(timeout: .now() + 5), .success)
        })
        let clearing = Task { await model.cleanProjects([project.id], action: .clearCache) }
        for _ in 0..<200 where !entered.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(model.cleaning)
        model.refresh()
        XCTAssertFalse(model.isSyncing)
        XCTAssertThrowsError(try model.importRepositories([repo], from: account))
        let busy = await model.cleanProjects([project.id], action: .remove)
        XCTAssertEqual(busy, [project.id])
        gate.signal()
        let failed = await clearing.value
        XCTAssertTrue(failed.isEmpty)
        try await waitForIdle(model)
        XCTAssertEqual(model.prefs.projects.map(\.id), [project.id])
        XCTAssertNil(model.project?.synchronizedAt)
    }

    func testParallelRefreshProtectsAllActiveCachesAndSkipsCleanedQueueEntries() async throws {
        let fixture = try CleanupFixture()
        defer { fixture.tearDown() }
        let projects = try (0..<8).map { try fixture.remote("app\($0)") }
        let active = Set(projects.prefix(5).map(\.id))
        let gate = DispatchSemaphore(value: 0)
        defer { for _ in projects { gate.signal() } }
        let calls = OSAllocatedUnfairLock(initialState: Set<String>())
        let model = try fixture.model(projects, synchronize: { address, _, _ in
            calls.withLock { _ = $0.insert(address) }
            XCTAssertEqual(gate.wait(timeout: .now() + 10), .success)
        })
        model.refresh()
        XCTAssertEqual(model.fetching, active)
        let failed = await model.cleanProjects(active.union([projects[5].id]), action: .remove)
        XCTAssertEqual(failed, active)
        let uncleared = await model.cleanProjects(active.union([projects[6].id]), action: .clearCache)
        XCTAssertEqual(uncleared, active)
        XCTAssertEqual(model.batchProgress?.skipped, 2)
        for _ in projects { gate.signal() }
        try await waitForIdle(model)
        XCTAssertEqual(calls.withLock { $0 }, Set((projects.prefix(5) + [projects[7]]).map(\.location)))
        XCTAssertEqual(model.lastSync?.succeeded, 6)
        XCTAssertEqual(model.lastSync?.skipped, 2)
        XCTAssertFalse(model.prefs.projects.contains { $0.id == projects[5].id })
        XCTAssertNil(model.prefs.projects.first { $0.id == projects[6].id }?.synchronizedAt)
        XCTAssertEqual(try fixture.model().prefs, model.prefs)
    }

    func testBusyProjectIsProtectedAndQueuedProjectsCannotBeRecreatedByBatch() async throws {
        let fixture = try CleanupFixture()
        defer { fixture.tearDown() }
        let (account, _) = try await fixture.store.connect(server: ForgeServer(forge: .github), token: "sample")
        let active = try fixture.remote("active", account: account)
        let remove = try fixture.remote("remove", account: account)
        let clear = try fixture.remote("clear", account: account, automatic: true)
        let last = try fixture.remote("last", account: account)
        let projects = [active, remove, clear, last]
        let repos = projects.enumerated().map { index, item in
            ForgeRepository(id: Int64(index + 1), path: "test/\(item.name)", cloneURL: item.location,
                            isPrivate: true, archived: false)
        }
        let calls = OSAllocatedUnfairLock(initialState: [String]())
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let model = try fixture.model(projects, synchronize: { address, _, _ in
            calls.withLock { $0.append(address) }
            if address == active.location { XCTAssertEqual(gate.wait(timeout: .now() + 5), .success) }
        })
        try model.importRepositories(repos, from: account)
        for _ in 0..<200 where calls.withLock({ $0.isEmpty }) { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(model.fetching, [active.id])
        XCTAssertThrowsError(try model.importRepositories(repos, from: account))
        let failed = await model.cleanProjects([active.id, remove.id], action: .remove)
        XCTAssertEqual(failed, [active.id])
        let uncleared = await model.cleanProjects([active.id, clear.id], action: .clearCache)
        XCTAssertEqual(uncleared, [active.id])
        gate.signal()
        try await waitForIdle(model)
        XCTAssertEqual(calls.withLock { $0 }, [active.location, last.location])
        XCTAssertEqual(model.prefs.projects.map(\.id), [active.id, clear.id, last.id])
        let cleared = try XCTUnwrap(model.prefs.projects.first { $0.id == clear.id })
        XCTAssertNil(cleared.synchronizedAt)
        XCTAssertFalse(cleared.automaticSync)
        XCTAssertTrue(FileManager.default.fileExists(atPath: active.repository(in: fixture.cache).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: clear.repository(in: fixture.cache).path))
        XCTAssertEqual(try fixture.model().prefs, model.prefs)
    }
}
