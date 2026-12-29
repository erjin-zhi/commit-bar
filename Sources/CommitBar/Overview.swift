import SwiftUI
import CommitCore

struct Metrics: View {
    let stats: Statistics
    let span: Span
    let show: (Slice?) -> Void

    var body: some View {
        HStack(spacing: 0) {
            Button { show(.day(.now)) } label: {
                Metric(icon: "bolt.fill", title: "今日提交", value: stats.today, highlight: true)
            }
            Divider().frame(height: 33)
            if span == .all {
                Metric(icon: "calendar", title: "活跃天数", value: stats.daily.lazy.filter { $0.count > 0 }.count)
            } else {
                Button { show(nil) } label: {
                    Metric(icon: "chart.line.uptrend.xyaxis", title: span.label, value: stats.records.count)
                }
            }
            Divider().frame(height: 33)
            Metric(icon: "square.stack.3d.up.fill", title: "累计提交", value: stats.lifetime)
                .help("当前项目、分支和作者范围内的全部提交")
        }
        .buttonStyle(MotionButtonStyle()).frame(height: 76)
    }
}

struct CommitNumberTransition: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let value: Int

    func body(content: Content) -> some View {
        content
            .contentTransition(reduceMotion ? .identity : .numericText(value: Double(value)))
            .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: value)
    }
}

private struct Metric: View {
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false
    let icon: String
    let title: String
    let value: Int
    var highlight = false
    var body: some View {
        VStack(spacing: 2) {
            HStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(highlight || hovering ? palette.ink : .secondary)
                    .scaleEffect(hovering && !reduceMotion ? 1.2 : 1)
                    .rotationEffect(.degrees(hovering && !reduceMotion ? -8 : 0))
                Text(title).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.secondary)
            }
            Text(value, format: .number)
                .font(.system(size: 27, weight: .bold, design: .rounded))
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.65)
                .foregroundStyle(highlight ? palette.ink : .primary)
                .modifier(CommitNumberTransition(value: value))
        }
        .frame(maxWidth: .infinity)
        .contentShape(.rect)
        .onHover { inside in
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) { hovering = inside }
        }
    }
}

struct SectionHeading: View {
    @Environment(\.palette) private var palette
    let icon: String
    let title: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 12, weight: .semibold)).foregroundStyle(palette.ink)
            Text(title).font(.system(size: 13, weight: .semibold))
        }.fixedSize()
    }
}

private enum OverviewSpace { case content }

struct Overview: View {
    let report: Report
    let show: (Slice?) -> Void

    var body: some View {
        let stats = report.stats
        ScrollView {
            VStack(spacing: 10) {
                ContributionWall(days: stats.wall, show: show)
                HStack(spacing: 10) {
                    MiniChart(isDaily: true, data: Bucket.days(stats.daily.suffix(90)), show: show)
                        .help(stats.daily.count > 90 ? "展示最近 90 天，全部日期见「每日」" : "点击柱状图查看当天的提交")
                    MiniChart(isDaily: false, data: Bucket.hours(stats.hours), show: show)
                        .help("按所选周期汇总每个小时的提交，点击查看明细")
                }
                RecentCommits(commits: stats.records, origins: report.origins, show: show)
            }
            .coordinateSpace(.named(OverviewSpace.content))
            .padding(.bottom, RecentCommitLayout.bottomInset)
        }
        .scrollIndicators(.never)
        .scrollBounceBehavior(.basedOnSize)
    }
}

enum RecentCommitLayout {
    static let rowHeight: CGFloat = 16
    static let spacing: CGFloat = 7
    static let bottomInset: CGFloat = 2
    static let minimumRows = 3

    static func limit(viewportHeight: CGFloat, headerBottom: CGFloat) -> Int {
        let available = viewportHeight - headerBottom - bottomInset
        return max(minimumRows, Int(available / (rowHeight + spacing)))
    }
}

private struct RecentCommits: View {
    @Environment(\.palette) private var palette
    @State private var limit = RecentCommitLayout.minimumRows
    let commits: [Commit]
    let origins: [String: String]
    let show: (Slice?) -> Void

    var body: some View {
        VStack(spacing: RecentCommitLayout.spacing) {
            HStack {
                SectionHeading(icon: "clock.arrow.circlepath", title: "最近提交")
                Spacer()
                Button { show(nil) } label: {
                    HStack(spacing: 3) {
                        Text("查看全部")
                        Image(systemName: "chevron.right").imageScale(.small)
                    }.font(.system(size: 11))
                }.buttonStyle(MotionButtonStyle()).foregroundStyle(.secondary)
            }
            .onGeometryChange(for: Int.self) { proxy in
                // Measure from the start of the content so scrolling never changes the preview.
                RecentCommitLayout.limit(
                    viewportHeight: proxy.bounds(of: .scrollView)?.height ?? 0,
                    headerBottom: proxy.frame(in: .named(OverviewSpace.content)).maxY
                )
            } action: { limit = $0 }
            if commits.isEmpty {
                Text("这段时间没有提交").font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 5)
            }
            ForEach(commits.prefix(limit)) { commit in
                HStack(spacing: 7) {
                    if let origin = origins[commit.id] {
                        Text(origin).font(.system(size: 10.5, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                            .foregroundStyle(palette.ink).frame(width: 80, alignment: .leading).help(origin)
                    } else {
                        CommitSymbol(commit: commit)
                    }
                    Text(commit.title.isEmpty ? "（无标题）" : commit.title)
                        .font(.system(size: 12)).lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(Stamp.dateTime.string(from: commit.date))
                        .font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
                        .fixedSize()
                    CopyHash(commit: commit)
                }
                .frame(height: RecentCommitLayout.rowHeight)
                .help("\(commit.author) · \(commit.title)")
            }
        }
        .padding(.horizontal, 5).padding(.top, 3)
    }
}

private struct Bucket: Identifiable {
    let id: Int
    let value: Int
    let label: String
    let filter: Slice

    @MainActor static func days(_ values: ArraySlice<DayCount>) -> [Bucket] {
        values.map { day in
            Bucket(id: Int(day.date.timeIntervalSince1970), value: day.count,
                   label: Stamp.short.string(from: day.date), filter: .day(day.date))
        }
    }

    static func hours(_ counts: [Int]) -> [Bucket] {
        counts.enumerated().map { hour, count in
            Bucket(id: hour, value: count, label: Stamp.hourRange(hour), filter: .hour(hour))
        }
    }
}

private struct MiniChart: View {
    @Environment(\.palette) private var palette
    let isDaily: Bool
    let data: [Bucket]
    let show: (Slice?) -> Void
    @State private var hover: Int?

    var body: some View {
        let peak = data.max { $0.value < $1.value }
        let current = data.first { $0.id == hover } ?? peak
        VStack(alignment: .leading, spacing: 5) {
            SectionHeading(icon: isDaily ? "chart.bar.fill" : "clock.fill", title: isDaily ? "每日趋势" : "提交时段")
            if let current, current.value > 0 || hover != nil {
                Text("\(hover == nil ? "高峰  " : "")\(current.label)  ·  \(current.value) 次")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(palette.ink).lineLimit(1).minimumScaleFactor(0.8)
            } else {
                Text("暂无提交").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            BarStrip(data: data, current: current?.id, peak: peak?.value ?? 0, hover: $hover, show: show)
                .frame(height: 35).padding(.top, 1)
            HStack(spacing: 0) {
                if isDaily {
                    Text(data.first?.label ?? "")
                    Spacer()
                    if data.count > 1 { Text(data.last?.label ?? "") }
                } else {
                    Text("00")
                    Spacer()
                    Text("06")
                    Spacer()
                    Text("12")
                    Spacer()
                    Text("18")
                    Spacer()
                    Text("23")
                }
            }
            .font(.system(size: 10).monospacedDigit()).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frosted()
    }
}

private struct BarStrip: View {
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let data: [Bucket]
    let current: Int?
    let peak: Int
    @Binding var hover: Int?
    let show: (Slice?) -> Void

    var body: some View {
        GeometryReader { proxy in
            let step = proxy.size.width / CGFloat(max(data.count, 1))
            let width = min(step * (data.count <= 7 ? 0.64 : 0.75), 22)
            let scale = proxy.size.height / CGFloat(max(peak, 1))
            HStack(alignment: .bottom, spacing: 0) {
                ForEach(data) { bucket in
                    let active = current == bucket.id
                    let inspected = hover == bucket.id
                    Button {
                        show(bucket.filter)
                    } label: {
                        RoundedRectangle(cornerRadius: min(3, width * 0.33))
                            .fill(palette.ink.gradient)
                            .opacity(inspected ? 1 : bucket.value == 0 ? 0.13 : (active ? 1 : 0.45))
                            .frame(width: width, height: max(2.4, scale * CGFloat(bucket.value)))
                            .scaleEffect(x: inspected && !reduceMotion ? 1.18 : 1, y: 1)
                            .frame(width: step, height: proxy.size.height, alignment: .bottom)
                            .background(palette.ink.opacity(inspected ? 0.13 : 0), in: .rect(cornerRadius: 4))
                            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: inspected)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(bucket.label)，\(bucket.value) 次提交")
                    .onHover { inside in
                        if inside { hover = bucket.id }
                        else if hover == bucket.id { hover = nil }
                    }
                }
            }
        }
    }
}
