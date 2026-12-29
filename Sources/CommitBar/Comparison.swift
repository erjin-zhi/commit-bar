import CommitCore
import SwiftUI

enum Ranking: String, CaseIterable, Identifiable {
    case today = "今日提交", period = "周期提交", latest = "最近提交", name = "仓库名称"
    var id: String { rawValue }

    func before(_ a: ProjectSummary, _ b: ProjectSummary) -> Bool {
        if a.available != b.available { return a.available }
        switch self {
        case .today, .period:
            if self == .today && a.today != b.today { return a.today > b.today }
            if a.total != b.total { return a.total > b.total }
        case .latest:
            let left = a.latest?.date ?? Date.distantPast
            let right = b.latest?.date ?? Date.distantPast
            if left != right { return left > right }
        case .name: break
        }
        return a.project.name.localizedStandardCompare(b.project.name) == .orderedAscending
    }
}

// Share one set of widths between the header and every row as the panel resizes.
private struct ComparisonColumns {
    let spacing, inset, icon, trend, today, period: CGFloat

    init(panelWidth: CGFloat) {
        let room = min(1, max(0, (panelWidth - 360) / 90))
        spacing = (6 + 2 * room).rounded()
        inset = spacing + 2
        icon = (24 + 4 * room).rounded()
        trend = min(144, max(60, panelWidth / 3 - 60)).rounded()
        today = (34 + 6 * room).rounded()
        period = (46 + 10 * room).rounded()
    }
}

struct Comparison: View {
    @Bindable var model: AppModel
    let report: Report
    @State private var canScrollDown = false
    @Environment(\.palette) private var palette
    @Environment(\.panelWidth) private var panelWidth
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    nonisolated static func hasMoreBelow(contentHeight: CGFloat, viewport: CGRect) -> Bool {
        // Ignore elastic overscroll at the top and fractional layout rounding at the bottom.
        contentHeight > max(viewport.height, viewport.maxY) + 0.5
    }

    private var rows: [ProjectSummary] {
        let text = model.search.trimmingCharacters(in: .whitespacesAndNewlines)
        return report.summaries.filter {
            text.isEmpty || model.prefs.projects.label(for: $0.project).localizedCaseInsensitiveContains(text)
        }.sorted { a, b in
            let pinned = model.pinned.contains(a.id)
            if pinned != model.pinned.contains(b.id) { return pinned }
            return model.ranking.before(a, b)
        }
    }

    var body: some View {
        let summaries = rows
        let peak = report.summaries.reduce(1) { max($0, $1.daily.map(\.count).max() ?? 0) }
        let span = model.prefs.span
        let columns = ComparisonColumns(panelWidth: panelWidth)
        VStack(spacing: 10) {
            ComparisonTools(model: model)
            HStack(spacing: columns.spacing) {
                Text("仓库 / 最近提交").frame(maxWidth: .infinity, alignment: .leading)
                Text(span == .week ? "7 天趋势" : "30 天趋势").frame(width: columns.trend)
                Text("今日").frame(width: columns.today, alignment: .trailing)
                Text(span == .all ? "累计" : span.label).frame(width: columns.period, alignment: .trailing)
                Color.clear.frame(width: 8, height: 1)
            }.font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                .lineLimit(1).minimumScaleFactor(0.9)
                .padding(.horizontal, columns.inset)
            if summaries.isEmpty {
                EmptyPanel(symbol: "magnifyingglass", title: "没有匹配的仓库", message: "清空搜索，或调整上方的仓库范围。")
            } else {
                ScrollView {
                    LazyVStack(spacing: 5) {
                        ForEach(summaries) { row in
                            ComparisonRow(row: row, peak: peak, label: model.prefs.projects.label(for: row.project),
                                          pinned: model.pinned.contains(row.id), columns: columns) {
                                model.select(row.id)
                            }
                            .contextMenu {
                                PinAction(model: model, item: row.project)
                                Button("查看项目", systemImage: "arrow.right") { model.select(row.id) }
                                CleanupMenu(model: model, item: row.project)
                            }
                        }
                        if report.summaries.count == 1 {
                            VStack(spacing: 6) {
                                Image(systemName: "square.stack.3d.up").font(.title2).foregroundStyle(palette.ink)
                                Text(model.prefs.projects.count == 1 ? "再添加几个仓库，一起看趋势" : "在上方「仓库」中勾选更多项目")
                                    .font(.headline)
                                if model.prefs.projects.count == 1 {
                                    Text("按住 ⌘ 可一次选中多个项目文件夹").font(.caption).foregroundStyle(.secondary)
                                    Button("选择本地仓库", action: model.chooseFolders).padding(.top, 5)
                                } else {
                                    Button("显示全部仓库", action: model.compareAll)
                                }
                            }.frame(maxWidth: .infinity).padding(.vertical, 24)
                        } else if model.search.isEmpty && report.available > 0 {
                            ContributionWall(days: report.stats.wall, show: model.show, combined: true)
                                .padding(.top, 5)
                        }
                    }
                    .animation(reduceMotion ? nil : .snappy(duration: 0.27), value: model.ranking)
                    .animation(reduceMotion ? nil : .snappy(duration: 0.27), value: model.pinned)
                    .onGeometryChange(for: Bool.self) { proxy in
                        guard let viewport = proxy.bounds(of: .scrollView) else { return false }
                        return Self.hasMoreBelow(contentHeight: proxy.size.height, viewport: viewport)
                    } action: { canScrollDown = $0 }
                }.scrollIndicators(.never).scrollBounceBehavior(.basedOnSize)
            }
            HStack {
                Image(systemName: "info.circle")
                Text("各仓库独立计数，顶部合计按提交哈希去重。")
                Spacer()
                if summaries.isEmpty {
                    Text("⌘0 回到对比")
                } else {
                    Label {
                        Text("共 \(summaries.count) 个")
                    } icon: {
                        Image(systemName: "chevron.down").opacity(canScrollDown ? 1 : 0)
                    }
                }
            }
            .font(.system(size: 10.5)).foregroundStyle(.secondary)
        }
    }
}

private struct ComparisonTools: View {
    @Bindable var model: AppModel
    @Environment(\.palette) private var palette
    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("搜索仓库", text: $model.search).textFieldStyle(.plain)
                if !model.search.isEmpty {
                    Button { model.search = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }.accessibilityLabel("清空搜索")
                }
            }
            .padding(.horizontal, 9).frame(height: 28).frosted(15)
            Menu {
                ForEach(Ranking.allCases) { rank in
                    Button {
                        model.changeRanking(rank)
                    } label: {
                        if model.ranking == rank { Label(rank.rawValue, systemImage: "checkmark") }
                        else { Text(rank.rawValue) }
                    }
                }
            } label: {
                Label(model.ranking.rawValue, systemImage: "arrow.up.arrow.down")
            }
            .menuStyle(.button).menuIndicator(.hidden).fixedSize().help("置顶项目优先，其余按选项排序")
            Button(action: model.chooseFolders) {
                Label("多选添加", systemImage: "folder.badge.plus").foregroundStyle(palette.ink)
            }.fixedSize().help("按住 Command 一次选择多个本地仓库")
        }
        .buttonStyle(MotionButtonStyle()).font(.system(size: 12, weight: .medium))
    }
}

private struct ComparisonRow: View {
    let row: ProjectSummary
    let peak: Int
    let label: String
    let pinned: Bool
    let columns: ComparisonColumns
    let open: () -> Void
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var over = false

    private var subtitle: String {
        if !row.available { return "暂不可用 · 点击检查" }
        let source = row.project.isRemote ? "快照" : (row.project.source == .local ? "本地" : "跟踪")
        guard let commit = row.latest else { return "\(source) · 暂无记录" }
        let date = Calendar.current.isDateInToday(commit.date)
            ? "今天 " + Stamp.time.string(from: commit.date)
            : Stamp.dateTime.string(from: commit.date)
        return "\(source) · \(date)"
    }

    var body: some View {
        Button(action: open) {
            HStack(spacing: columns.spacing) {
                HStack(spacing: columns.spacing) {
                    Image(systemName: !row.available ? "exclamationmark.triangle" : pinned ? "pin.fill" :
                            (row.project.isRemote ? "cloud" : "folder"))
                        .foregroundStyle(row.available ? palette.ink : Color.orange)
                        .font(.system(size: 13, weight: .medium))
                        .scaleEffect(over && !reduceMotion ? 1.12 : 1)
                        .frame(width: columns.icon, height: columns.icon)
                        .background(palette.ink.opacity(over ? 0.16 : 0.085), in: .rect(cornerRadius: 8))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(label).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                            .minimumScaleFactor(0.9).truncationMode(.middle)
                        Text(subtitle).font(.system(size: 10.5).monospacedDigit())
                            .foregroundStyle(row.available ? Color.secondary : .orange).lineLimit(1)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                TrendBars(days: row.available ? row.daily : [], peak: peak)
                    .frame(width: columns.trend, height: 26)
                Text(row.available ? row.today.formatted() : "—")
                    .foregroundStyle(row.today > 0 ? palette.ink : Color.secondary)
                    .modifier(CommitNumberTransition(value: row.today))
                    .frame(width: columns.today, alignment: .trailing)
                Text(row.available ? row.total.formatted() : "—")
                    .modifier(CommitNumberTransition(value: row.total))
                    .frame(width: columns.period, alignment: .trailing)
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(over ? palette.ink : Color.secondary).frame(width: 8)
                    .offset(x: over && !reduceMotion ? 2 : 0)
            }
            .font(.system(size: 14, weight: .semibold, design: .rounded).monospacedDigit())
            .lineLimit(1).minimumScaleFactor(0.72)
            .padding(.horizontal, columns.inset).frame(height: 48)
            .background(palette.ink.opacity(over ? 0.12 : 0), in: .rect(cornerRadius: 13))
            .frosted(13).contentShape(.rect)
        }
        .buttonStyle(MotionButtonStyle())
        .onHover { inside in
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.19)) { over = inside }
        }
        .help([row.project.location, row.latest?.title, "点击查看仓库，右键可置顶"].compactMap { $0 }.joined(separator: "\n"))
    }
}

private struct TrendBars: View {
    @Environment(\.palette) private var palette
    let days: [DayCount]
    let peak: Int

    var body: some View {
        Canvas { context, size in
            guard !days.isEmpty else { return }
            let step = size.width / CGFloat(days.count)
            let width = step * (days.count > 7 ? 0.76 : 0.64)
            for (index, day) in days.enumerated() {
                let height = max(2, size.height * CGFloat(day.count) / CGFloat(peak))
                let bounds = CGRect(x: CGFloat(index) * step + (step - width) / 2,
                                    y: size.height - height, width: width, height: height)
                let ink = day.count == 0 ? Color.secondary.opacity(0.25) : palette.ink.opacity(index == days.count - 1 ? 1 : 0.59)
                context.fill(Path(roundedRect: bounds, cornerRadius: min(2, width / 2)), with: .color(ink))
            }
        }.accessibilityHidden(true)
    }
}
