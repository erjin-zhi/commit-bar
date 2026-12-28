import CommitCore
import Foundation
import os
import XCTest
@testable import CommitBar

private struct BatchVault: TokenVault {
    private struct State: Sendable {
        var items: [UUID: String] = [:]
        var reads: [UUID: Int] = [:]
        var cancelled: UUID?
        var pause: DispatchSemaphore?
    }
    private let state = OSAllocatedUnfairLock(initialState: State())
    var reads: [UUID: Int] { state.withLock { $0.reads } }
    func cancelReads(for id: UUID?) { state.withLock { $0.cancelled = id } }
    func pauseNextRead(until gate: DispatchSemaphore) { state.withLock { $0.pause = gate } }
    func save(_ token: String, for id: UUID) throws { state.withLock { $0.items[id] = token } }
    func remove(for id: UUID) throws { state.withLock { $0.items[id] = nil } }
    func read(for id: UUID) throws -> String {
        let (value, gate) = try state.withLock {
            $0.reads[id, default: 0] += 1
            if $0.cancelled == id { throw CocoaError(.userCancelled) }
            guard let value = $0.items[id] else { throw AccountError.disconnected }
            let pause = $0.pause
            $0.pause = nil
            return (value, pause)
        }
        if let gate {
            XCTAssertEqual(gate.wait(timeout: .now() + 15), .success)
        }
        return value
    }
}

@MainActor
final class BatchCredentialTests: XCTestCase {
    private func fixture(includeOtherConnections: Bool = false, synchronize: @escaping AppModel.Synchronize)
        async throws -> (model: AppModel, vault: BatchVault, hub: UUID, lab: UUID, other: UUID?) {
        let suite = "BatchCredentialTest.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let cache = FileManager.default.temporaryDirectory.appending(path: suite)
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: false)
        addTeardownBlock {
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
            try FileManager.default.removeItem(at: cache)
        }
        let vault = BatchVault()
        let store = AccountStore(defaults: defaults, vault: vault) { _, _ in
            DirectoryListing(user: ForgeUser(id: 1, username: "demo"), repositories: [])
        }
        let github = try ForgeServer(forge: .github)
        let gitlab = try ForgeServer(forge: .gitlab, address: "https://git.example.invalid:8443/lab")
        let (hub, _) = try await store.connect(server: github, token: "fixture-hub")
        let (lab, _) = try await store.connect(server: gitlab, token: "fixture-lab")
        var prefs = Preferences()
        prefs.projects = try (0..<6).map { try Project(remote: "https://github.com/demo/p\($0).git", accountID: hub.id) }
        prefs.projects.append(try Project(remote: "https://git.example.invalid:8443/lab/team/tool.git", accountID: lab.id))
        var other: UUID?
        if includeOtherConnections {
            // Same server and user, separate access token for the organization.
            let (org, _) = try await store.connect(server: github, token: "fixture-org", label: "team")
            other = org.id
            prefs.projects.append(try Project(remote: "https://github.com/team/app.git", accountID: org.id))
            prefs.projects.append(try Project(remote: "https://github.com/demo/manual.git"))
        }
        defaults.set(try JSONEncoder().encode(prefs), forKey: "workspace.v1")
        let model = AppModel(defaults: defaults, accountStore: store, cache: cache, synchronize: synchronize)
        return (model, vault, hub.id, lab.id, other)
    }

    private func waitUntilIdle(_ model: AppModel) async throws {
        for _ in 0..<500 where model.isSyncing || model.reading {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertFalse(model.isSyncing)
        XCTAssertFalse(model.reading)
    }

    func testFiveWorkersAndQueuedProjectsShareOneReadPerAccountOnlyWithinRefresh() async throws {
        let calls = OSAllocatedUnfairLock(initialState: [String]())
        let gate = DispatchSemaphore(value: 0)
        func release() { for _ in 0..<5 { gate.signal() } }
        defer { release() }
        let f = try await fixture { address, _, auth in
            XCTAssertNotNil(auth)
            let firstFive = calls.withLock { $0.append(address); return $0.count <= 5 }
            if firstFive { XCTAssertEqual(gate.wait(timeout: .now() + 15), .success) }
        }
        let expected = f.model.visible.map(\.location)
        f.model.refresh()
        for _ in 0..<500 where calls.withLock({ $0.count < 5 }) { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(calls.withLock { $0.count }, 5)
        XCTAssertEqual(f.model.fetching.count, 5)
        XCTAssertEqual(f.vault.reads[f.hub], 1)
        release()
        try await waitUntilIdle(f.model)
        XCTAssertEqual(f.vault.reads, [f.hub: 1, f.lab: 1])
        XCTAssertEqual(calls.withLock { $0.sorted() }, expected.sorted())
        XCTAssertEqual(f.model.lastSync?.succeeded, 7)

        f.model.refresh()
        try await waitUntilIdle(f.model)
        XCTAssertEqual(f.vault.reads, [f.hub: 2, f.lab: 2])
        XCTAssertEqual(calls.withLock { $0.sorted() }, (expected + expected).sorted())
    }

    func testCancelledAccessFailsOnlyThatConnectionWithoutFallbackAndRetriesNextRefresh() async throws {
        let calls = OSAllocatedUnfairLock(initialState: [String]())
        let f = try await fixture(includeOtherConnections: true) { address, _, auth in
            XCTAssertEqual(auth != nil, !address.hasSuffix("/manual.git"))
            calls.withLock { $0.append(address) }
        }
        let org = try XCTUnwrap(f.other)
        XCTAssertNotEqual(org, f.hub)
        let allowed = f.model.visible.filter { $0.accountID != f.hub }.map(\.location)
        f.vault.cancelReads(for: f.hub)
        f.model.refresh()
        try await waitUntilIdle(f.model)
        XCTAssertEqual(f.vault.reads, [f.hub: 1, f.lab: 1, org: 1])
        XCTAssertEqual(calls.withLock { $0.sorted() }, allowed.sorted())
        XCTAssertEqual(f.model.lastSync?.failed, 6)
        XCTAssertEqual(f.model.lastSync?.succeeded, 3)
        XCTAssertTrue(f.model.visible.filter { $0.accountID == f.hub }.allSatisfy { $0.synchronizedAt == nil })

        f.vault.cancelReads(for: nil)
        calls.withLock { $0.removeAll() }
        f.model.refresh()
        try await waitUntilIdle(f.model)
        XCTAssertEqual(f.vault.reads, [f.hub: 2, f.lab: 2, org: 2])
        XCTAssertEqual(calls.withLock { $0.sorted() }, f.model.visible.map(\.location).sorted())
        XCTAssertEqual(f.model.lastSync?.failed, 0)
        XCTAssertEqual(f.model.lastSync?.succeeded, 9)
    }

    func testQueuedProjectsRespectCredentialChangesDuringRefresh() async throws {
        for disconnect in [false, true] {
            let calls = OSAllocatedUnfairLock(initialState: 0)
            let gate = DispatchSemaphore(value: 0)
            func release() { for _ in 0..<5 { gate.signal() } }
            defer { release() }
            let f = try await fixture { _, _, auth in
                XCTAssertNotNil(auth)
                let firstFive = calls.withLock { $0 += 1; return $0 <= 5 }
                if firstFive { XCTAssertEqual(gate.wait(timeout: .now() + 15), .success) }
            }
            let store = f.model.accountStore
            let account = try XCTUnwrap(store.account(for: f.hub))
            f.model.refresh()
            for _ in 0..<500 where calls.withLock({ $0 < 5 }) { try await Task.sleep(for: .milliseconds(10)) }
            XCTAssertEqual(calls.withLock { $0 }, 5)
            if disconnect {
                try await store.disconnect(account)
            } else {
                _ = try await store.connect(server: account.server, token: "replacement", replacing: account)
            }
            release()
            try await waitUntilIdle(f.model)
            XCTAssertEqual(f.vault.reads, [f.hub: disconnect ? 1 : 2, f.lab: 1])
            XCTAssertEqual(calls.withLock { $0 }, disconnect ? 6 : 7)
            XCTAssertEqual(f.model.lastSync?.failed, disconnect ? 1 : 0)
        }
    }

    func testTokenReplacementDiscardsAnInFlightKeychainRead() async throws {
        let f = try await fixture { _, _, _ in XCTFail("Unexpected sync") }
        let store = f.model.accountStore
        defer { store.endSync() }
        let account = try XCTUnwrap(store.account(for: f.hub))
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        f.vault.pauseNextRead(until: gate)
        let oldRead = Task { try await store.syncAuthorization(for: f.hub) }
        for _ in 0..<500 where f.vault.reads[f.hub] == nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(f.vault.reads[f.hub], 1)
        _ = try await store.connect(server: account.server, token: "replacement", replacing: account)
        gate.signal()
        do {
            _ = try await oldRead.value
            XCTFail("The replaced credential was still available")
        } catch AccountError.busy {}
        _ = try await store.syncAuthorization(for: f.hub)
        XCTAssertEqual(f.vault.reads[f.hub], 2)
    }
}
