import Foundation

/// Counts within one repository, before cross-project hash deduplication.
public struct ProjectSummary: Identifiable, Sendable {
    public var id: UUID { project.id }
    public let project: Project
    public let available: Bool
    public let today: Int
    public let total: Int
    public let latest: Commit?
    public let daily: [DayCount]

    /// Comparison covers all branches of each project's selected source.
    /// Count the selected period, but show at most the most recent 30 calendar days.
    static func rows(entries: [(Project, History)], query: Query, now: Date, calendar: Calendar) -> [Self] {
        let histories = Dictionary(entries.map { ($0.0.id, $0.1) }, uniquingKeysWith: { first, _ in first })
        let email = query.email?.lowercased()
        let end = calendar.dateInterval(of: .day, for: now)?.end ?? now
        func day(_ offset: Int) -> Date {
            calendar.startOfDay(for: calendar.date(byAdding: .day, value: offset, to: now) ?? now)
        }
        let start = query.span == .all ? Date.distantPast : day(1 - query.span.rawValue)
        let days = query.span == .all ? 30 : min(query.span.rawValue, 30)
        let dates = ((1 - days)...0).map(day)

        return query.projects.map { project in
            let history = histories[project.id]
            var latest: Commit?
            var periodIDs = Set<String>()
            var counts = [Int](repeating: 0, count: days)
            var index = days - 1
            // GitReader delivers newest first. A single backwards walk handles
            // uneven calendar days and finds the latest match even on quiet weeks.
            for commit in history?.commits ?? [] {
                if commit.date < start && latest != nil { break }
                guard commit.date < end, email == nil || commit.email.lowercased() == email else { continue }
                if latest == nil { latest = commit }
                guard commit.date >= start else { break }
                guard periodIDs.insert(commit.id).inserted else { continue }
                guard commit.date >= dates[0] else { continue }
                while index > 0 && commit.date < dates[index] { index -= 1 }
                counts[index] += 1
            }
            return Self(project: project, available: history != nil, today: counts[days - 1],
                        total: periodIDs.count, latest: latest,
                        daily: zip(dates, counts).map { DayCount(date: $0, count: $1) })
        }
    }
}
