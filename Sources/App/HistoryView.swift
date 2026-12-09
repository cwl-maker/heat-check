import SwiftUI

// MARK: - 发热记录

struct HistoryView: View {
    @ObservedObject var engine: MonitorEngine
    @ObservedObject var store: EventStore
    @ObservedObject var snapshots: SnapshotStore

    @State private var deleteTarget: DeleteTarget?

    enum DeleteTarget: Identifiable {
        case one(HeatEvent)
        case all
        case snapshot(BatterySnapshot)

        var id: String {
            switch self {
            case .one(let e): return e.id.uuidString
            case .all: return "all"
            case .snapshot(let s): return s.id.uuidString
            }
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if store.events.isEmpty {
                    VStack {
                        EmptyStateBox(
                            systemImage: "clock.badge.questionmark",
                            title: "还没有记录",
                            message: "当手机温度升到「温热」及以上时，\n会自动记录这段时间的环境信息。"
                        )
                        .cardSurface()
                        .padding(.horizontal, Theme.hPad)
                        Spacer()
                    }
                    .padding(.top, 40)
                } else {
                    ScrollView {
                        VStack(spacing: 16) {
                            SummaryCard(store: store)
                            LearnCard(insights: engine.learnings(battery: snapshots.latest?.items ?? []))
                            SnapshotHistoryCard(snapshots: snapshots) { snap in
                                deleteTarget = .snapshot(snap)
                            }
                            HourHeatCard(store: store)
                            EventListCard(store: store) { event in
                                deleteTarget = .one(event)
                            }

                            Button(role: .destructive) {
                                deleteTarget = .all
                            } label: {
                                Text("清空全部记录")
                                    .font(.footnote)
                            }
                            .padding(.top, 4)
                            .padding(.bottom, 20)
                        }
                        .padding(.horizontal, Theme.hPad)
                        .padding(.vertical, 8)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(.systemGroupedBackground))
            .navigationTitle("发热记录")
            .navigationBarTitleDisplayMode(.large)
            .confirmationDialog(
                Text("确认删除"),
                isPresented: Binding(
                    get: { deleteTarget != nil },
                    set: { if !$0 { deleteTarget = nil } }
                ),
                titleVisibility: .visible,
                presenting: deleteTarget
            ) { target in
                Button("删除", role: .destructive) {
                    switch target {
                    case .one(let event): store.delete(event)
                    case .all:
                        store.clearAll()
                        snapshots.clear()
                    case .snapshot(let snap): snapshots.delete(snap)
                    }
                    deleteTarget = nil
                }
                Button("取消", role: .cancel) {
                    deleteTarget = nil
                }
            } message: { target in
                switch target {
                case .one:
                    Text("这条记录删除后无法恢复。")
                case .all:
                    Text("将清空全部 \(store.events.count) 条发热记录和 \(snapshots.snapshots.count) 条快照，这个操作无法撤销。")
                case .snapshot(let snap):
                    Text("「\(snap.topItems(1).first?.name ?? "这条快照")」的数据将被删除，无法恢复。")
                }
            }
        }
    }
}

// MARK: - 概览

struct SummaryCard: View {
    @ObservedObject var store: EventStore

    private var totalDurationText: String {
        let total = store.events.reduce(0) { $0 + $1.duration }
        if total < 60 { return "\(Int(total)) 秒" }
        if total < 3600 { return "\(Int(total / 60)) 分钟" }
        return String(format: "%.1f 小时", total / 3600)
    }

    private var highestLabel: String {
        let maxLevel = store.events.map(\.level).max() ?? 0
        switch maxLevel {
        case 3: return "过热"
        case 2: return "较热"
        case 1: return "温热"
        default: return "—"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("概览")
                    .font(.headline)
                Spacer()
                Text("共 \(store.events.count) 次记录")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 0) {
                stat("今日", "\(store.todayEvents.count) 次")
                stat("累计时长", totalDurationText)
                stat("最高等级", highestLabel)
            }

            let causes = store.topCauses(limit: 3)
            if !causes.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    Text("最常出现的条件")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        ForEach(causes) { c in
                            Text("\(c.name) ×\(c.count)")
                                .font(.system(size: 11, weight: .medium))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(Color(.tertiarySystemFill), in: Capsule())
                        }
                    }
                }
            }
        }
        .cardSurface()
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(spacing: 3) {
            Text(value)
                .font(.system(size: 19, weight: .semibold, design: .rounded))
                .monospacedDigit()
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - 规律总结（学习引擎输出）

struct LearnCard: View {
    let insights: [Insight]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 6) {
                Image(systemName: "brain.head.profile")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("规律总结")
                    .font(.headline)
                Spacer()
                Text("自动分析")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            ForEach(insights) { insight in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: insight.icon)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(insight.tint)
                        .frame(width: 24, height: 24)
                        .background(insight.tint.opacity(0.12), in: Circle())

                    VStack(alignment: .leading, spacing: 3) {
                        Text(insight.title)
                            .font(.subheadline.weight(.medium))
                        Text(insight.body)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .cardSurface()
    }
}

// MARK: - 24 小时分布

struct HourHeatCard: View {
    @ObservedObject var store: EventStore

    private var bins: [Double] {
        store.hourlyHeatLast7Days()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("发热时段分布")
                    .font(.headline)
                Spacer()
                Text("最近 7 天")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack(alignment: .bottom, spacing: 3) {
                ForEach(0..<24, id: \.self) { h in
                    VStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(barColor(bins[h]))
                            .frame(height: max(bins[h] * 52, 3.0))
                        Text(h % 6 == 0 ? "\(h)" : " ")
                            .font(.system(size: 8))
                            .foregroundStyle(.tertiary)
                            .frame(height: 10)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 70, alignment: .bottom)
        }
        .cardSurface()
    }

    private func barColor(_ v: Double) -> Color {
        if v < 0.15 { return Color(.quaternarySystemFill) }
        if v < 0.40 { return Color.yellow.opacity(0.75) }
        if v < 0.70 { return Color.orange }
        return Color.red
    }
}

// MARK: - 快照历史

struct SnapshotHistoryCard: View {
    @ObservedObject var snapshots: SnapshotStore
    let onDelete: (BatterySnapshot) -> Void

    private var visible: [BatterySnapshot] {
        Array(snapshots.snapshots.prefix(8))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("电池页快照")
                    .font(.headline)
                Spacer()
                Text("\(snapshots.snapshots.count) 次")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, Theme.cardPad)
            .padding(.top, Theme.cardPad)
            .padding(.bottom, 10)

            Divider()
                .padding(.horizontal, Theme.cardPad)

            if visible.isEmpty {
                Text("还没有快照。回首页点「抓取」，用快捷指令自动截「设置 → 电池」页面。")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(Theme.cardPad)
            } else {
                ForEach(Array(visible.enumerated()), id: \.element.id) { index, snap in
                    SnapshotRow(snapshot: snap)
                        .contextMenu {
                            Button(role: .destructive) {
                                onDelete(snap)
                            } label: {
                                Label("删除这条快照", systemImage: "trash")
                            }
                        }
                    if index < visible.count - 1 {
                        Divider()
                            .padding(.leading, Theme.cardPad)
                    }
                }
            }
        }
        .cardSurface(padding: 0)
    }
}

struct SnapshotRow: View {
    let snapshot: BatterySnapshot

    private var timeText: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "MM-dd HH:mm"
        return f.string(from: snapshot.takenAt)
    }

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(timeText)
                    .font(.subheadline.weight(.medium))
                if let top = snapshot.topItems(1).first {
                    Text("\(top.name)  \(Int(top.percent))%")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 6)
            Text("\(snapshot.items.count) 个 App")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, Theme.cardPad)
        .padding(.vertical, 11)
    }
}

// MARK: - 记录列表

struct EventListCard: View {
    @ObservedObject var store: EventStore
    let onDelete: (HeatEvent) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("全部记录")
                .font(.headline)
                .padding(.horizontal, Theme.cardPad)
                .padding(.top, Theme.cardPad)
                .padding(.bottom, 10)

            Divider()
                .padding(.horizontal, Theme.cardPad)

            ForEach(store.events) { event in
                EventRow(event: event)
                    .contextMenu {
                        Button(role: .destructive) {
                            onDelete(event)
                        } label: {
                            Label("删除这条记录", systemImage: "trash")
                        }
                    }
                if event.id != store.events.last?.id {
                    Divider()
                        .padding(.leading, Theme.cardPad + 20)
                }
            }
        }
        .cardSurface(padding: 0)
        .padding(.bottom, 4)
    }
}

struct EventRow: View {
    let event: HeatEvent

    private var dateText: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "MM-dd HH:mm"
        return f.string(from: event.start)
    }

    private var levelColor: Color {
        switch event.level {
        case 3: return .purple
        case 2: return .orange
        default: return .yellow
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Circle()
                .fill(levelColor)
                .frame(width: 8, height: 8)
                .padding(.top, 6)

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Text(event.label)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(levelColor)
                    Text(event.durationText)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(dateText)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }

                HStack(spacing: 5) {
                    ForEach(event.causeTags, id: \.self) { tag in
                        Text(tag)
                            .font(.system(size: 10, weight: .medium))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color(.tertiarySystemFill), in: Capsule())
                    }
                }
            }
        }
        .padding(.horizontal, Theme.cardPad)
        .padding(.vertical, 11)
    }
}
