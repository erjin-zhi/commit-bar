import CommitCore
import Darwin
import Foundation
import XCTest

@MainActor
final class CacheSizeTests: XCTestCase {
    private let files = FileManager.default

    private func makeRoot() throws -> URL {
        let root = files.temporaryDirectory.appending(path: UUID().uuidString)
        try files.createDirectory(at: root, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        return root
    }

    private func mirror(_ project: Project, in cache: URL) throws -> URL {
        let folder = project.repository(in: cache)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(project.location.utf8).write(to: folder.appending(path: "commitbar-source"))
        return folder
    }

    // Use a fixed list of expected entries, independent of the production traversal.
    private func allocated(_ urls: URL...) throws -> Int64 {
        try urls.reduce(Int64(0)) { total, url in
            var info = stat()
            guard lstat(url.path, &info) == 0 else { throw CocoaError(.fileReadUnknown) }
            return total + Int64(info.st_blocks) * 512
        }
    }

    func testAllocatedBytesIncludeDirectoriesAndHiddenFilesAndResetAfterCleanup() async throws {
        let root = try makeRoot()
        let cache = root.appending(path: "Remotes")
        let workspace = Workspace(cache: cache)
        let first = try Project(remote: "https://example.org/team/demo.git", accountID: UUID())
        let second = try Project(remote: "git@host:team/demo.git")
        let a = try mirror(first, in: cache)
        let b = try mirror(second, in: cache)
        let objects = a.appending(path: "objects")
        let hidden = objects.appending(path: ".packs")
        let pack = hidden.appending(path: "sample.pack")
        let index = a.appending(path: ".index")
        try files.createDirectory(at: hidden, withIntermediateDirectories: true)
        try Data(repeating: 0x41, count: 17_471).write(to: pack)
        try Data(repeating: 0x42, count: 5_239).write(to: index)
        let firstBytes = try allocated(a, a.appending(path: "commitbar-source"), objects, hidden, pack, index)
        let secondBytes = try allocated(b, b.appending(path: "commitbar-source"))
        let before = try await workspace.cacheSizes(for: [first, second])
        XCTAssertEqual(before, [first.id: firstBytes, second.id: secondBytes])
        XCTAssertEqual(before.values.reduce(0, +), firstBytes + secondBytes)

        let bin = root.appending(path: "mock-trash")
        let failures = await workspace.clean([first]) { url in
            try FileManager.default.moveItem(at: url, to: bin)
        }
        XCTAssertTrue(failures.isEmpty)
        let after = try await workspace.cacheSizes(for: [first, second])
        XCTAssertEqual(after, [first.id: 0, second.id: secondBytes])
    }

    func testCountsHardLinksOnceAndDoesNotFollowSymlinksOutsideMirror() async throws {
        let root = try makeRoot()
        let cache = root.appending(path: "Remotes")
        let project = try Project(remote: "https://example.org/team/demo.git")
        let folder = try mirror(project, in: cache)
        let objects = folder.appending(path: "objects")
        try files.createDirectory(at: objects, withIntermediateDirectories: false)
        let blob = objects.appending(path: "blob")
        try Data(repeating: 0x57, count: 35_433).write(to: blob)
        try files.linkItem(at: blob, to: folder.appending(path: "same-blob"))
        let outside = root.appending(path: "outside")
        try files.createDirectory(at: outside, withIntermediateDirectories: false)
        let externalFile = outside.appending(path: "large")
        try Data(repeating: 0x64, count: 234_567).write(to: externalFile)
        let directoryLink = folder.appending(path: "linked-directory")
        let fileLink = objects.appending(path: "linked-file")
        try files.createSymbolicLink(at: directoryLink, withDestinationURL: outside)
        try files.createSymbolicLink(at: fileLink, withDestinationURL: externalFile)
        let expected = try allocated(folder, folder.appending(path: "commitbar-source"), objects, blob,
                                     directoryLink, fileLink)
        let sizes = try await Workspace(cache: cache).cacheSizes(for: [project])
        XCTAssertEqual(sizes, [project.id: expected])
    }

    func testMissingCacheAndLocalCheckoutCountAsZeroButUnverifiedCachesAreOmitted() async throws {
        let root = try makeRoot()
        let cache = root.appending(path: "Remotes")
        let workspace = Workspace(cache: cache)
        let source = root.appending(path: "checkout")
        try files.createDirectory(at: source.appending(path: ".git"), withIntermediateDirectories: true)
        try Data(repeating: 0x5a, count: 43_211).write(to: source.appending(path: "code.swift"))
        let local = Project(folder: source)
        let missing = try Project(remote: "git@host:team/missing.git")
        let initial = try await workspace.cacheSizes(for: [local, missing])
        XCTAssertEqual(initial, [local.id: 0, missing.id: 0])

        let unmarked = try Project(remote: "git@host:team/unmarked.git")
        let wrong = try Project(remote: "git@host:team/wrong.git")
        let linked = try Project(remote: "git@host:team/linked.git")
        try files.createDirectory(at: unmarked.repository(in: cache), withIntermediateDirectories: true)
        let mismatch = try mirror(wrong, in: cache)
        try Data(missing.location.utf8).write(to: mismatch.appending(path: "commitbar-source"))
        let outside = try mirror(linked, in: root.appending(path: "elsewhere"))
        try files.createSymbolicLink(at: linked.repository(in: cache), withDestinationURL: outside)
        let result = try await workspace.cacheSizes(for: [unmarked, local, wrong, missing, linked])
        XCTAssertEqual(result, [local.id: 0, missing.id: 0])
    }
}
