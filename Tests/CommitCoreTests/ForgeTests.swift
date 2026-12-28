import Foundation
import XCTest
@testable import CommitCore

private func reply(_ request: URLRequest, _ json: String, status: Int = 200,
                   headers: [String: String] = [:]) throws -> (Data, URLResponse) {
    let url = try XCTUnwrap(request.url)
    let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers))
    return (Data(json.utf8), response)
}

private func query(_ request: URLRequest, _ name: String) -> String? {
    guard let url = request.url else { return nil }
    return URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == name }?.value
}

@MainActor
final class ForgeTests: XCTestCase {
    func testServerScopeAndPersistence() throws {
        let server = try ForgeServer(forge: .gitlab, address: " https://Git.Example.org:8443/scm/ ")
        let base = "https://git.example.org:8443/scm"
        XCTAssertEqual(server.baseURL.absoluteString, base)
        XCTAssertEqual(try JSONDecoder().decode(ForgeServer.self, from: JSONEncoder().encode(server)), server)
        XCTAssertEqual(try ForgeServer(forge: .gitlab, address: "https://gitlab.com:443/"),
                       try ForgeServer(forge: .gitlab))
        XCTAssertTrue(server.allowsClone(base + "/team/子项目/repo.git"))
        for url in ["https://git.example.org/scm/o/r.git", "https://git.example.org:8443/other/o/r.git",
                    base + "-2/o/r.git", base + "/o.git", base + "/../r.git", base + "/o/%2Fother.git",
                    base + "/o/p.git?token=a", base + "/o/p.git#f", base + "/o/p.git\n",
                    "https://git.example.org:8443@elsewhere.example/scm/o/r.git"] {
            XCTAssertFalse(server.allowsClone(url), url)
        }
        let github = try ForgeServer(forge: .github)
        XCTAssertTrue(github.allowsClone("https://github.com/owner/project.git"))
        XCTAssertFalse(github.allowsClone("https://github.com/owner/sub/project.git"))
        XCTAssertFalse(github.allowsClone("https://github.com.elsewhere.example/o/p.git"))
        XCTAssertThrowsError(try ForgeServer(forge: .github, address: "https://git.example.org"))
        for url in ["http://host", "file:///path", "https://", "https://host:0", "https://host:65536",
                    "https://host/path#x", "https://host?param=x", "https://host/../relative",
                    "https://host/%2e%2e", "https://user:secret@host", "https://host//scm"] {
            XCTAssertThrowsError(try ForgeServer(forge: .gitlab, address: url), url)
        }
        let unsafe = #"{"forge":"gitlab","baseURL":"http://git.example.org"}"#
        XCTAssertThrowsError(try JSONDecoder().decode(ForgeServer.self, from: Data(unsafe.utf8)))
    }

    func testGitHubUserAndAllAffiliationsWithOverlappingShortPages() async throws {
        let client = try ForgeClient(server: ForgeServer(forge: .github), token: "test-token") { request in
            XCTAssertEqual(request.url?.host, "api.github.com")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-token")
            XCTAssertNil(request.value(forHTTPHeaderField: "PRIVATE-TOKEN"))
            XCTAssertFalse(try XCTUnwrap(request.url).absoluteString.contains("test-token"))
            if request.url?.path == "/user" { return try reply(request, #"{"id":42,"login":"alex"}"#) }
            XCTAssertEqual(request.url?.path, "/user/repos")
            XCTAssertEqual(query(request, "per_page"), "100")
            XCTAssertEqual(query(request, "affiliation"), "owner,collaborator,organization_member")
            let first = #"{"id":1,"full_name":"alex/a","private":true,"archived":false}"#
            if query(request, "page") == "1" {
                return try reply(request, "[\(first)]", headers: ["Link": #"<https://elsewhere.example/>; rel="next""#])
            }
            XCTAssertEqual(query(request, "page"), "2")
            let second = #"{"id":2,"full_name":"org/b","private":false,"archived":true,"clone_url":"https://elsewhere.example/x"}"#
            return try reply(request, "[\(first),\(second)]", headers: ["Link": #"<https://api.github.com/>; rel="prev""#])
        }
        let user = try await client.user()
        XCTAssertEqual(user, ForgeUser(id: 42, username: "alex"))
        let projects = try await client.repositories()
        XCTAssertEqual(projects.map(\.path), ["alex/a", "org/b"])
        XCTAssertEqual(projects.map(\.isPrivate), [true, false])
        XCTAssertTrue(projects[1].archived)
        XCTAssertEqual(projects[1].cloneURL, "https://github.com/org/b.git")
    }

    func testSelfHostedGitLabUsesTrustedBaseWithKeysetAndNestedGroups() async throws {
        let server = try ForgeServer(forge: .gitlab, address: "https://git.example.org:9443/gitlab/")
        let client = try ForgeClient(server: server, token: "sample") { request in
            XCTAssertEqual(request.url?.host, "git.example.org")
            XCTAssertEqual(request.url?.port, 9443)
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
            XCTAssertEqual(request.value(forHTTPHeaderField: "PRIVATE-TOKEN"), "sample")
            if request.url?.path == "/gitlab/api/v4/user" { return try reply(request, #"{"id":7,"username":"name"}"#) }
            XCTAssertEqual(request.url?.path, "/gitlab/api/v4/projects")
            XCTAssertEqual(query(request, "membership"), "true")
            XCTAssertEqual(query(request, "pagination"), "keyset")
            if query(request, "id_after") == nil {
                let json = #"[{"id":12,"path_with_namespace":"group/子组/demo","visibility":"internal","archived":false,"http_url_to_repo":"http://untrusted/group/demo.git"}]"#
                return try reply(request, json, headers: ["Link": #"<http://bad.example?id_after=12>; rel="next""#])
            }
            XCTAssertEqual(query(request, "id_after"), "12")
            return try reply(request, #"[{"id":19,"path_with_namespace":"g/../r","visibility":"public","archived":true}]"#)
        }
        let user = try await client.user()
        XCTAssertEqual(user, ForgeUser(id: 7, username: "name"))
        let projects = try await client.repositories()
        XCTAssertEqual(projects.map(\.id), [12, 19])
        XCTAssertEqual(projects[0].cloneURL, "https://git.example.org:9443/gitlab/group/子组/demo.git")
        XCTAssertTrue(projects[0].isPrivate)
        XCTAssertFalse(projects[1].canImport)
    }

    func testOlderGitLabRetriesWithOffsetAndReadsXNextPage() async throws {
        let client = try ForgeClient(server: ForgeServer(forge: .gitlab), token: "sample") { request in
            XCTAssertEqual(request.url?.host, "gitlab.com")
            XCTAssertEqual(request.url?.path, "/api/v4/projects")
            if query(request, "pagination") != nil { return try reply(request, "unsupported", status: 400) }
            if query(request, "page") == "1" {
                return try reply(request, #"[{"id":17,"path_with_namespace":"a/p","visibility":"private","archived":false}]"#,
                                 headers: ["X-Next-Page": "2"])
            }
            XCTAssertEqual(query(request, "page"), "2")
            return try reply(request, #"[{"id":23,"path_with_namespace":"a/r","visibility":"public","archived":false}]"#)
        }
        let projects = try await client.repositories()
        XCTAssertEqual(projects.map(\.id), [17, 23])
    }

    func testGitHubFullPageWithoutHeadersAndRepeatedPageProtection() async throws {
        let rows = (1...100).map { #"{"id":\#($0),"full_name":"o/r\#($0)","private":false,"archived":false}"# }
        let page = "[" + rows.joined(separator: ",") + "]"
        let server = try ForgeServer(forge: .github)
        let client = try ForgeClient(server: server, token: "sample") { request in
            if query(request, "page") == "1" { return try reply(request, page) }
            return try reply(request, #"[{"id":101,"full_name":"o/last","private":false,"archived":false}]"#)
        }
        let projects = try await client.repositories()
        XCTAssertEqual(projects.count, 101)
        let repeated = try ForgeClient(server: server, token: "sample") { request in
            try reply(request, page)
        }
        do {
            _ = try await repeated.repositories()
            XCTFail("Expected duplicate page error")
        } catch { XCTAssertTrue(error.localizedDescription.contains("重复")) }
    }

    func testFailedNextPageCannotLookLikeACompleteList() async throws {
        let client = try ForgeClient(server: ForgeServer(forge: .gitlab), token: "sample") { request in
            if query(request, "id_after") == nil {
                let project = #"[{"id":13,"path_with_namespace":"a/b","visibility":"public","archived":false}]"#
                return try reply(request, project, headers: ["Link": #"</api/v4/projects?id_after=13>; rel="next""#])
            }
            return try reply(request, "access denied", status: 403)
        }
        do {
            _ = try await client.repositories()
            XCTFail("Expected a permission error")
        } catch { XCTAssertTrue(error.localizedDescription.contains("权限")) }
    }

    func testRejectsBadTokensAndNeverExposesProviderErrors() async throws {
        let server = try ForgeServer(forge: .github)
        for token in ["", "  ", "a b", "a\r\nX-Header: test", "key\u{0}x"] {
            XCTAssertThrowsError(try ForgeClient(server: server, token: token))
        }
        for status in [200, 302, 401, 403, 404, 429, 500] {
            let client = try ForgeClient(server: server, token: "sample-secret") { request in
                try reply(request, "sample-secret", status: status, headers: ["Location": "https://elsewhere.example/"])
            }
            do {
                _ = try await client.user()
                XCTFail("Invalid response should be rejected")
            } catch {
                XCTAssertFalse(error.localizedDescription.contains("sample-secret"))
                if status == 302 { XCTAssertTrue(error.localizedDescription.contains("跳转")) }
            }
        }
    }

    func testCancellationStopsPagination() async throws {
        let client = try ForgeClient(server: ForgeServer(forge: .github), token: "sample") { request in
            withUnsafeCurrentTask { $0?.cancel() }
            return try reply(request, "[]")
        }
        let task = Task { try await client.repositories() }
        do {
            _ = try await task.value
            XCTFail("Cancellation should propagate")
        } catch is CancellationError {}
    }
}
