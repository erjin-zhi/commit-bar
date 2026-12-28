import Darwin
import Foundation

public struct Project: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public let name: String
    public let location: String
    public let isRemote: Bool
    /// Absent for local projects and manually configured remotes, including pre-account workspaces.
    public var accountID: UUID?
    public var source: GitSource
    public var synchronizedAt: Date?
    public var automaticSync = false

    public func needsSync(now: Date, lastAttempt: Date?) -> Bool {
        guard isRemote, automaticSync else { return false }
        let last = max(lastAttempt ?? .distantPast, synchronizedAt ?? .distantPast)
        return now.timeIntervalSince(last) >= 300
    }

    public init(folder: URL) {
        let url = Self.repositoryRoot(for: folder.standardizedFileURL.resolvingSymlinksInPath())
        id = UUID()
        name = url.lastPathComponent
        location = url.path
        isRemote = false
        source = .local
    }

    /// Resolve a picked subfolder before deduplicating projects. A linked worktree
    /// has a .git file, while bare repositories store their metadata at the root.
    private static func repositoryRoot(for folder: URL) -> URL {
        let files = FileManager.default
        guard files.fileExists(atPath: folder.path) else { return folder }
        var candidate = folder
        while candidate.path != "/" {
            if files.fileExists(atPath: candidate.appendingPathComponent(".git").path) ||
                (files.fileExists(atPath: candidate.appendingPathComponent("HEAD").path) &&
                 files.fileExists(atPath: candidate.appendingPathComponent("objects").path) &&
                 files.fileExists(atPath: candidate.appendingPathComponent("refs").path)) {
                return candidate
            }
            candidate.deleteLastPathComponent()
        }
        return folder
    }

    public init(remote: String, accountID: UUID? = nil) throws {
        let address = remote.trimmingCharacters(in: .whitespacesAndNewlines)
        id = UUID()
        name = try RemoteCache.projectName(for: address)
        location = address
        isRemote = true
        self.accountID = accountID
        source = .local
    }

    public func repository(in cache: URL) -> URL {
        isRemote ? cache.appending(path: id.uuidString) : URL(filePath: location, directoryHint: .isDirectory)
    }
}

public enum Span: Int, Sendable, CaseIterable, Codable {
    case week = 7, month = 30, quarter = 90, all = 0

    public var label: String { self == .all ? "全部时间" : "近 \(rawValue) 天" }
}

public struct Preferences: Codable, Sendable, Equatable {
    public var projects: [Project] = []
    public var selection: UUID?
    public var span = Span.week
    public var project: Project? { projects.first { $0.id == selection } }
    public var visible: [Project] { project.map { [$0] } ?? projects }
    public init() {}

    public mutating func add(_ item: Project) {
        if let index = projects.firstIndex(where: { $0.isRemote == item.isRemote && $0.location == item.location }) {
            // Reconnecting must keep the project UUID, its cache, pin and sync settings.
            projects[index].accountID = item.accountID
            selection = projects[index].id
        } else {
            projects.append(item)
            selection = item.id
        }
    }

    public mutating func removeSelection() {
        projects.removeAll { $0.id == selection }
        selection = projects.first?.id
    }
}

public struct Query: Sendable, Equatable {
    public let projects: [Project]
    public let span: Span
    public let branch: String?
    public let email: String?

    public init(projects: [Project], span: Span, branch: String?, email: String?) {
        self.projects = projects
        self.span = span
        self.branch = branch
        self.email = email
    }
}

public struct Report: Sendable {
    public let stats: Statistics
    public let summaries: [ProjectSummary]
    public let origins: [String: String]
    public let authors: [String]
    public let identity: String?
    public let shallow: Bool
    public let errors: [String]
    public let available: Int
    public let branch: String?

    // Deduplicate the timeline, but retain each repository's own branch graph and shallow boundaries.
    init(entries: [(Project, History)], query: Query, errors: [String], now: Date, calendar: Calendar) {
        self.errors = errors
        summaries = ProjectSummary.rows(entries: entries, query: query, now: now, calendar: calendar)
        available = entries.count
        shallow = entries.contains { $0.1.shallow }
        let identities = Set(entries.compactMap { $0.1.email?.lowercased() })
        identity = identities.count == 1 ? identities.first : nil

        let history: History
        var branchHistories: [History] = []
        if entries.count == 1, query.projects.count == 1 {
            history = entries[0].1
            origins = [:]
        } else {
            var byID: [String: Commit] = [:]
            var projectLabels: [String: String] = [:]
            for (project, log) in entries {
                let label = query.projects.label(for: project)
                let refs = log.branches.map { Branch(name: "\(label) / \($0.name)", tip: $0.tip) }
                branchHistories.append(History(commits: log.commits, branches: refs,
                                               email: log.email, shallow: log.shallow,
                                               currentBranch: log.currentBranch.map { "\(label) / \($0)" }))
                for commit in log.commits {
                    if (byID[commit.id]?.parents.count ?? -1) < commit.parents.count {
                        byID[commit.id] = commit
                    }
                    projectLabels[commit.id] = projectLabels[commit.id].map { $0 + "、" + label } ?? label
                }
            }
            origins = projectLabels
            let sorted = byID.values.sorted { $0.date == $1.date ? $0.id < $1.id : $0.date > $1.date }
            history = History(commits: sorted, branches: branchHistories.flatMap(\.branches),
                              email: identity, shallow: shallow)
        }
        authors = Set(history.commits.lazy.map { $0.email.lowercased() }.filter { !$0.isEmpty }).sorted()
        branch = history.branches.contains { $0.name == query.branch } ? query.branch : nil
        stats = Statistics(history: history, branchHistories: branchHistories,
                           days: query.span == .all ? nil : query.span.rawValue,
                           email: query.email, branch: branch, now: now, calendar: calendar)
    }
}

public extension Array where Element == Project {
    func label(for item: Project) -> String {
        let matches = filter { $0.name == item.name }
        guard matches.count > 1, let index = matches.firstIndex(where: { $0.id == item.id }) else { return item.name }
        return "\(item.name) · \(index + 1)"
    }
}

/// All Git and DAG traversal work is isolated from the UI, including the first read.
public actor Workspace {
    private struct Key: Hashable {
        let id: UUID
        let source: GitSource

        init(_ project: Project) {
            id = project.id
            source = project.source
        }
    }
    private struct Log {
        let project: Project
        let signature: String
        let history: History
        var checked: Date
        var used: ContinuousClock.Instant = .now
    }
    private struct CachedReport {
        let query: Query
        let day: Date
        let calendar: Calendar
        let report: Report
    }

    private let cache: URL
    private var logs: [Key: Log] = [:]
    private var reports: [CachedReport] = []

    public init(cache: URL) { self.cache = cache }

    /// Bytes allocated on disk, including hidden Git files. A missing cache is
    /// zero. Omit unreadable caches so the UI can distinguish them from zero.
    public func cacheSizes(for projects: [Project]) throws -> [UUID: Int64] {
        var sizes: [UUID: Int64] = [:]
        for item in projects {
            try Task.checkCancellation()
            do {
                if item.isRemote, let folder = try verifiedCache(for: item) {
                    sizes[item.id] = try Self.diskUsage(of: folder)
                } else {
                    sizes[item.id] = 0
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                continue
            }
        }
        return sizes
    }

    private static func diskUsage(of folder: URL) throws -> Int64 {
        var bytes: Int64 = 0
        var links: Set<ino_t> = []
        var pending = [folder]
        while let url = pending.popLast() {
            try Task.checkCancellation()
            var info = stat()
            // Like du, count the link itself and never walk its target.
            guard url.withUnsafeFileSystemRepresentation({ lstat($0, &info) }) == 0 else {
                throw CocoaError(.fileReadUnknown)
            }
            if info.st_mode & S_IFMT == S_IFDIR {
                pending += try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)
            } else if info.st_nlink > 1, !links.insert(info.st_ino).inserted {
                continue
            }
            bytes += info.st_blocks * 512
        }
        return bytes
    }

    /// Discard all in-memory sources for each successful project. Only a verified
    /// CommitBar mirror can be moved to the Trash. The caller owns the project list.
    public func clean(
        _ projects: [Project],
        trash: @Sendable (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }
    ) -> Set<UUID> {
        var failed: Set<UUID> = []
        for project in projects where project.isRemote {
            do {
                if let folder = try verifiedCache(for: project) { try trash(folder) }
            } catch {
                failed.insert(project.id)
            }
        }
        let cleared = Set(projects.map(\.id)).subtracting(failed)
        logs = logs.filter { !cleared.contains($0.key.id) }
        reports.removeAll { report in report.query.projects.contains { cleared.contains($0.id) } }
        return failed
    }

    private func verifiedCache(for project: Project) throws -> URL? {
        // Unlike fileExists, this distinguishes a missing path from a dangling
        // symlink or an inaccessible directory. Only absence counts as success.
        func attributes(_ url: URL) throws -> [FileAttributeKey: Any]? {
            do { return try FileManager.default.attributesOfItem(atPath: url.path) }
            catch CocoaError.fileNoSuchFile, CocoaError.fileReadNoSuchFile { return nil }
        }

        let folder = project.repository(in: cache)
        for directory in [cache.deletingLastPathComponent(), cache, folder] {
            guard let info = try attributes(directory) else { return nil }
            guard info[.type] as? FileAttributeType == .typeDirectory else { throw CocoaError(.fileReadUnknown) }
        }
        // RemoteCache writes this marker before installing the bare clone.
        let marker = folder.appending(path: "commitbar-source")
        let identity = Data(project.location.utf8)
        guard try attributes(folder.appending(path: ".git")) == nil,
              let info = try attributes(marker),
              info[.type] as? FileAttributeType == .typeRegular,
              info[.size] as? Int == identity.count,
              try Data(contentsOf: marker) == identity else { throw CocoaError(.fileReadCorruptFile) }
        return folder
    }

    public func report(for query: Query, force: Bool = false, now: Date = .now, calendar: Calendar = .current) throws -> Report {
        try Task.checkCancellation()
        let day = calendar.startOfDay(for: now)
        defer { trimLogs(keeping: query.projects) }
        var entries: [(Project, History)] = []
        var errors: [String] = []
        for project in query.projects {
            try Task.checkCancellation()
            let folder = project.repository(in: cache)
            let key = Key(project)
            guard FileManager.default.fileExists(atPath: folder.path) else {
                invalidate(key)
                errors.append(project.isRemote
                              ? "\(project.name) 尚无快照，请选中项目后点同步。"
                              : "\(project.name) · 无法访问项目目录，请检查路径和读取权限。")
                continue
            }
            do {
                let history = try history(of: project, at: folder, force: force, now: now)
                entries.append((project, history))
            } catch {
                invalidate(key)
                errors.append("\(project.name) · \(error.localizedDescription)")
            }
        }
        try Task.checkCancellation()
        if errors.isEmpty, let index = reports.firstIndex(where: {
            $0.query == query && $0.day == day && $0.calendar == calendar
        }) {
            let cached = reports.remove(at: index)
            reports.append(cached)
            return cached.report
        }
        let report = Report(entries: entries, query: query, errors: errors, now: now, calendar: calendar)
        try Task.checkCancellation()
        if errors.isEmpty {
            reports.append(CachedReport(query: query, day: day, calendar: calendar, report: report))
            if reports.count > 6 { reports.removeFirst() }
        }
        return report
    }

    private func history(of project: Project, at folder: URL, force: Bool, now: Date) throws -> History {
        let key = Key(project)
        // Fast switches don't launch Git. Hits update LRU order without extending the check deadline.
        let previous = logs[key].flatMap { !force && $0.project == project ? $0 : nil }
        if let previous, (0..<8).contains(now.timeIntervalSince(previous.checked)) {
            logs[key]?.used = .now
            return previous.history
        }
        if let fresh = try GitReader.read(at: folder, source: project.source, ifChangedFrom: previous?.signature) {
            invalidate(key)
            logs[key] = Log(project: project, signature: fresh.signature, history: fresh.history, checked: now)
            return fresh.history
        }
        // GitReader returns nil only when the previous signature still matches.
        guard var unchanged = previous else { throw CocoaError(.fileReadUnknown) }
        unchanged.checked = now
        unchanged.used = .now
        logs[key] = unchanged
        return unchanged.history
    }

    // A single project can appear in multiple time ranges, filters and aggregate reports.
    private func invalidate(_ key: Key) {
        logs.removeValue(forKey: key)
        reports.removeAll { item in item.query.projects.contains { Key($0) == key } }
    }

    private func trimLogs(keeping projects: [Project]) {
        // Keep the nine keyboard targets warm, with room for source switches.
        let excess = logs.count - max(12, projects.count)
        guard excess > 0 else { return }
        let active = Set(projects.map(Key.init))
        let inactive = logs.filter { !active.contains($0.key) }.sorted { $0.value.used < $1.value.used }
        for (key, _) in inactive.prefix(excess) { invalidate(key) }
    }
}
