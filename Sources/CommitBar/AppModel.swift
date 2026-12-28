import AppKit
import CommitCore
import Observation

enum SectionTab: String, CaseIterable, Identifiable {
    case compare = "对比", overview = "概览", daily = "每日", branches = "分支", log = "记录"
    var id: String { rawValue }
}

enum Slice: Equatable {
    case day(Date)
    case hour(Int)

    @MainActor var label: String {
        switch self {
        case let .day(date): Stamp.recordDay(date)
        case let .hour(hour): Stamp.hourRange(hour)
        }
    }
}

@MainActor
enum Stamp {
    static let time = formatter("HH:mm")
    static let day = formatter("yyyy 年 M 月 d 日")
    static let short = formatter("M/d")
    static let dateTime = formatter("M/d HH:mm")
    static let full = formatter("yyyy-MM-dd HH:mm:ss")
    private static let monthDay = formatter("M 月 d 日")
    private static let yearDateTime = formatter("yyyy/M/d HH:mm")

    static func recordDay(_ date: Date, now: Date = .now) -> String {
        let format = day.calendar.isDate(date, equalTo: now, toGranularity: .year) ? monthDay : day
        return format.string(from: date)
    }

    static func recordTime(_ date: Date, now: Date = .now) -> String {
        let format = dateTime.calendar.isDate(date, equalTo: now, toGranularity: .year) ? dateTime : yearDateTime
        return format.string(from: date)
    }

    static func formatter(_ template: String) -> DateFormatter {
        let result = DateFormatter()
        result.locale = Locale(identifier: "zh_CN")
        result.dateFormat = template
        return result
    }
    nonisolated static func hourRange(_ hour: Int) -> String {
        String(format: "%02d:00–%02d:00", hour, hour + 1)
    }
}

enum CleanupAction: String {
    case remove = "移除项目"
    case clearCache = "清除缓存"
}

struct CleanupRequest {
    let projects: [Project]
    let action: CleanupAction
    var failed = false
}

@MainActor @Observable
final class AppModel {
    private(set) var palette: Palette
    private(set) var glyph: MenuGlyph
    @ObservationIgnored var updateGlyph: (MenuGlyph) -> Void = { _ in }

    func setPalette(_ value: Palette) {
        palette = value
        defaults.set(value.rawValue, forKey: "ui.palette")
    }

    func setGlyph(_ value: MenuGlyph) {
        glyph = value
        defaults.set(value.rawValue, forKey: "ui.glyph")
        updateGlyph(value)
    }

    private(set) var prefs: Preferences
    private(set) var pinned: Set<UUID>
    private(set) var subset: Set<UUID>
    private(set) var ranking: Ranking
    var search = ""
    var ordered: [Project] {
        let items = prefs.projects
        return items.filter { pinned.contains($0.id) } + items.filter { !pinned.contains($0.id) }
    }
    var compared: [Project] {
        subset.isEmpty ? prefs.projects : prefs.projects.filter { subset.contains($0.id) }
    }
    var visible: [Project] { project.map { [$0] } ?? compared }
    var comparing: Bool { tab == .compare && project == nil }

    private(set) var email: String?
    private(set) var branch: String?
    private(set) var report: Report?
    private(set) var pendingStats: Statistics?
    private(set) var updated: Date?
    private(set) var batchProgress: SyncBatch?
    private(set) var lastSync: SyncSummary?
    var isSyncing: Bool { batchProgress != nil }
    var fetching: Set<UUID> { batchProgress?.active ?? [] }
    private static let credentialQueue = DispatchQueue(label: "my.commit-bar.credentials", qos: .userInitiated)
    let accountStore: AccountStore
    typealias Synchronize = @Sendable (String, URL, GitAuthorization?) throws -> Void
    private let synchronize: Synchronize
    private(set) var reading = false
    var tab = SectionTab.overview
    var slice: Slice?
    var choosingScope = false
    var adding = false
    var draft = ""
    var inputError: String?
    var warning: String?
    var managing = false
    var accountPage: AccountPage?
    private(set) var cleanupRequest: CleanupRequest?
    private(set) var cleaning = false
    private let trash: @Sendable (URL) throws -> Void

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let key = "workspace.v1"
    @ObservationIgnored private let workspace: Workspace
    @ObservationIgnored private let cache: URL
    @ObservationIgnored private var lastAttempt: [UUID: Date] = [:]
    @ObservationIgnored private var readTask: Task<Void, Never>?
    @ObservationIgnored var chooseFolders: () -> Void = {}
    @ObservationIgnored var updateBadge: (Int?, String) -> Void = { _, _ in }

    init(defaults: UserDefaults = .standard, accountStore: AccountStore? = nil,
         cache: URL = URL.applicationSupportDirectory.appending(path: "CommitBar/Remotes"),
         trash: @escaping @Sendable (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) },
         synchronize: @escaping Synchronize = RemoteCache.update) {
        self.accountStore = accountStore ?? AccountStore(defaults: defaults)
        self.synchronize = synchronize
        self.trash = trash
        self.defaults = defaults
        palette = defaults.string(forKey: "ui.palette").flatMap(Palette.init) ?? .blue
        glyph = defaults.string(forKey: "ui.glyph").flatMap(MenuGlyph.init) ?? .branch
        self.cache = cache
        workspace = Workspace(cache: cache)
        let stored = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Preferences.self, from: $0) } ?? Preferences()
        prefs = stored
        let valid = Set(stored.projects.map(\.id))
        func restore(_ key: String) -> Set<UUID> {
            let ids = defaults.stringArray(forKey: key) ?? []
            return Set(ids.compactMap(UUID.init(uuidString:))).intersection(valid)
        }
        pinned = restore("ui.pinned")
        subset = restore("ui.subset")
        ranking = defaults.string(forKey: "ui.ranking").flatMap(Ranking.init(rawValue:)) ?? .today
        if stored.project == nil && !stored.projects.isEmpty { tab = .compare }
    }

    var project: Project? { prefs.project }
    var title: String {
        guard let project else {
            if prefs.projects.isEmpty { return "提交簿" }
            return subset.isEmpty ? "全部项目" : "已选 \(compared.count) 个仓库"
        }
        return prefs.projects.label(for: project)
    }

    func select(_ id: UUID?) {
        guard id == nil || prefs.projects.contains(where: { $0.id == id }) else { return }
        prefs.selection = id
        lastSync = nil
        choosingScope = false
        adding = false
        accountPage = nil
        managing = false
        warning = nil
        branch = nil
        if id == nil {
            search = ""
            tab = .compare
        } else if tab == .compare {
            tab = .overview
        }
        reload()
    }

    func selectTab(_ next: SectionTab) {
        if next == .compare, project != nil || branch != nil {
            select(nil)
        } else {
            tab = next
        }
    }

    func togglePin(_ id: UUID) {
        if !pinned.insert(id).inserted { pinned.remove(id) }
        defaults.set(pinned.map(\.uuidString), forKey: "ui.pinned")
    }

    func changeRanking(_ sort: Ranking) {
        ranking = sort
        defaults.set(sort.rawValue, forKey: "ui.ranking")
    }

    func setScope(_ ids: Set<UUID>) {
        lastSync = nil
        let valid = Set(prefs.projects.map(\.id))
        let selected = ids.intersection(valid)
        subset = selected == valid ? [] : selected
        defaults.set(subset.map(\.uuidString), forKey: "ui.subset")
        search = ""
        branch = nil
        reload()
    }

    func compareAll() {
        subset.removeAll()
        defaults.removeObject(forKey: "ui.subset")
        search = ""
        select(nil)
    }

    @discardableResult
    func shortcut(_ digit: Int) -> Bool {
        guard !adding, !managing, cleanupRequest == nil, !choosingScope, !prefs.projects.isEmpty, (0...9).contains(digit) else { return false }
        if digit == 0 { select(nil); return true }
        let items = ordered
        guard digit <= items.count else { return false }
        select(items[digit - 1].id)
        return true
    }

    func addFolders(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let fromComparison = !adding && !prefs.projects.isEmpty
        let choices = urls.map(Project.init(folder:))
        for item in choices { prefs.add(item) }
        email = nil
        if urls.count > 1 || (fromComparison && prefs.projects.count > 1) { compareAll() }
        else { select(prefs.selection) }
    }

    func addRemote() {
        guard !cleaning, !isSyncing else { return }
        do {
            let item = try Project(remote: draft)
            prefs.add(item)
            email = nil
            draft = ""
            inputError = nil
            select(prefs.selection)
            syncRemote()
        } catch {
            inputError = error.localizedDescription
        }
    }

    var canGoBack: Bool {
        managing || accountPage != nil || (adding && !prefs.projects.isEmpty)
    }

    func back() {
        guard !cleaning else { return }
        if case .disconnect = accountPage, accountStore.saving { return }
        if cleanupRequest != nil {
            cleanupRequest = nil
        } else if managing {
            managing = false
        } else if let page = accountPage {
            switch page {
            case .login(_, let account?), .disconnect(let account):
                accountPage = .projects(account, nil)
            default:
                accountPage = nil
            }
        } else {
            adding = false
        }
    }

    func requestCleanup(_ ids: Set<UUID>, action: CleanupAction, in displayed: [Project]? = nil) {
        guard cleanupRequest == nil, !cleaning else { return }
        // Keep the confirmation in the same order and scope as the management list.
        let targets = (displayed ?? prefs.projects).filter { ids.contains($0.id) && (action == .remove || $0.isRemote) }
        guard !targets.isEmpty else { return }
        cleanupRequest = CleanupRequest(projects: targets, action: action)
    }

    func cacheSizes(for projects: [Project]) async throws -> [UUID: Int64] {
        try await workspace.cacheSizes(for: projects)
    }

    func confirmCleanup() async {
        guard let request = cleanupRequest, !cleaning else { return }
        let failed = await cleanProjects(Set(request.projects.map(\.id)), action: request.action)
        let remaining = request.projects.filter { failed.contains($0.id) }
        cleanupRequest = remaining.isEmpty ? nil : CleanupRequest(projects: remaining, action: request.action, failed: true)
    }

    /// A sync in progress owns its folder until it finishes. Skip queued targets
    /// too, otherwise the current batch could immediately recreate a cleared cache.
    func cleanProjects(_ ids: Set<UUID>, action: CleanupAction) async -> Set<UUID> {
        guard !cleaning else { return ids }
        let targets = prefs.projects.filter { ids.contains($0.id) && (action == .remove || $0.isRemote) }
        let busy = fetching.intersection(ids)
        let idle = targets.filter { !busy.contains($0.id) }
        guard !idle.isEmpty else { return busy }
        cleaning = true
        readTask?.cancel()
        reading = false
        batchProgress?.skip(Set(idle.map(\.id)))
        let failures = await workspace.clean(idle, trash: trash).union(busy)
        let completed = Set(idle.map(\.id)).subtracting(failures)
        if !completed.isEmpty {
            let affected = visible.contains { completed.contains($0.id) }
            var next = prefs
            switch action {
            case .remove:
                next.projects.removeAll { completed.contains($0.id) }
                if let selected = next.selection, completed.contains(selected) {
                    next.selection = nil
                    tab = .compare
                }
                pinned.subtract(completed)
                subset.subtract(completed)
                if subset.count == next.projects.count { subset = [] }
                defaults.set(pinned.map(\.uuidString), forKey: "ui.pinned")
                defaults.set(subset.map(\.uuidString), forKey: "ui.subset")
                if next.projects.isEmpty {
                    managing = false
                    adding = false
                    choosingScope = false
                }
            case .clearCache:
                for i in next.projects.indices where completed.contains(next.projects[i].id) {
                    next.projects[i].synchronizedAt = nil
                    next.projects[i].automaticSync = false
                }
            }
            prefs = next
            for id in completed { lastAttempt[id] = nil }
            if affected {
                branch = nil
                email = nil
                slice = nil
                search = ""
                warning = nil
                report = nil
                pendingStats = nil
                updated = nil
                updateBadge(nil, title)
            }
            save()
        }
        cleaning = false
        check()
        return failures
    }

    func setSource(_ source: GitSource) {
        guard let index = prefs.projects.firstIndex(where: { $0.id == prefs.selection }) else { return }
        prefs.projects[index].source = source
        select(prefs.selection)
    }

    func setSpan(_ span: Span) {
        prefs.span = span
        reload()
    }

    func setEmail(_ value: String?) {
        email = value
        reload()
    }

    func setBranch(_ value: String?) {
        let inRecords = tab == .log
        if inRecords && branch == value { return }
        branch = value
        if !inRecords { tab = .overview }
        reload(keepingSlice: inRecords)
    }

    func show(_ filter: Slice? = nil) {
        slice = filter
        tab = .log
    }

    private func save() {
        if let data = try? JSONEncoder().encode(prefs) { defaults.set(data, forKey: key) }
    }

    private func reload(keepingSlice: Bool = false) {
        save()
        if !keepingSlice { slice = nil }
        pendingStats = prefs.projects.isEmpty ? nil : (report?.stats ?? pendingStats)
        report = nil
        updated = nil
        if prefs.projects.isEmpty { updateBadge(nil, title) }
        readTask?.cancel()
        reading = false
        check()
    }

    func refresh() {
        guard !isSyncing, !cleaning else { return }
        let remotes = visible.filter(\.isRemote)
        if remotes.isEmpty {
            check(force: true)
        } else {
            syncRemotes(remotes, isRefresh: true)
        }
    }

    func check(force: Bool = false, allowAutoSync: Bool = true) {
        guard !prefs.projects.isEmpty, !reading, !cleaning else { return }
        if allowAutoSync, let item = project, item.needsSync(now: .now, lastAttempt: lastAttempt[item.id]) {
            syncRemote()
        }
        let query = Query(projects: visible, span: prefs.span, branch: branch, email: email)
        reading = true
        readTask = Task {
            do {
                let result = try await workspace.report(for: query, force: force)
                guard !Task.isCancelled else { return }
                report = result
                branch = result.branch
                updated = .now
                let complete = result.errors.isEmpty
                let scope = [title, branch, email].compactMap { $0 }.joined(separator: " · ")
                updateBadge(complete ? result.stats.today : nil, scope)
            } catch {
                guard !Task.isCancelled else { return }
                warning = error.localizedDescription
            }
            pendingStats = nil
            reading = false
        }
    }

    func toggleAutoSync() {
        guard let index = prefs.projects.firstIndex(where: { $0.id == prefs.selection && $0.isRemote }) else { return }
        prefs.projects[index].automaticSync.toggle()
        save()
        check()
    }

    func importRepositories(_ repositories: [ForgeRepository], from account: Account) throws {
        guard !isSyncing, !cleaning else { throw AccountError.busy }
        guard accountStore.accounts.contains(account) else { throw AccountError.disconnected }
        var seen: Set<String> = []
        let items = try repositories.filter { seen.insert($0.cloneURL).inserted }.map {
            guard account.server.allowsClone($0.cloneURL) else { throw AccountError.invalidProject }
            return try Project(remote: $0.cloneURL, accountID: account.id)
        }
        guard !items.isEmpty else { return }

        var next = prefs
        for item in items { next.add(item) }
        prefs = next
        email = nil
        // Mark the queue busy before selecting. Selection can trigger automatic sync.
        syncRemotes(next.projects.filter { $0.isRemote && seen.contains($0.location) })
        if items.count == 1 { select(next.selection) }
        else { compareAll() }
    }

    func stopBatch() {
        batchProgress?.stop()
    }

    func dismissSyncSummary() {
        lastSync = nil
    }

    private func syncRemote() {
        guard let item = project, item.isRemote else { return }
        syncRemotes([item])
    }

    private func syncRemotes(_ items: [Project], isRefresh: Bool = false) {
        guard !items.isEmpty, !isSyncing, !cleaning else { return }
        warning = nil
        lastSync = nil
        batchProgress = SyncBatch(items, isRefresh: isRefresh)
        startPendingSyncs()
    }

    private func startPendingSyncs() {
        // Claim each slot before dispatching so a concurrent cleanup cannot take its folder.
        while let item = batchProgress?.takeNext() {
            lastAttempt[item.id] = .now
            let folder = item.repository(in: cache)
            let account = item.accountID.flatMap(accountStore.account(for:))
            let credentials = Self.credentialQueue
            // Process waits synchronously. Keep it off Swift's cooperative thread pool
            // and serialize Keychain access so account prompts don't overlap.
            DispatchQueue.global(qos: .userInitiated).async { [vault = accountStore.vault, synchronize] in
                let failure: String?
                do {
                    if item.accountID != nil && account == nil { throw AccountError.disconnected }
                    let auth = try account.map { account in
                        try credentials.sync { try account.authorization(in: vault) }
                    }
                    try synchronize(item.location, folder, auth)
                    failure = nil
                } catch {
                    failure = error.localizedDescription
                }
                Task { @MainActor in self.finishSync(item, error: failure) }
            }
        }
    }

    private func finishSync(_ item: Project, error: String?) {
        batchProgress?.finish(item, error: error)
        if error == nil, let i = prefs.projects.firstIndex(where: { $0.id == item.id }) {
            prefs.projects[i].synchronizedAt = .now
            save()
        }
        startPendingSyncs()
        guard let batch = batchProgress, batch.active.isEmpty else { return }
        batchProgress = nil
        if batch.isRefresh || batch.total > 1 {
            lastSync = SyncSummary(succeeded: batch.succeeded, failed: batch.failed,
                                   skipped: batch.skipped, finishedAt: .now)
        }
        if let failure = batch.firstFailure, batch.total > 1 || visible.contains(where: { $0.id == item.id }) {
            warning = batch.failed == 1 ? failure : "\(batch.failed) 个项目同步失败。\(failure)"
        }

        // Recompute once for the current view, including local changes and any
        // previously cached snapshots retained after a failed manual refresh.
        if batch.isRefresh || batch.succeeded > 0 {
            readTask?.cancel()
            reading = false
            check(force: batch.isRefresh, allowAutoSync: false)
        }
    }
}
