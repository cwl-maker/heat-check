import SwiftUI

// MARK: - 首页：实时监测 + 归因

struct DashboardView: View {
    @ObservedObject var engine: MonitorEngine

    private var sortedItems: [AttributionItem] {
        engine.items.sorted {
            engine.ascending ? $0.percent < $1.percent : $0.percent > $1.percent
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    HeroCard(system: engine.system)

                    if engine.anomaly {
                        AnomalyBanner()
                    }

                    InsightCard(
                        system: engine.system,
                        items: engine.items,
                        anomaly: engine.anomaly
                    )

                    AttributionCard(
                        items: sortedItems,
                        ascending: engine.ascending,
                        onToggle: { engine.toggleSort() }
                    )

                    Text("占比是相对热功率估算，不是实测瓦数。每 2 秒刷新一次。")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 28)
                        .padding(.bottom, 10)
                }
                .padding(.horizontal, Theme.hPad)
                .padding(.top, 6)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("发热检查")
            .navigationBarTitleDisplayMode(.large)
        }
    }
}

// MARK: - 顶部主卡

struct HeroCard: View {
    let system: SystemSnapshot

    private var tempText: String {
        guard let r = system.estimatedTemperature else { return "温度未知" }
        return "约 \(Int(r.lowerBound))–\(Int(r.upperBound))°C"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(system.thermalLabel)
                        .font(.system(size: 42, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    Text(tempText)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white.opacity(0.82))
                }
                Spacer()
                Image(systemName: "thermometer.medium")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 58, height: 58)
                    .background(Color.white.opacity(0.18), in: Circle())
            }

            HStack(spacing: 0) {
                heroMetric("CPU", String(format: "%.0f%%", system.totalCPU * 100))
                heroDivider
                heroMetric("电量", system.batteryLevel < 0 ? "—" : String(format: "%.0f%%", Double(system.batteryLevel) * 100))
                heroDivider
                heroMetric("亮度", String(format: "%.0f%%", system.screenBrightness * 100))
                heroDivider
                heroMetric("网络", system.isExpensiveNetwork ? "蜂窝" : "Wi-Fi")
            }
        }
        .padding(20)
        .background(system.thermalState.heroGradient)
        .clipShape(RoundedRectangle(cornerRadius: Theme.heroRadius, style: .continuous))
        .shadow(color: system.thermalState.accent.opacity(0.28), radius: 16, x: 0, y: 8)
    }

    private var heroDivider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.20))
            .frame(width: 1, height: 26)
            .padding(.horizontal, 10)
    }

    private func heroMetric(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.70))
            Text(value)
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - 异常横幅

struct AnomalyBanner: View {
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.subheadline)
                .foregroundStyle(.orange)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 3) {
                Text("检测到异常活跃")
                    .font(.subheadline.weight(.semibold))
                Text("整机 CPU 明显高于你的日常水平，且当前不在充电。可能有 App 在后台持续运行。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(Color.orange.opacity(0.12))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

// MARK: - 一句话结论

struct InsightCard: View {
    let system: SystemSnapshot
    let items: [AttributionItem]
    let anomaly: Bool

    private var text: String {
        guard let top = items.max(by: { $0.percent < $1.percent }) else {
            return "正在采样…"
        }
        if anomaly {
            return "当前主要热源是「\(top.name)」，但 CPU 明显高于平时，建议检查是否有 App 在后台活动。"
        }
        switch system.thermalState {
        case .nominal:
            return "温度正常。主要热源是「\(top.name)」，属于日常水平。"
        case .fair:
            return "轻微温热。主要热源是「\(top.name)」，在正常范围内。"
        case .serious:
            return "偏热。主要热源是「\(top.name)」，建议暂停高负载操作或调低屏幕亮度。"
        case .critical:
            return "过热。主要热源是「\(top.name)」，建议立刻停止使用、让手机散热。"
        @unknown default:
            return "当前主要热源是「\(top.name)」。"
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "lightbulb.fill")
                .font(.subheadline)
                .foregroundStyle(system.thermalState.accent)
                .padding(.top, 1)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .cardSurface()
    }
}

// MARK: - 归因卡

struct AttributionCard: View {
    let items: [AttributionItem]
    let ascending: Bool
    let onToggle: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("发热构成")
                        .font(.headline)
                    Text("相对占比，非实测瓦数")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                Spacer()
                Button(action: onToggle) {
                    HStack(spacing: 3) {
                        Image(systemName: ascending ? "arrow.up" : "arrow.down")
                            .font(.system(size: 9, weight: .bold))
                        Text(ascending ? "从小到大" : "从大到小")
                            .font(.caption.weight(.medium))
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color(.tertiarySystemFill), in: Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, Theme.cardPad)
            .padding(.top, Theme.cardPad)
            .padding(.bottom, 12)

            Divider()
                .padding(.horizontal, Theme.cardPad)

            VStack(spacing: 0) {
                ForEach(items) { item in
                    AttributionRow(item: item)
                    if item.id != items.last?.id {
                        Divider()
                            .padding(.leading, Theme.cardPad)
                    }
                }
            }
            .padding(.horizontal, Theme.cardPad)
            .padding(.vertical, 4)
            .padding(.bottom, 6)
        }
        .cardSurface(padding: 0)
    }
}

struct AttributionRow: View {
    let item: AttributionItem

    private var barColor: Color {
        switch item.percent {
        case ..<0.08: return .gray
        case ..<0.20: return .green
        case ..<0.35: return .yellow
        case ..<0.55: return .orange
        default: return .red
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Image(systemName: item.iconName)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(barColor)
                    .frame(width: 20, height: 20)
                    .background(barColor.opacity(0.12), in: Circle())

                Text(item.name)
                    .font(.subheadline.weight(.medium))

                if item.isAnomaly {
                    Text("异常")
                        .font(.system(size: 10, weight: .bold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.red.opacity(0.13), in: Capsule())
                        .foregroundStyle(.red)
                }

                Spacer(minLength: 6)

                Text(item.percentText)
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(barColor)
            }

            ProgressBar(value: item.percent, color: barColor)

            Text(item.detail)
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 10)
    }
}

struct ProgressBar: View {
    let value: Double
    let color: Color

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color(.tertiarySystemFill))
                Capsule()
                    .fill(color)
                    .frame(width: max(geo.size.width * min(max(value, 0), 1), 3))
            }
        }
        .frame(height: 5)
    }
}
