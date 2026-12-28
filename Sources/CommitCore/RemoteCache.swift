import Darwin
import Foundation

/// Only the Git child process for a validated project may use this credential.
public struct GitAuthorization: Sendable {
    private let server: ForgeServer
    private let header: String

    public init(server: ForgeServer, username: String, token: String) throws {
        guard !username.isEmpty, !username.contains(":"), !token.isEmpty,
              [username, token].allSatisfy({ $0.utf8.allSatisfy { (33...126).contains($0) } }) else {
            throw RemoteCache.Failure.invalidCredential
        }
        self.server = server
        header = "Authorization: Basic " + Data("\(username):\(token)".utf8).base64EncodedString()
    }

    fileprivate func environment(for address: String) throws -> [String: String] {
        guard server.allowsClone(address) else { throw RemoteCache.Failure.wrongServer }
        // Keep the header out of argv, clone URLs and on-disk Git config. Ignore
        // user URL rewrites, .netrc, credential helpers and inherited Git tracing.
        return [
            "PATH": "/usr/bin:/bin", "HOME": "/dev/null",
            "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1",
            "GIT_ALLOW_PROTOCOL": "https", "GIT_TERMINAL_PROMPT": "0", "GIT_ASKPASS": "/usr/bin/false",
            "GIT_CONFIG_COUNT": "3",
            "GIT_CONFIG_KEY_0": "credential.helper", "GIT_CONFIG_VALUE_0": "",
            "GIT_CONFIG_KEY_1": "http.\(address).followRedirects", "GIT_CONFIG_VALUE_1": "false",
            "GIT_CONFIG_KEY_2": "http.\(address).extraHeader", "GIT_CONFIG_VALUE_2": header
        ]
    }
}

/// A remote is mirrored into a dedicated bare repository. Never fetch into a user's checkout.
public enum RemoteCache {
    fileprivate enum Failure: LocalizedError {
        case invalidAddress, wrongCache, unavailable, timeout, fetch
        case invalidCredential, wrongServer, tokenFetch

        var errorDescription: String? {
            switch self {
            case .invalidCredential:
                "账号名或 Token 格式无效，请重新登录。"
            case .wrongServer:
                "仓库地址与登录的服务不匹配，已停止同步。"
            case .tokenFetch:
                "同步失败，请检查网络、Token 有效期和仓库读取权限。"
            case .invalidAddress:
                "请填写 HTTPS 或 SSH 仓库地址，例如 git@github.com:owner/repo.git。请去掉密码、令牌和查询参数。"
            case .wrongCache:
                "缓存目录与当前项目不匹配。请移除该项目后重新添加。"
            case .unavailable:
                "无法启动 Git，请先安装 Xcode 命令行工具。"
            case .timeout:
                "远程同步超过 2 分钟，请检查网络后重试。"
            case .fetch:
                "同步失败，请检查地址、网络和 Git 权限。使用 SSH 时，请先在终端确认主机并配置好密钥。"
            }
        }
    }

    public static func projectName(for address: String) throws -> String {
        // Match the original bytes passed to Git. Decoding or normalizing a URL first
        // could inadvertently admit a different transport, credentials or options.
        let host = #"(?:[A-Za-z0-9_][A-Za-z0-9_.-]*|\[[a-fA-F0-9:]+\])"#
        let sshHost = #"(?:[A-Za-z0-9_][A-Za-z0-9_.-]*@)?"# + host
        let prefix = #"(?:https://\#(host)(?::[0-9]{1,5})?/|ssh://\#(sshHost)(?::[0-9]{1,5})?/|\#(sshHost):)"#
        guard let match = address.range(of: #"\A"# + prefix, options: .regularExpression) else {
            throw Failure.invalidAddress
        }

        let endpoint = address[match]
        if endpoint.hasSuffix(":") {
            guard !["file:", "http:", "https:", "ext:", "ssh:"].contains(endpoint.lowercased()) else {
                throw Failure.invalidAddress
            }
        } else if let port = URLComponents(string: String(endpoint))?.port, !(1...65535).contains(port) {
            throw Failure.invalidAddress
        }
        var path = address[match.upperBound...]
        if endpoint.hasSuffix(":"), endpoint.contains("@"), path.hasPrefix("/") { path = path.dropFirst() }
        if path.hasSuffix("/") { path = path.dropLast() }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.allSatisfy({
            $0 != "." && $0 != ".." &&
                $0.range(of: #"\A[\p{L}\p{N}._~+-]+\z"#, options: .regularExpression) != nil
        }), let last = parts.last else {
            throw Failure.invalidAddress
        }
        let name = last.hasSuffix(".git") ? last.dropLast(4) : last
        guard !name.isEmpty, name != ".", name != ".." else { throw Failure.invalidAddress }
        return String(name)
    }

    public static func update(address: String, directory: URL, authorization: GitAuthorization? = nil) throws {
        try synchronize(address: address, directory: directory, authorization: authorization) { process in
            try runGit(process, failure: authorization == nil ? .fetch : .tokenFetch)
        }
    }

    static func synchronize(address: String, directory: URL, authorization: GitAuthorization? = nil,
                            run: (Process) throws -> Void) throws {
        _ = try projectName(for: address)
        let environment = try authorization?.environment(for: address) ?? systemEnvironment()
        func git(_ arguments: [String]) throws {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            process.currentDirectoryURL = URL(fileURLWithPath: "/", isDirectory: true)
            process.arguments = ["-c", "core.hooksPath=/dev/null", "-c", "credential.interactive=false"] + arguments
            process.environment = environment
            try run(process)
        }

        let files = FileManager.default
        let marker = "commitbar-source"
        let identity = Data(address.utf8)

        if files.fileExists(atPath: directory.path) {
            let source = directory.appendingPathComponent(marker)
            guard try directory.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false,
                  (try? Data(contentsOf: source)) == identity else { throw Failure.wrongCache }

            // Git uses the first URL of a remote, so a command-line override of
            // origin.url alone cannot pin a token fetch to the verified address.
            let remote = authorization == nil ? "origin" : "commitbar-\(UUID())"
            try git(["--git-dir=\(directory.path)", "-c", "remote.\(remote).url=\(address)",
                     "-c", "remote.\(remote).promisor=true", "-c", "remote.\(remote).partialclonefilter=tree:0",
                     "fetch", "--atomic", "--prune", "--no-tags", "--no-write-fetch-head",
                     "--no-recurse-submodules", remote, "+refs/heads/*:refs/heads/*"])
        } else {
            // Install a fully initialized cache in one rename. An interrupted clone
            // cannot be mistaken for an existing project on the next refresh.
            let parent = directory.deletingLastPathComponent()
            try files.createDirectory(at: parent, withIntermediateDirectories: true,
                                      attributes: [.posixPermissions: 0o700])
            let staging = parent.appendingPathComponent(".clone-\(UUID().uuidString)")
            try files.createDirectory(at: staging, withIntermediateDirectories: false,
                                      attributes: [.posixPermissions: 0o700])
            defer { try? files.removeItem(at: staging) }
            try git(["clone", "--bare", "--origin", "origin", "--template=", "--no-tags", "--filter=tree:0",
                     "--", address, staging.path])
            try identity.write(to: staging.appendingPathComponent(marker), options: .withoutOverwriting)
            try files.moveItem(at: staging, to: directory)
        }
    }

    private static func systemEnvironment() -> [String: String] {
        var environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("GIT_") }
        environment["GIT_ALLOW_PROTOCOL"] = "https:ssh"
        environment["GIT_TERMINAL_PROMPT"] = "0"
        environment["GIT_ASKPASS"] = "/usr/bin/false"
        environment["SSH_ASKPASS_REQUIRE"] = "never"
        environment["GIT_SSH_COMMAND"] = "/usr/bin/ssh -o BatchMode=yes -o StrictHostKeyChecking=yes -o ConnectTimeout=15"
        return environment
    }

    private static func runGit(_ process: Process, failure: Failure) throws {
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        // Do not surface server output, which can include credentials or private paths.
        process.standardError = FileHandle.nullDevice

        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }
        do { try process.run() } catch { throw Failure.unavailable }
        if done.wait(timeout: .now() + 120) == .timedOut {
            // Signal children such as ssh too, but only if this Git owns its group.
            func stop(_ signal: Int32) {
                guard process.isRunning else { return }
                let pid = process.processIdentifier
                if pid > 1 { kill(getpgid(pid) == pid ? -pid : pid, signal) }
            }
            stop(SIGTERM)
            if done.wait(timeout: .now() + 2) == .timedOut { stop(SIGKILL) }
            throw Failure.timeout
        }
        guard process.terminationStatus == 0 else { throw failure }
    }
}
