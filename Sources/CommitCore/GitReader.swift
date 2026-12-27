import Darwin
import Foundation

/// Both sources are local reads. Tracking refs reflect the last fetch by the user.
public enum GitReader {
    private struct Snapshot {
        var branches: [Branch]
        var currentBranch: String?
        var email: String?
        var shallow: Bool
        var signature: String
    }

    public static func signature(at directory: URL, source: GitSource) throws -> String {
        try snapshot(at: directory, source: source).signature
    }

    public static func read(at directory: URL, source: GitSource) throws -> History {
        try read(at: directory, refs: snapshot(at: directory, source: source))
    }

    /// A cache entry and its signature must describe the very same set of tips.
    static func read(at directory: URL, source: GitSource, ifChangedFrom previous: String?) throws
        -> (signature: String, history: History)? {
        let refs = try snapshot(at: directory, source: source, requireRoot: true)
        guard refs.signature != previous else { return nil }
        return (refs.signature, try read(at: directory, refs: refs))
    }

    private static func read(at directory: URL, refs: Snapshot) throws -> History {
        var commits: [Commit] = []
        if !refs.branches.isEmpty {
            // Walk the captured tips together. Git deduplicates their shared ancestry.
            let tips = Set(refs.branches.map(\.tip)).sorted().joined(separator: "\n") + "\n"
            let log = try git(at: directory, [
                "log", "--no-show-signature", "--no-color", "--no-decorate", "--no-notes",
                "--no-patch", "--no-ext-diff", "--encoding=UTF-8", "-z",
                "--format=%H%x00%P%x00%ct%x00%an%x00%ae%x00%s", "--stdin", "--"
            ], input: Data(tips.utf8))
            commits = try parse(log)
        }
        return History(commits: commits, branches: refs.branches, email: refs.email, shallow: refs.shallow,
                       currentBranch: refs.currentBranch)
    }

    private static func snapshot(at directory: URL, source: GitSource, requireRoot: Bool = false) throws -> Snapshot {
        // --revs-only omits an unborn HEAD, unlike --verify which fails on a new repository.
        let head = source == .local ? ["--revs-only", "HEAD", "--symbolic-full-name", "HEAD"] : []
        let rootCheck = requireRoot ? ["--show-prefix"] : []
        let state = try git(at: directory, ["rev-parse"] + rootCheck + ["--is-shallow-repository"] + head,
                            failure: .invalidRepository)
        // If a saved nested checkout disappears, never silently read its parent repository.
        guard !requireRoot || state.first == 10 else { throw Failure.invalidRepository }
        let lines = String(decoding: state, as: UTF8.self).split(separator: "\n")
        let shallow = lines.first == "true"
        let scope = source == .local ? "refs/heads/" : "refs/remotes/"
        let refs = try git(at: directory, [
            "for-each-ref", "--sort=refname", "--format=%(objectname)%09%(refname:strip=2)%09%(symref)", scope
        ])
        let text = String(decoding: refs, as: UTF8.self)
        var branches: [Branch] = []
        for line in text.split(separator: "\n") {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard fields.count == 3 else { throw Failure.invalidLog }
            if source == .tracking && !fields[2].isEmpty { continue }
            branches.append(Branch(name: String(fields[1]), tip: String(fields[0])))
        }
        var currentBranch: String?
        if lines.count == 3 && lines[2] == "HEAD" {
            let detached = Branch(name: "HEAD (游离)", tip: String(lines[1]))
            branches.append(detached)
            currentBranch = detached.name
        } else if lines.count == 3 && lines[2].hasPrefix(scope) {
            currentBranch = String(lines[2].dropFirst(scope.count))
        }
        let identity = try git(at: directory, ["config", "--get", "--default", "", "user.email"])
        let email = String(decoding: identity, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        var signature = scope + "\0" + lines.joined(separator: "\n") + "\0" + text + "\0" + email
        if shallow {
            // Deepening a shallow repository can change history without moving a tip.
            let path = try git(at: directory, ["rev-parse", "--git-path", "shallow"])
            let file = String(decoding: path, as: UTF8.self).trimmingCharacters(in: .newlines)
            let url = URL(fileURLWithPath: file, relativeTo: directory.appendingPathComponent("", isDirectory: true))
            if let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate {
                signature += "\0\(modified.timeIntervalSince1970)"
            }
        }
        return Snapshot(branches: branches, currentBranch: currentBranch, email: email.isEmpty ? nil : email,
                        shallow: shallow, signature: signature)
    }

    private static func parse(_ log: Data) throws -> [Commit] {
        // NUL is not part of a Git identity or subject. Keep empty fields, including root parents.
        var rest = log[...]
        func field() throws -> String {
            guard let end = rest.firstIndex(of: 0) else { throw Failure.invalidLog }
            let value = String(decoding: rest[..<end], as: UTF8.self)
            rest = rest[(end + 1)...]
            return value
        }
        var result: [Commit] = []
        while !rest.isEmpty {
            let id = try field()
            let parents = try field().split(separator: " ").map(String.init)
            guard let timestamp = try TimeInterval(field()), timestamp.isFinite else { throw Failure.invalidLog }
            result.append(try Commit(id: id, parents: parents, date: Date(timeIntervalSince1970: timestamp),
                                     author: field(), email: field(), title: field()))
        }
        // A parent can be timestamped later than a child, even in Git's default log order.
        result.sort { $0.date > $1.date }
        return result
    }

    private static func git(at directory: URL, _ arguments: [String], input: Data? = nil,
                            failure: Failure = .readFailed) throws -> Data {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["--no-pager", "--no-replace-objects", "-c", "core.fsmonitor=false",
                             "-c", "core.hooksPath=/dev/null", "-C", directory.path] + arguments
        // Ignore inherited repository overrides. Even missing partial-clone objects must not
        // cause a network request or a credential prompt while refreshing the menu bar.
        var env = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("GIT_") }
        env["GIT_ALLOW_PROTOCOL"] = ""
        env["GIT_NO_LAZY_FETCH"] = "1"
        env["GIT_TERMINAL_PROMPT"] = "0"
        env["GIT_OPTIONAL_LOCKS"] = "0"
        process.environment = env
        let output = Pipe()
        let revisions = input.map { _ in Pipe() }
        process.standardInput = revisions ?? FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { throw Failure.missingGit }
        let timeout = DispatchWorkItem { [weak process] in
            if let process, process.isRunning { process.terminate() }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 60, execute: timeout)
        defer { timeout.cancel() }
        do {
            if let writer = revisions?.fileHandleForWriting, let input {
                // --stdin avoids the argument length limit on repositories with many branches.
                _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)
                try writer.write(contentsOf: input)
                try writer.close()
            }
            let data = try output.fileHandleForReading.readToEnd() ?? Data()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { throw failure }
            return data
        } catch {
            if process.isRunning { process.terminate() }
            throw failure
        }
    }

    private enum Failure: LocalizedError {
        case missingGit, invalidRepository, readFailed, invalidLog

        var errorDescription: String? {
            switch self {
            case .missingGit: "无法启动 Git，请检查是否已安装 Xcode 命令行工具。"
            case .invalidRepository: "无法访问 Git 仓库，请检查目录和读取权限。"
            case .readFailed: "读取 Git 历史失败或超时，请检查本地仓库是否完整。"
            case .invalidLog: "无法解析 Git 记录，请检查仓库后重试。"
            }
        }
    }
}
