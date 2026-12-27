import Darwin
import Foundation

/// A remote is mirrored into a dedicated bare repository. Never fetch into a user's checkout.
public enum RemoteCache {
    private enum Failure: LocalizedError {
        case invalidAddress, wrongCache, unavailable, timeout, fetch

        var errorDescription: String? {
            switch self {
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

    public static func update(address: String, directory: URL) throws {
        try synchronize(address: address, directory: directory, run: runGit)
    }

    static func synchronize(address: String, directory: URL, run: ([String]) throws -> Void) throws {
        _ = try projectName(for: address)
        let files = FileManager.default
        let marker = "commitbar-source"
        let identity = Data(address.utf8)

        if files.fileExists(atPath: directory.path) {
            let source = directory.appendingPathComponent(marker)
            guard try directory.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false,
                  (try? Data(contentsOf: source)) == identity else { throw Failure.wrongCache }

            // Older caches may use a different clone.defaultRemoteName. Supply a
            // temporary promisor remote without persisting another alias on fetch.
            try run(["--git-dir=\(directory.path)", "-c", "remote.origin.url=\(address)",
                     "-c", "remote.origin.promisor=true", "-c", "remote.origin.partialclonefilter=tree:0",
                     "fetch", "--atomic", "--prune", "--no-tags", "--no-write-fetch-head",
                     "--no-recurse-submodules", "origin", "+refs/heads/*:refs/heads/*"])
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
            try run(["clone", "--bare", "--origin", "origin", "--template=", "--no-tags", "--filter=tree:0",
                     "--", address, staging.path])
            try identity.write(to: staging.appendingPathComponent(marker), options: .withoutOverwriting)
            try files.moveItem(at: staging, to: directory)
        }
    }

    private static func runGit(_ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.currentDirectoryURL = URL(fileURLWithPath: "/", isDirectory: true)
        process.arguments = ["-c", "core.hooksPath=/dev/null", "-c", "credential.interactive=false"] + arguments
        var environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("GIT_") }
        environment["GIT_ALLOW_PROTOCOL"] = "https:ssh"
        environment["GIT_TERMINAL_PROMPT"] = "0"
        environment["GIT_ASKPASS"] = "/usr/bin/false"
        environment["SSH_ASKPASS_REQUIRE"] = "never"
        environment["GIT_SSH_COMMAND"] = "/usr/bin/ssh -o BatchMode=yes -o StrictHostKeyChecking=yes -o ConnectTimeout=15"
        process.environment = environment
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
        guard process.terminationStatus == 0 else { throw Failure.fetch }
    }
}
