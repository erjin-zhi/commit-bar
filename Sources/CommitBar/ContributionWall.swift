import CommitCore
import SwiftUI

struct ContributionWall: View {
    @Environment(\.palette) private var palette
    let days: [DayCount]
    let show: (Slice?) -> Void
    var combined = false
    @State private var inspected: DayCount?

    private var caption: String {
        if let inspected {
            return "\(Stamp.short.string(from: inspected.date)) · \(inspected.count) 次提交"
        }
        let active = days.lazy.filter { $0.count > 0 }.count
        return "近 26 周 · 活跃 \(active) 天"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: combined ? 6 : 8) {
            HStack(spacing: 8) {
                SectionHeading(icon: "square.grid.3x3.fill", title: combined ? "合并提交墙" : "提交墙")
                Text(caption).font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                HStack(spacing: 3) {
                    Text("少")
                    ForEach(0...4, id: \.self) { level in
                        RoundedRectangle(cornerRadius: 2.4)
                            .fill(palette.cell(level)).frame(width: 9, height: 9)
                    }
                    Text("多")
                }.font(.system(size: 10)).foregroundStyle(.secondary).accessibilityHidden(true)
            }
            WallGrid(days: days, inspected: $inspected, show: show, rowStep: combined ? 13 : 14)
        }
        .padding(.horizontal, 13).padding(.vertical, combined ? 8 : 12)
        .frosted()
        .help("近 26 个自然周，跟随分支和作者筛选。点击某一天查看提交记录。")
    }
}

private extension Palette {
    func cell(_ level: Int) -> Color {
        switch level {
        case 0: .primary.opacity(0.072)
        case 1: ink.opacity(0.24)
        case 2: ink.opacity(0.46)
        case 3: ink.opacity(0.72)
        default: ink
        }
    }
}

private struct MonthMark: Identifiable {
    let id: Int
    let month: Int
}

private struct WallGrid: View {
    @Environment(\.palette) private var palette
    let days: [DayCount]
    @Binding var inspected: DayCount?
    let show: (Slice?) -> Void
    let rowStep: CGFloat
    private let labelWidth: CGFloat = 22

    private var months: [MonthMark] {
        var marks: [MonthMark] = []
        let calendar = Calendar.current
        for (index, day) in days.enumerated() where calendar.component(.day, from: day.date) == 1 {
            let column = index / 7
            if column < 25 {
                marks.append(MonthMark(id: column, month: calendar.component(.month, from: day.date)))
            }
        }
        if let first = days.first, (marks.first?.id ?? 26) >= 3 {
            marks.insert(MonthMark(id: 0, month: calendar.component(.month, from: first.date)), at: 0)
        }
        return marks
    }

    var body: some View {
        let peak = max(days.map(\.count).max() ?? 0, 1)
        GeometryReader { proxy in
            let step = (proxy.size.width - labelWidth) / 26
            ZStack(alignment: .topLeading) {
                ForEach(months) { mark in
                    Text("\(mark.month)月")
                        .font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
                        .fixedSize()
                        .offset(x: labelWidth + CGFloat(mark.id) * step + 1)
                }
                ForEach([0, 2, 4, 6], id: \.self) { row in
                    Text(["一","二","三","四","五","六","日"][row])
                        .font(.system(size: 10)).foregroundStyle(.secondary)
                        .frame(width: 16, height: rowStep)
                        .offset(y: 16 + CGFloat(row) * rowStep)
                }
                ForEach(Array(days.enumerated()), id: \.element.id) { index, day in
                    let ratio = sqrt(Double(day.count) / Double(peak))
                    let level = day.count == 0 ? 0 : min(4, max(1, Int(ceil(ratio * 4))))
                    WallCell(day: day, fill: palette.cell(level), today: day.date == days.last?.date,
                             highlighted: inspected?.date == day.date, show: show)
                        .frame(width: step, height: rowStep)
                        .onHover { active in
                            if active { inspected = day }
                            else if inspected?.date == day.date { inspected = nil }
                        }
                        .offset(x: labelWidth + CGFloat(index / 7) * step,
                                y: 16 + CGFloat(index % 7) * rowStep)
                }
            }
        }
        .frame(height: 16 + 7 * rowStep)
        .onDisappear { inspected = nil }
    }
}

private struct WallCell: View {
    let day: DayCount
    let fill: Color
    let today: Bool
    let highlighted: Bool
    let show: (Slice?) -> Void
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            show(.day(day.date))
        } label: {
            let shape = RoundedRectangle(cornerRadius: 2.8, style: .continuous)
            shape.fill(fill)
                .scaleEffect(highlighted && !reduceMotion ? 1.18 : 1)
                .padding(1.3)
                .overlay {
                    shape.strokeBorder(highlighted ? Color.primary : palette.ink, lineWidth: 1.3)
                        .opacity(highlighted || today ? 1 : 0)
                }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.13), value: highlighted)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(Stamp.day.string(from: day.date))，\(day.count) 次提交")
    }
}
