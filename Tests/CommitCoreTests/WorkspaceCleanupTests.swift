@testable import CommitCore
import Foundation
import XCTest

@MainActor
final class WorkspaceCleanupTests: XCTestCase {
    private let files = FileManager.default

    private func makeRoot() throws -> URL {
        let root = files.temporaryDirectory.appending(path: UUID().uuidString)
        try files.createDirectory(at: root, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        return root
    }

    private func mirror(_ project: Project, in cache: URL) throws {
        // Let the app create its own marker, but don't launch Git or access the network.
        try RemoteCache.synchronize(address: project.location, directory: project.repository(in: cache)) { _ in }
    }

    func testCleanMovesOnlySelectedMirrorsAndReportsTrashFailure() async throws {
        let root = try makeRoot()
        let cache = root.appending(path: "Remotes")
        let workspace = Workspace(cache: cache)
        let ok = try Project(remote: "https://example.org/team/core.git", accountID: UUID())
        let failed = try Project(remote: "git@host:other/core.git")
        let unselected = try Project(remote: "git@host:extra/core.git")
        let missing = try Project(remote: "git@host:missing/core.git")
        let absent = await workspace.clean([missing]) { _ in XCTFail("No cache directory yet") }
        XCTAssertTrue(absent.isEmpty)
        for project in [ok, failed, unselected] { try mirror(project, in: cache) }

        let destination = root.appending(path: "mock-trash")
        let failures = await workspace.clean([failed, missing, ok]) { url in
            if url.lastPathComponent == failed.id.uuidString { throw CocoaError(.fileWriteNoPermission) }
            XCTAssertEqual(url.path, ok.repository(in: cache).path)
            try FileManager.default.moveItem(at: url, to: destination)
        }
        XCTAssertEqual(failures, [failed.id])
        XCTAssertTrue(files.fileExists(atPath: destination.appending(path: "commitbar-source").path))
        XCTAssertFalse(files.fileExists(atPath: ok.repository(in: cache).path))
        for project in [failed, unselected] {
            XCTAssertTrue(files.fileExists(atPath: project.repository(in: cache).path))
        }
        let repeated = await workspace.clean([ok]) { _ in XCTFail("Already removed") }
        XCTAssertTrue(repeated.isEmpty)
    }

    func testCleanRejectsUnmarkedMismatchedOrReplacedMirrors() async throws {
        let root = try makeRoot()
        let cache = root.appending(path: "Remotes")
        let workspace = Workspace(cache: cache)
        let items = try (0..<6).map { try Project(remote: "https://example.org/team/project-\($0).git") }
        let dirs = items.map { $0.repository(in: cache) }
        for folder in dirs.prefix(4) { try files.createDirectory(at: folder, withIntermediateDirectories: true) }
        let outside = root.appending(path: "outside")
        try files.createDirectory(at: outside, withIntermediateDirectories: false)
        // Missing marker, mismatched marker, linked marker, checkout, linked folder, broken link.
        try Data(items[0].location.utf8).write(to: dirs[1].appending(path: "commitbar-source"))
        let linkedMarker = outside.appending(path: "source")
        try Data(items[2].location.utf8).write(to: linkedMarker)
        try files.createSymbolicLink(at: dirs[2].appending(path: "commitbar-source"), withDestinationURL: linkedMarker)
        try Data(items[3].location.utf8).write(to: dirs[3].appending(path: "commitbar-source"))
        try files.createDirectory(at: dirs[3].appending(path: ".git"), withIntermediateDirectories: false)
        try Data(items[4].location.utf8).write(to: outside.appending(path: "commitbar-source"))
        try files.createSymbolicLink(at: dirs[4], withDestinationURL: outside)
        try files.createSymbolicLink(at: dirs[5], withDestinationURL: root.appending(path: "missing"))

        let failures = await workspace.clean(items) { _ in XCTFail("Unverified mirror must never reach trash") }
        XCTAssertEqual(failures, Set(items.map(\.id)))
        XCTAssertTrue(files.fileExists(atPath: linkedMarker.path))
    }

    func testCleanRejectsLinkedCacheRootAndLinkedAppDirectory() async throws {
        let root = try makeRoot()
        let actual = root.appending(path: "actual")
        let project = try Project(remote: "https://example.org/team/project.git")
        try mirror(project, in: actual.appending(path: "Remotes"))
        let linked = root.appending(path: "CommitBar")
        try files.createSymbolicLink(at: linked, withDestinationURL: actual)
        let linkedRoot = root.appending(path: "Remotes")
        try files.createSymbolicLink(at: linkedRoot, withDestinationURL: actual.appending(path: "Remotes"))
        for cache in [linked.appending(path: "Remotes"), linkedRoot] {
            let failures = await Workspace(cache: cache).clean([project]) { _ in XCTFail("Linked cache") }
            XCTAssertEqual(failures, [project.id])
        }
    }
}
