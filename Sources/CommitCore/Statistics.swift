import Foundation

public struct DayCount: Sendable, Identifiable, Equatable {
    public let date: Date
    public let count: Int
    public var id: Date { date }

    public init(date: Date, count: Int) {
        self.date = date
        self.count = count
    }
}

public struct BranchCount: Sendable, Identifiable, Equatable {
    public let name: String
    public let count: Int
    public var id: String { name }

    public init(name: String, count: Int) {
        self.name = name
        self.count = count
    }
}

public struct Statistics: Sendable {
    public let records: [Commit]
    public let daily: [DayCount]
    /// First Monday of the past 26 calendar weeks through today, regardless of the chart span.
    public let wall: [DayCount]
    private let earlierWallRecords: [Date: [Commit]]
    public let hours: [Int]
    public let branches: [BranchCount]
    private let membership: BranchMembership
    public let today: Int
    public let lifetime: Int

    /// Records keep GitReader's newest-first ordering. All intervals use local
    /// calendar boundaries, so a day can contain fewer or more than 24 hours.
    public init(
        history: History, days: Int?, email: String?, branch: String?,
        now: Date = .now, calendar: Calendar = .current
    ) {
        self.init(history: history, branchHistories: [], days: days, email: email,
                  branch: branch, now: now, calendar: calendar)
    }

    init(
        history: History, branchHistories: [History], days: Int?, email: String?, branch: String?,
        now: Date, calendar: Calendar
    ) {
        let todayStart = calendar.startOfDay(for: now)
        let end = calendar.dateInterval(of: .day, for: now)?.end ?? now
        // Monday is weekday 2 in Foundation, independent of the locale's preferred first weekday.
        let sinceMonday = (calendar.component(.weekday, from: now) + 5) % 7
        let wallStart = calendar.startOfDay(for: calendar.date(
            byAdding: .day, value: -(25 * 7 + sinceMonday), to: now
        ) ?? now)
        let start = days.flatMap {
            calendar.date(byAdding: .day, value: 1 - max(1, $0), to: now)
        }.map { calendar.startOfDay(for: $0) }
        let author = email?.lowercased()
        let matches = history.commits.map {
            $0.date < end && (author == nil || $0.email.lowercased() == author)
        }
        let eligible = history.commits.indices.map {
            matches[$0] && history.commits[$0].date >= (start ?? .distantPast)
        }
        var membership = BranchMembership(selected: branch)
        for i in history.commits.indices where matches[i] && (eligible[i] || history.commits[i].date >= wallStart) {
            membership.include(history.commits[i].id)
        }
        let reach = Self.reachability(history, sources: branchHistories, eligible: eligible,
                                      membership: &membership)
        self.membership = membership
        self.branches = reach.counts.sorted { a, b in
            a.count == b.count ? a.name < b.name : a.count > b.count
        }

        var records: [Commit] = []
        var earlierWallRecords: [Date: [Commit]] = [:]
        var hours = [Int](repeating: 0, count: 24)
        var lifetime = 0
        var byDay: [Date: Int] = [:]
        var day = todayStart
        for index in history.commits.indices where matches[index] && reach.selected[index] {
            lifetime += 1
            let commit = history.commits[index]
            guard eligible[index] || commit.date >= wallStart else { continue }
            if commit.date < day { day = calendar.startOfDay(for: commit.date) }
            byDay[day, default: 0] += 1
            guard eligible[index] else {
                earlierWallRecords[day, default: []].append(commit)
                continue
            }
            records.append(commit)
            hours[calendar.component(.hour, from: commit.date)] += 1
        }
        self.records = records
        self.earlierWallRecords = earlierWallRecords
        self.hours = hours
        self.today = byDay[todayStart, default: 0]
        self.lifetime = lifetime

        func counts(from first: Date) -> [DayCount] {
            var result: [DayCount] = []
            var cursor = first
            while cursor < end {
                result.append(DayCount(date: cursor, count: byDay[cursor, default: 0]))
                guard let next = calendar.dateInterval(of: .day, for: cursor)?.end, next > cursor else { break }
                cursor = next
            }
            return result
        }
        self.daily = counts(from: start ?? day)
        self.wall = counts(from: wallStart)
    }

    /// All refs whose current history includes this record, including other
    /// branches when viewing just one. Git doesn't record the original branch.
    public func branchNames(containing commitID: String) -> [String] {
        membership.names(for: commitID)
    }

    /// Supports both the period list and older wall dates, without duplicating current-period commits.
    public func commits(on day: Date, calendar: Calendar = .current) -> [Commit] {
        guard let interval = calendar.dateInterval(of: .day, for: day) else { return [] }
        if let earlier = earlierWallRecords[interval.start] { return earlier }
        // Newest first. Binary search avoids scanning the entire repository in all-time mode.
        var left = 0
        var right = records.count
        while left < right {
            let middle = left + (right - left) / 2
            if records[middle].date >= interval.end { left = middle + 1 }
            else { right = middle }
        }
        return Array(records[left...].prefix { $0.date >= interval.start })
    }

    /// Only the timeline is shared. Walking a merged graph would let a shallow
    /// branch borrow parents from a deeper clone with the same tip.
    private static func reachability(
        _ history: History, sources: [History], eligible: [Bool], membership: inout BranchMembership
    ) -> (counts: [BranchCount], selected: [Bool]) {
        guard !sources.isEmpty else { return reachability(history, eligible: eligible, membership: &membership) }
        let selected = membership.selected
        let eligibleIDs = Set(history.commits.indices.lazy.filter { eligible[$0] }.map { history.commits[$0].id })
        var selectedIDs = Set<String>()
        var counts: [BranchCount] = []
        for source in sources {
            let localEligible = source.commits.map { eligibleIDs.contains($0.id) }
            let local = reachability(source, eligible: localEligible, membership: &membership)
            counts.append(contentsOf: local.counts)
            if selected != nil {
                for i in source.commits.indices where local.selected[i] { selectedIDs.insert(source.commits[i].id) }
            }
        }
        return (counts, history.commits.map { selected == nil || selectedIDs.contains($0.id) })
    }

    /// A commit may belong to several branches, but counts once per branch
    /// even when multiple sides of a merge lead to the same ancestor.
    private static func reachability(
        _ history: History, eligible: [Bool], membership: inout BranchMembership
    ) -> (counts: [BranchCount], selected: [Bool]) {
        let selected = membership.selected
        let commits = history.commits
        var refs = history.branches
        // The row badge prefers HEAD, without changing GitReader's ref order.
        if let current = history.currentBranch, let i = refs.firstIndex(where: { $0.name == current }), i > 0 {
            refs.insert(refs.remove(at: i), at: 0)
        }
        var included = [Bool](repeating: selected == nil, count: commits.count)
        let index = Dictionary(commits.indices.lazy.map { (commits[$0].id, $0) },
                               uniquingKeysWith: { first, _ in first })
        let parents = commits.map { commit in commit.parents.compactMap { index[$0] } }

        // Git timestamps can run backwards. Visit children before their parents
        // even across clock skew, merges, shallow boundaries and author filters.
        var children = [Int](repeating: 0, count: commits.count)
        for list in parents {
            for parent in list { children[parent] += 1 }
        }
        var order = commits.indices.filter { children[$0] == 0 }
        var cursor = 0
        while cursor < order.count {
            for parent in parents[order[cursor]] {
                children[parent] -= 1
                if children[parent] == 0 { order.append(parent) }
            }
            cursor += 1
        }

        // Propagate 64 branch memberships at a time, bounding memory by the
        // size of the history. Long shared stretches use a single counter.
        var totals = [Int](repeating: 0, count: refs.count)
        let offset = membership.refs.count
        membership.refs.append(contentsOf: refs)
        for base in stride(from: 0, to: refs.count, by: UInt64.bitWidth) {
            var masks = [UInt64](repeating: 0, count: commits.count)
            var selection: UInt64 = 0
            for i in base..<min(base + UInt64.bitWidth, refs.count) {
                guard let tip = index[refs[i].tip] else { continue }
                let bit = UInt64(1) << (i - base)
                masks[tip] |= bit
                if selected == refs[i].name { selection = bit }
            }
            var shared: [UInt64: Int] = [:]
            var groups: [BranchMembership.Group: Int] = [:]
            for i in order where masks[i] != 0 {
                let mask = masks[i]
                membership.record(commits[i].id, base: offset + base, mask: mask, groups: &groups)
                if mask & selection != 0 { included[i] = true }
                if eligible[i] { shared[mask, default: 0] += 1 }
                for parent in parents[i] { masks[parent] |= mask }
            }
            for (bits, count) in shared {
                var mask = bits
                while mask != 0 {
                    totals[base + mask.trailingZeroBitCount] += count
                    mask &= mask - 1
                }
            }
        }
        let counts = refs.indices.map { BranchCount(name: refs[$0].name, count: totals[$0]) }
        return (counts, included)
    }
}

/// Store one compact link per visible hash. Commits sharing a stretch of
/// history reuse the same 64-bit masks, even across batches and repositories.
private struct BranchMembership: Sendable {
    struct Group: Hashable, Sendable {
        let base: Int
        let mask: UInt64
        let previous: Int
    }

    let selected: String?
    var refs: [Branch] = []
    private var heads: [String: Int] = [:]
    private var blocks: [Group] = []

    init(selected: String?) { self.selected = selected }

    mutating func include(_ id: String) { heads[id] = -1 }

    mutating func record(_ id: String, base: Int, mask: UInt64, groups: inout [Group: Int]) {
        guard let previous = heads[id] else { return }
        let group = Group(base: base, mask: mask, previous: previous)
        if let existing = groups[group] {
            heads[id] = existing
        } else {
            groups[group] = blocks.count
            heads[id] = blocks.count
            blocks.append(group)
        }
    }

    func names(for id: String) -> [String] {
        var cursor = heads[id] ?? -1
        var names: [String] = []
        var tip: String?
        while cursor >= 0 {
            let group = blocks[cursor]
            var mask = group.mask
            while mask != 0 {
                let index = UInt64.bitWidth - 1 - mask.leadingZeroBitCount
                let ref = refs[group.base + index]
                names.append(ref.name)
                if ref.tip == id { tip = ref.name }
                mask ^= 1 << index
            }
            cursor = group.previous
        }
        names.reverse()
        if let first = selected ?? tip, let i = names.firstIndex(of: first), i > 0 {
            names.insert(names.remove(at: i), at: 0)
        }
        return names
    }
}
