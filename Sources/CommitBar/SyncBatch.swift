import CommitCore
import Foundation

struct SyncSummary {
    let succeeded: Int
    let failed: Int
    let skipped: Int
    let finishedAt: Date
    var total: Int { succeeded + failed + skipped }
}

/// The queue is a snapshot of the user's selection when they clicked refresh.
/// Its state is owned by AppModel on the main actor. Only Git and Keychain work
/// run in the background.
struct SyncBatch {
    let total: Int
    let isRefresh: Bool
    private var pending: ArraySlice<Project>
    private(set) var active: Set<UUID> = []
    private(set) var succeeded = 0
    private(set) var failed = 0
    private(set) var skipped = 0
    private(set) var stopping = false
    private(set) var firstFailure: String?

    init(_ items: [Project], isRefresh: Bool) {
        self.isRefresh = isRefresh
        total = items.count
        pending = items[...]
    }

    var completed: Int { succeeded + failed + skipped }
    var canStop: Bool { !pending.isEmpty }

    mutating func takeNext() -> Project? {
        // Preserve sequential initial imports. Only manual refresh fans out.
        guard active.count < (isRefresh ? 5 : 1), let item = pending.popFirst() else { return nil }
        active.insert(item.id)
        return item
    }

    mutating func finish(_ item: Project, error: String?) {
        active.remove(item.id)
        if let error {
            failed += 1
            if firstFailure == nil { firstFailure = "\(item.name) · \(error)" }
        } else {
            succeeded += 1
        }
    }

    mutating func skip(_ ids: Set<UUID>) {
        let before = pending.count
        pending.removeAll { ids.contains($0.id) }
        skipped += before - pending.count
    }

    mutating func stop() {
        guard canStop else { return }
        stopping = true
        skipped += pending.count
        pending.removeAll()
    }
}
