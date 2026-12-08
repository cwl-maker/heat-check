import SwiftUI
import UIKit

@main
struct HeatApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}

struct ContentView: View {
    @StateObject private var engine = MonitorEngine()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    ThermalCard(system: engine.system)

                    RankingCard(
                        items: engine.items,
                        ascending: engine.ascending,
                        canReadOthers: engine.canReadOthers,
                        probeMessage: engine.probeMessage,
                        processCount: engine.processCount,
                        onToggleSort: { engine.toggleSort() }
                    )

                    Text("占比为估算值，非实测功率。打开 App 后每 2 秒刷新一次。")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal)
                }
                .padding(.vertical, 12)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("发热检查")
            .navigationBarTitleDisplayMode(.inline)
        }
        .onAppear { engine.start() }
        .onDisappear { engine.stop() }
    }
}

// MARK: - 顶部状态卡

struct ThermalCard: View {
    let system: SystemSnapshot

    private var tint: Color {
        switch system.thermalState {
        case .nominal: return .green
        case .fair: return .orange
        case .serious: return .red
        case .critical: return .purple
        @unknown default: return .gray
        }
    }

    private var tempText: String {
        guard let range = system.estimatedTemperature else { return "—" }
        return "约 \(Int(range.lowerBound))–\(Int(range.upperBound))℃"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(system.thermalLabel)
                        .font(.system(size: 34, weight: .semibold, design: .rounded))
                        .foregroundStyle(tint)
                    Text(tempText + "（估）")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Circle()
                    .fill(tint.opacity(0.15))
                    .frame(width: 54, height: 54)
                    .overlay {
                        Image(systemName: "thermometer.medium")
                            .font(.system(size: 24))
                            .foregroundStyle(tint)
                    }
            }

            Divider()

            HStack(alignment: .top, spacing: 10) {
                MetricChip(title: "整机 CPU", value: String(format: "%.0f%%", system.totalCPU * 100))
                Spacer(minLength: 4)
                MetricChip(title: "电量", value: system.batteryLevel < 0 ? "—"
                           : String(format: "%.0f%%", Double(system.batteryLevel) * 100))
                Spacer(minLength: 4)
                MetricChip(title: "屏幕", value: String(format: "%.0f%%", system.screenBrightness * 100))
                Spacer(minLength: 4)
                MetricChip(title: "网络", value: system.isExpensiveNetwork ? "蜂窝" : "Wi-Fi")
            }

            if system.lowPowerMode {
                Label("低电量模式已开启，系统正在降频", systemImage: "battery.25")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .padding(.horizontal)
    }
}

struct MetricChip: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 15, weight: .medium, design: .rounded))
        }
    }
}

// MARK: - 归因排行

struct RankingCard: View {
    let items: [AttributionItem]
    let ascending: Bool
    let canReadOthers: Bool
    let probeMessage: String
    let processCount: Int
    let onToggleSort: () -> Void

    private var sortedItems: [AttributionItem] {
        items.sorted { ascending ? $0.percent < $1.percent : $0.percent > $1.percent }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("发热构成")
                    .font(.headline)
                Spacer()
                Button(action: onToggleSort) {
                    HStack(spacing: 4) {
                        Image(systemName: ascending ? "arrow.up" : "arrow.down")
                        Text(ascending ? "从小到大" : "从大到小")
                    }
                    .font(.caption)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)

            if !canReadOthers {
                WarningBox(text: "当前环境无法读取其他进程，只能看到整机数据。\n\(probeMessage)")
                    .padding(.horizontal, 16)
            }

            if sortedItems.isEmpty {
                Text("正在采样…")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 14)
            } else {
                VStack(spacing: 0) {
                    ForEach(sortedItems) { item in
                        AttributionRow(item: item)
                        if item.id != sortedItems.last?.id {
                            Divider().padding(.leading, 16)
                        }
                    }
                }
                .padding(.bottom, 6)
            }

            if processCount > 0 {
                Text("共扫描 \(processCount) 个进程 · \(probeMessage)")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 12)
            }
        }
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .padding(.horizontal)
    }
}

struct AttributionRow: View {
    let item: AttributionItem

    private var barColor: Color {
        switch item.percent {
        case ..<0.05: return .gray
        case ..<0.15: return .green
        case ..<0.30: return .yellow
        case ..<0.50: return .orange
        default: return .red
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(item.name)
                    .font(.system(size: 15, weight: .medium))
                    .lineLimit(1)

                if item.isRunaway {
                    Text("异常")
                        .font(.system(size: 10, weight: .bold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.red.opacity(0.15))
                        .foregroundStyle(.red)
                        .clipShape(Capsule())
                }

                Spacer(minLength: 8)

                Text(item.percentText)
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(barColor)
                    .monospacedDigit()
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color(.tertiarySystemFill))
                    Capsule()
                        .fill(barColor)
                        .frame(width: max(geo.size.width * min(item.percent, 1), 2))
                }
            }
            .frame(height: 4)

            Text(item.detail)
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
    }
}

struct WarningBox: View {
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .font(.caption)
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.1))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}
