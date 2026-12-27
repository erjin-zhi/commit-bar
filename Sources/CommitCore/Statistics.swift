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
        let reach = Self.reachability(history, sources: branchHistories, eligible: eligible, selected: branch)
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
        _ history: History, sources: [History], eligible: [Bool], selected: String?
    ) -> (counts: [BranchCount], selected: [Bool]) {
        guard !sources.isEmpty else { return reachability(history, eligible: eligible, selected: selected) }
        let eligibleIDs = Set(history.commits.indices.lazy.filter { eligible[$0] }.map { history.commits[$0].id })
        var selectedIDs = Set<String>()
        var counts: [BranchCount] = []
        for source in sources {
            let localEligible = source.commits.map { eligibleIDs.contains($0.id) }
            let local = reachability(source, eligible: localEligible, selected: selected)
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
        _ history: History, eligible: [Bool], selected: String?
    ) -> (counts: [BranchCount], selected: [Bool]) {
        let commits = history.commits
        let refs = history.branches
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
            for i in order where masks[i] != 0 {
                let mask = masks[i]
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
