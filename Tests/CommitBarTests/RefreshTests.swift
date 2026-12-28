import CommitCore
import Foundation
import os
import XCTest
@testable import CommitBar

@MainActor
final class RefreshTests: XCTestCase {
    private func fixture(_ count: Int, synchronize: @escaping AppModel.Synchronize) throws
        -> (AppModel, Project, [Project]) {
        let suite = "RefreshTest.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let root = FileManager.default.temporaryDirectory.appending(path: suite)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        addTeardownBlock {
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
            try FileManager.default.removeItem(at: root)
        }
        let local = Project(folder: root.appending(path: "checkout"))
        let remotes = try (0..<count).map { try Project(remote: "https://example.invalid/team/p\($0).git") }
        var prefs = Preferences()
        prefs.projects = [local] + remotes
        defaults.set(try JSONEncoder().encode(prefs), forKey: "workspace.v1")
        let model = AppModel(defaults: defaults, cache: root.appending(path: "Remotes"), synchronize: synchronize)
        return (model, local, remotes)
    }

    private func eventually(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async throws {
        for _ in 0..<500 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Timed out waiting for refresh state", file: file, line: line)
        throw CocoaError(.fileReadUnknown)
    }

    func testRefreshFreezesVisibleRemotesRejectsReentryAndContinuesPastFailure() async throws {
        let calls = OSAllocatedUnfairLock(initialState: [String]())
        let (model, local, remotes) = try fixture(9) { address, _, _ in
            calls.withLock { $0.append(address) }
            if address.hasSuffix("/p0.git") { throw CocoaError(.fileReadUnknown) }
        }
        let selected = Array(remotes.dropLast())
        let excluded = try XCTUnwrap(remotes.last)
        model.setScope(Set(([local] + selected).map(\.id)))
        try await eventually { !model.reading }
        let started = Date()
        model.refresh()
        XCTAssertTrue(model.isSyncing)
        model.refresh()
        // Change scope before the main actor yields to any queued work.
        model.setScope([excluded.id])
        model.refresh()
        try await eventually { !model.isSyncing && !model.reading }

        XCTAssertEqual(calls.withLock { $0.sorted() }, selected.map(\.location).sorted())
        XCTAssertEqual(model.visible.map(\.id), [excluded.id])
        let updated = model.prefs.projects.filter { $0.synchronizedAt != nil }
        XCTAssertEqual(Set(updated.map(\.id)), Set(selected.dropFirst().map(\.id)))
        let result = try XCTUnwrap(model.lastSync)
        XCTAssertEqual(result.total, selected.count)
        XCTAssertEqual(result.succeeded, selected.count - 1)
        XCTAssertEqual(result.failed, 1)
        XCTAssertEqual(result.skipped, 0)
        XCTAssertGreaterThanOrEqual(result.finishedAt, started)
        XCTAssertNil(model.batchProgress)
        XCTAssertTrue(model.fetching.isEmpty)
    }

    func testFiveConcurrentSlotsReportProgressAndStopOnlyPendingWork() async throws {
        let calls = OSAllocatedUnfairLock(initialState: [String]())
        let gate = DispatchSemaphore(value: 0)
        let (model, _, remotes) = try fixture(10) { address, _, _ in
            calls.withLock { $0.append(address) }
            XCTAssertEqual(gate.wait(timeout: .now() + 15), .success)
        }
        func releaseAll() { for _ in remotes { gate.signal() } }
        defer { releaseAll() }
        model.refresh()
        try await eventually { calls.withLock { $0.count } >= 5 }
        XCTAssertEqual(calls.withLock { $0.count }, 5)
        let first = model.fetching
        XCTAssertEqual(first.count, 5)
        XCTAssertEqual(model.batchProgress?.total, remotes.count)
        XCTAssertEqual(model.batchProgress?.completed, 0)

        gate.signal()
        try await eventually { model.batchProgress?.completed == 1 && calls.withLock { $0.count } >= 6 }
        let progress = try XCTUnwrap(model.batchProgress)
        XCTAssertEqual(progress.succeeded, 1)
        XCTAssertEqual(progress.failed, 0)
        XCTAssertEqual(progress.skipped, 0)
        XCTAssertEqual(model.fetching.count, 5)
        let started = first.union(model.fetching)
        XCTAssertEqual(started.count, 6)
        model.stopBatch()
        releaseAll()
        try await eventually { !model.isSyncing && !model.reading }

        let expected = remotes.filter { started.contains($0.id) }
        XCTAssertEqual(calls.withLock { $0.sorted() }, expected.map(\.location).sorted())
        let result = try XCTUnwrap(model.lastSync)
        XCTAssertEqual(result.total, remotes.count)
        XCTAssertEqual(result.succeeded, started.count)
        XCTAssertEqual(result.failed, 0)
        XCTAssertEqual(result.skipped, remotes.count - started.count)
        XCTAssertTrue(model.fetching.isEmpty)
        XCTAssertNil(model.batchProgress)
    }

    func testPassiveChecksAndLocalRefreshStayOfflineAndSingleRemoteRefreshIsScoped() async throws {
        let calls = OSAllocatedUnfairLock(initialState: [String]())
        let (model, local, remotes) = try fixture(3) { address, _, _ in calls.withLock { $0.append(address) } }
        model.check()
        try await eventually { !model.reading && !model.isSyncing }
        model.select(local.id)
        try await eventually { !model.reading }
        model.refresh()
        try await eventually { !model.reading && !model.isSyncing }
        model.select(remotes[1].id)
        try await eventually { !model.reading && !model.isSyncing }
        XCTAssertTrue(calls.withLock { $0.isEmpty })
        model.refresh()
        try await eventually { !model.reading && !model.isSyncing }
        XCTAssertEqual(calls.withLock { $0 }, [remotes[1].location])
    }
}
