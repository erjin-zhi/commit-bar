import SwiftUI
import CommitCore

struct Details: View {
    let model: AppModel
    let report: Report
    private var stats: Statistics { report.stats }

    var body: some View {
        switch model.tab {
        case .compare:
            Comparison(model: model, report: report)
        case .overview:
            Overview(report: report, show: model.show)
        case .daily:
            let highest = stats.daily.map(\.count).max() ?? 0
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(stats.daily.reversed()) { day in
                        Button { model.show(.day(day.date)) } label: {
                            CountRow(icon: "calendar", title: Stamp.day.string(from: day.date), count: day.count, peak: highest,
                                     active: Calendar.current.isDateInToday(day.date))
                        }
                        .buttonStyle(MotionButtonStyle())
                    }
                }
            }
        case .branches:
            VStack(alignment: .leading, spacing: 6) {
                Label("各分支分别计算，共同历史会出现在多个分支中。", systemImage: "info.circle")
                    .font(.caption).foregroundStyle(.secondary)
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(stats.branches) { branch in
                            Button { model.setBranch(branch.name) } label: {
                                CountRow(icon: "arrow.triangle.branch", title: branch.name, count: branch.count,
                                         peak: stats.branches.first?.count ?? 0, active: branch.name == model.branch)
                            }
                            .buttonStyle(MotionButtonStyle()).help(branch.name)
                        }
                    }
                }
            }
        case .log:
            Records(report: report, slice: model.slice, clear: { model.show() }, filter: model.setBranch)
        }
    }
}

private struct CountRow: View {
    @Environment(\.panelWidth) private var panelWidth
    @Environment(\.palette) private var palette
    let icon: String
    let title: String
    let count: Int
    let peak: Int
    let active: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon).foregroundStyle(active ? palette.ink : Color.secondary)
                .font(.system(size: 12)).frame(width: 20)
            Text(title).font(.system(size: 12, weight: active ? .semibold : .regular))
                .lineLimit(1).truncationMode(.middle)
                .foregroundStyle(active ? palette.ink : .primary)
                .frame(maxWidth: .infinity, alignment: .leading)
            GeometryReader { proxy in
                Capsule().fill(palette.ink.opacity(0.65))
                    .frame(width: proxy.size.width * CGFloat(count) / CGFloat(max(peak, 1)))
            }
            .frame(width: min(120, panelWidth * 0.2), height: 6)
            .background(.primary.opacity(0.055), in: Capsule())
            Text(count, format: .number)
                .font(.system(size: 12, weight: .medium).monospacedDigit())
                .frame(minWidth: 36, alignment: .trailing)
            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
        }.frame(height: 31).contentShape(.rect)
    }
}

private struct Records: View {
    @Environment(\.palette) private var palette
    let report: Report
    let slice: Slice?
    let clear: () -> Void
    let filter: (String?) -> Void
    @State private var limit = 100

    private var selection: [Commit] {
        switch slice {
        case .day(let date): report.stats.commits(on: date)
        case .hour(let hour): report.stats.records.filter { Calendar.current.component(.hour, from: $0.date) == hour }
        case nil: report.stats.records
        }
    }

    var body: some View {
        let records = selection

        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("\(slice?.label ?? "全部记录") · \(records.count) 次")
                    .font(.callout.weight(.medium))
                Spacer()
                if slice != nil {
                    Button("清除筛选", action: clear).buttonStyle(MotionButtonStyle()).foregroundStyle(palette.ink)
                } else {
                    Text("点击短哈希复制").foregroundStyle(.secondary)
                }
            }.font(.caption)
            if records.isEmpty {
                EmptyPanel(symbol: "clock", title: "没有符合条件的提交", message: "可以切换时段、作者或分支。")
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(records.prefix(limit)) { commit in
                            RecordRow(commit: commit, report: report, filter: filter)
                        }
                        if limit < records.count {
                            Button("再看 100 条") { limit += 100 }.frame(maxWidth: .infinity)
                        }
                    }
                }
            }
        }
    }
}

private struct RecordRow: View {
    @Environment(\.palette) private var palette
    let commit: Commit
    let report: Report
    let filter: (String?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Divider().padding(.bottom, 3)
            HStack {
                CommitSymbol(commit: commit)
                Text(commit.title.isEmpty ? "（无标题）" : commit.title)
                    .lineLimit(2).font(.callout.weight(.medium))
                Spacer()
                CopyHash(commit: commit)
            }
            .help(commit.title)
            HStack(spacing: 7) {
                Text(Stamp.dateTime.string(from: commit.date)).monospacedDigit().fixedSize()
                    .help(Stamp.full.string(from: commit.date))
                if let origin = report.origins[commit.id] {
                    Text(origin).truncationMode(.middle).foregroundStyle(palette.ink).help(origin)
                }
                Text(commit.author).help("\(commit.author) · \(commit.email)")
                Spacer(minLength: 0)
                BranchBadge(names: report.stats.branchNames(containing: commit.id),
                            selected: report.branch, filter: filter)
            }
            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            .padding(.leading, 24)
        }
    }
}

private struct BranchBadge: View {
    @Environment(\.palette) private var palette
    @Environment(\.panelWidth) private var width
    let names: [String]
    let selected: String?
    let filter: (String?) -> Void

    var body: some View {
        if let first = names.first {
            // In a combined report the repository is already shown on the left.
            let label = first.components(separatedBy: " / ").last ?? first
            Menu {
                Text("包含此提交的分支 · \(names.count)")
                ForEach(names, id: \.self) { name in
                    Button { filter(name) } label: {
                        if name == selected { Label(name, systemImage: "checkmark") }
                        else { Text(name) }
                    }
                }
                if selected != nil {
                    Divider()
                    Button("全部分支") { filter(nil) }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.triangle.branch")
                    Text(label).truncationMode(.middle)
                    if names.count > 1 {
                        Text("+\(names.count - 1)").monospacedDigit().fixedSize()
                    }
                    Image(systemName: "chevron.down").font(.system(size: 7, weight: .bold)).opacity(0.75)
                }
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(palette.ink)
                .padding(.horizontal, 7).frame(height: 19)
                .background(palette.ink.opacity(0.11), in: Capsule())
                .contentShape(.capsule)
                .hoverLight()
            }
            .menuStyle(.button).buttonStyle(MotionButtonStyle()).menuIndicator(.hidden)
            .frame(minWidth: names.count > 1 ? 94 : 73, maxWidth: width * 0.37, alignment: .trailing)
            .help("包含此提交的分支 · \(first)\n点击查看全部并筛选记录")
            .accessibilityLabel("包含此提交的分支，\(first)，共 \(names.count) 个")
        }
    }
}

struct CopyHash: View {
    @Environment(\.palette) private var palette
    let commit: Commit
    @State private var copied = false
    var body: some View {
        Button {
            NSPasteboard.general.clearContents()
            copied = NSPasteboard.general.setString(commit.id, forType: .string)
        } label: {
            Text(copied ? "已复制" : String(commit.id.prefix(7)))
                .font(.system(size: 11, design: .monospaced)).foregroundStyle(palette.ink)
                .frame(width: 49, alignment: .trailing)
        }
        .buttonStyle(MotionButtonStyle()).help("复制 \(commit.id)")
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(1.2))
            copied = false
        }
    }
}

struct CommitSymbol: View {
    @Environment(\.palette) private var palette
    let commit: Commit
    private var symbol: String {
        if commit.parents.count > 1 { return "arrow.triangle.merge" }
        let title = commit.title.lowercased()
        if ["feat", "新增", "添加", "增加", "支持"].contains(where: title.hasPrefix) { return "sparkles" }
        if ["fix", "修复", "修正", "解决"].contains(where: title.hasPrefix) { return "wrench.and.screwdriver" }
        if ["docs", "文档", "更新说明"].contains(where: title.hasPrefix) { return "doc.text" }
        if ["test", "测试"].contains(where: title.hasPrefix) { return "checkmark.diamond" }
        if ["refactor", "重构", "调整"].contains(where: title.hasPrefix) { return "arrow.triangle.2.circlepath" }
        if ["perf", "优化", "提升"].contains(where: title.hasPrefix) { return "gauge.with.dots.needle.67percent" }
        if ["revert", "回滚", "撤销"].contains(where: title.hasPrefix) { return "arrow.uturn.backward" }
        if ["release", "发布"].contains(where: title.hasPrefix) { return "tag" }
        return "circle.inset.filled"
    }
    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 11, weight: .medium)).foregroundStyle(palette.ink)
            .frame(width: 16, height: 16).accessibilityHidden(true)
    }
}
