import Foundation

public enum Forge: String, Codable, Sendable, CaseIterable {
    case github, gitlab
}

public struct ForgeServer: Codable, Hashable, Sendable {
    public let forge: Forge
    public let baseURL: URL

    public init(forge: Forge, address: String = "") throws {
        var root = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if root.isEmpty { root = forge == .github ? "https://github.com" : "https://gitlab.com" }
        if root.hasSuffix("/") { root.removeLast() }
        // Keep URLSession's interpretation identical to the address handed to system Git.
        guard root.hasPrefix("https://"),
              var parts = URLComponents(string: root, encodingInvalidCharacters: false),
              let host = parts.host, !host.isEmpty,
              (try? RemoteCache.projectName(for: root + "/probe")) != nil else {
            throw ForgeError.address
        }
        parts.host = host.lowercased()
        if parts.port == 443 { parts.port = nil }
        guard let url = parts.url, forge == .gitlab || url.absoluteString == "https://github.com" else {
            throw ForgeError.address
        }
        self.forge = forge
        baseURL = url
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(forge: values.decode(Forge.self, forKey: .forge),
                      address: values.decode(URL.self, forKey: .baseURL).absoluteString)
    }

    public func allowsClone(_ address: String) -> Bool {
        let prefix = baseURL.absoluteString + "/"
        guard address.hasPrefix(prefix), address.hasSuffix(".git"),
              (try? RemoteCache.projectName(for: address)) != nil else { return false }
        let components = address.dropFirst(prefix.count).split(separator: "/")
        return forge == .github ? components.count == 2 : components.count >= 2
    }
}

public struct ForgeUser: Codable, Equatable, Sendable {
    public let id: Int64
    public let username: String

    public init(id: Int64, username: String) {
        self.id = id
        self.username = username
    }
}

public struct ForgeRepository: Identifiable, Equatable, Sendable {
    public let id: Int64
    public let path: String
    public let cloneURL: String
    public let isPrivate: Bool
    public let archived: Bool
    public var canImport: Bool { !cloneURL.isEmpty }

    public init(id: Int64, path: String, cloneURL: String, isPrivate: Bool, archived: Bool) {
        self.id = id
        self.path = path
        self.cloneURL = cloneURL
        self.isPrivate = isPrivate
        self.archived = archived
    }
}

public struct ForgeClient: Sendable {
    typealias Load = @Sendable (URLRequest) async throws -> (Data, URLResponse)
    private let server: ForgeServer
    private let token: String
    private let load: Load

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 30
        return URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
    }()

    public init(server: ForgeServer, token: String) throws {
        try self.init(server: server, token: token) { try await Self.session.data(for: $0) }
    }

    init(server: ForgeServer, token: String, load: @escaping Load) throws {
        guard !token.isEmpty, token.utf8.allSatisfy({ (33...126).contains($0) }) else { throw ForgeError.token }
        self.server = server
        self.token = token
        self.load = load
    }

    public func user() async throws -> ForgeUser {
        struct User: Decodable {
            let id: Int64
            let login: String?
            let username: String?
        }
        let (user, _) = try await get("user", as: User.self)
        guard let name = server.forge == .github ? user.login : user.username,
              !name.isEmpty, user.id > 0 else { throw ForgeError.response }
        return ForgeUser(id: user.id, username: name)
    }

    public func repositories() async throws -> [ForgeRepository] {
        struct Repository: Decodable {
            let id: Int64
            let fullName: String?
            let pathWithNamespace: String?
            let `private`: Bool?
            let visibility: String?
            let archived: Bool
        }
        var result: [ForgeRepository] = []
        var seen: Set<Int64> = []
        let github = server.forge == .github
        var page = 1
        var keyset = !github
        var after: Int64?
        while true {
            var query = [URLQueryItem(name: "per_page", value: "100")]
            if github {
                query.append(.init(name: "affiliation", value: "owner,collaborator,organization_member"))
            } else {
                query += [.init(name: "membership", value: "true"), .init(name: "order_by", value: "id"),
                          .init(name: "sort", value: "asc")]
                // Keyset pagination avoids the GitLab 50,000-project offset limit.
                if keyset { query.append(.init(name: "pagination", value: "keyset")) }
                if let after { query.append(.init(name: "id_after", value: String(after))) }
            }
            if !keyset { query.append(.init(name: "page", value: String(page))) }
            let rows: [Repository], response: HTTPURLResponse
            do {
                (rows, response) = try await get(github ? "user/repos" : "projects", query: query, as: [Repository].self)
            } catch ForgeError.status(let code) where keyset && after == nil && (code == 400 || code == 422) {
                // Older self-hosted GitLab releases can reject keyset pagination.
                keyset = false
                continue
            }
            let count = result.count
            for row in rows where seen.insert(row.id).inserted {
                guard let path = github ? row.fullName : row.pathWithNamespace, row.id > 0 else {
                    throw ForgeError.response
                }
                // Never use a server-provided clone host or protocol for token authentication.
                let address = server.baseURL.absoluteString + "/" + path + ".git"
                result.append(ForgeRepository(id: row.id, path: path,
                                              cloneURL: server.allowsClone(address) ? address : "",
                                              isPrivate: github ? row.private ?? true : row.visibility != "public",
                                              archived: row.archived))
            }

            // Only use the presence of a next page. Do not follow Link URLs with our token.
            let link = response.value(forHTTPHeaderField: "Link") ?? ""
            let next = response.value(forHTTPHeaderField: "X-Next-Page")
            let hasNext = link.contains("rel=\"next\"") || link.contains("rel=next") || (next.flatMap(Int.init) ?? 0) > 0
            if !hasNext && (!link.isEmpty || next != nil || rows.count < 100) { return result }
            guard result.count > count, let last = rows.last else { throw ForgeError.pagination }
            page += 1
            if keyset && link.contains("id_after=") {
                after = last.id
            } else {
                // Use numbered pages on GitHub, older GitLab, or proxies that strip Link.
                keyset = false
                after = nil
            }
        }
    }

    private func get<T: Decodable>(_ path: String, query: [URLQueryItem] = [], as: T.Type) async throws -> (T, HTTPURLResponse) {
        try Task.checkCancellation()
        let api = server.forge == .github ? "https://api.github.com" : server.baseURL.absoluteString + "/api/v4"
        guard let url = URL(string: api + "/" + path) else { throw ForgeError.address }
        var request = URLRequest(url: query.isEmpty ? url : url.appending(queryItems: query))
        request.setValue("CommitBar", forHTTPHeaderField: "User-Agent")
        if server.forge == .github {
            request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        } else {
            request.setValue(token, forHTTPHeaderField: "PRIVATE-TOKEN")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
        }

        let data: Data, response: URLResponse
        do { (data, response) = try await load(request) }
        catch {
            try Task.checkCancellation()
            throw ForgeError.network
        }
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse, http.url == request.url else { throw ForgeError.response }
        switch http.statusCode {
        case 200: break
        case 300...399: throw ForgeError.redirect
        case 401: throw ForgeError.token
        case 403 where http.value(forHTTPHeaderField: "X-RateLimit-Remaining") == "0", 429: throw ForgeError.limit
        case 403: throw ForgeError.permission
        case 404: throw ForgeError.address
        default: throw ForgeError.status(http.statusCode)
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let value = try? decoder.decode(T.self, from: data) else { throw ForgeError.response }
        return (value, http)
    }
}

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

private enum ForgeError: LocalizedError {
    case address, token, network, redirect, permission, limit, status(Int), response, pagination

    var errorDescription: String? {
        switch self {
        case .address: "请检查服务地址，例如 https://git.example.com，可包含端口和子路径。"
        case .token: "访问令牌无效或已过期，请检查后重试。"
        case .network: "无法连接服务器，请检查网络、服务地址和 HTTPS 证书。"
        case .redirect: "服务器要求跳转，请直接填写最终的 HTTPS 服务地址。"
        case .permission: "没有访问权限，请检查令牌的读取权限和组织授权。"
        case .limit: "请求次数已达上限，请稍后再试。"
        case .status(let code): "服务器暂时无法处理请求（HTTP \(code)）。"
        case .response: "无法识别服务器返回的数据，请检查服务地址和权限。"
        case .pagination: "服务器重复返回了同一页项目，请稍后重试。"
        }
    }
}
