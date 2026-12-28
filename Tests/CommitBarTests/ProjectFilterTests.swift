import CommitCore
import Foundation
import XCTest
@testable import CommitBar

@MainActor
final class ProjectFilterTests: XCTestCase {
    func testSourceUsesExactHostAcrossGitTransportsAndKeepsTrackingLocal() throws {
        var local = Project(folder: URL(filePath: "/fixture/github.com/work"))
        local.source = .tracking
        let github = try ["https://github.com/a/demo.git", "ssh://git@github.com/a/cli.git", "git@github.com:a/web.git"]
            .map { try Project(remote: $0) }
        let gitlab = try ["https://gitlab.com/b/demo.git", "ssh://git@gitlab.com/b/cli.git", "git@gitlab.com:b/web.git"]
            .map { try Project(remote: $0) }
        let other = try ["https://github.com.example.org/a/demo.git", "git@notgitlab.com:b/demo.git"]
            .map { try Project(remote: $0) }
        let remote = github + gitlab + other
        let projects = [local] + remote
        var filter = ProjectFilter()
        XCTAssertEqual(filter.items(in: projects), projects)
        filter.source = .local
        XCTAssertEqual(filter.items(in: projects), [local])
        filter.source = .remote
        XCTAssertEqual(filter.items(in: projects), remote)
        filter.source = .github
        XCTAssertEqual(filter.items(in: projects), github)
        filter.source = .gitlab
        XCTAssertEqual(filter.items(in: projects), gitlab)
        filter.source = .other
        XCTAssertEqual(filter.items(in: projects), other)
    }

    func testSelfHostedGitLabMatchesManualURLsOnlyWithinInstance() throws {
        let server = try ForgeServer(forge: .gitlab, address: "https://code.example.org:8443/lab")
        let account = Account(id: UUID(), server: server, user: ForgeUser(id: 1, username: "demo"), label: "")
        let imported = try Project(remote: "https://code.example.org:8443/lab/team/app.git", accountID: account.id)
        let manual = try Project(remote: "https://code.example.org:8443/lab/team/docs/web.git")
        let outside = try ["https://code.example.org/lab/team/app.git",
                           "https://code.example.org:8443/lab2/team/app.git",
                           "https://code.example.org.example.com:8443/lab/team/app.git"].map { try Project(remote: $0) }
        let projects = [imported, manual] + outside
        var filter = ProjectFilter()
        filter.source = .gitlab
        XCTAssertEqual(filter.items(in: projects, accounts: [account]), [imported, manual])
        XCTAssertEqual(filter.items(in: projects), [imported], "The imported project keeps its platform after sign-out")
        filter.source = .other
        XCTAssertEqual(filter.items(in: projects, accounts: [account]), outside)
    }

    func testReconnectingExistingProjectPreservesItsOriginalOrderAcrossLaunches() throws {
        let first = try Project(remote: "https://github.com/demo/first.git")
        let last = try Project(remote: "https://github.com/demo/last.git")
        var prefs = Preferences()
        prefs.add(first)
        prefs.add(last)
        prefs.add(try Project(remote: first.location, accountID: UUID()))
        let restored = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(prefs))
        let filter = ProjectFilter(source: .github, order: .newest)
        XCTAssertEqual(filter.items(in: restored.projects).map(\.id), [last.id, first.id])
    }

    func testSearchIntersectsSourceAndMatchesNameOrPathIgnoringCase() throws {
        let hub = try Project(remote: "git@github.com:mobile/atlas.git")
        let lab = try Project(remote: "git@gitlab.com:mobile/atlas.git")
        let other = try Project(remote: "https://github.com/tools/web.git")
        var filter = ProjectFilter()
        filter.source = .github
        for term in ["  MOBILE/  ", "AtLaS"] {
            filter.search = term
            XCTAssertEqual(filter.items(in: [hub, lab, other]), [hub])
        }
    }

    func testOrderUsesAdditionSequenceNaturalNamesAndExactAllocatedBytes() throws {
        var ten = try Project(remote: "git@host:team/demo10.git")
        let one = try Project(remote: "git@host:team/demo1.git")
        var two = try Project(remote: "git@host:team/demo2.git")
        let three = try Project(remote: "git@host:team/demo3.git")
        ten.synchronizedAt = Date(timeIntervalSince1970: 200)
        two.synchronizedAt = Date(timeIntervalSince1970: 100)
        let projects = [ten, one, two, three]
        let sizes: [UUID: Int64] = [ten.id: 0, two.id: 5_000_000_000, three.id: 5_000_000_001]
        func ordered(_ order: ProjectFilter.Order) -> [Project] {
            var filter = ProjectFilter()
            filter.order = order
            return filter.items(in: projects, pinned: [two.id], sizes: sizes)
        }
        XCTAssertEqual(ordered(.oldest), projects)
        XCTAssertEqual(ordered(.newest), Array(projects.reversed()))
        XCTAssertEqual(ordered(.pinned).first, two)
        XCTAssertEqual(ordered(.name), [one, two, three, ten])
        XCTAssertEqual(ordered(.size), [three, two, ten, one])
    }
}
