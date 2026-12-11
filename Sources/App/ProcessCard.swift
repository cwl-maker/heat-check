import SwiftUI

// MARK: - 异常诊断卡

struct DiagnosisCard: View {
    let diagnosis: Diagnosis

    private var tint: Color {
        switch diagnosis.severity {
        case .critical: return Color(red: 0.78, green: 0.16, blue: 0.50)
        case .serious:  return Color(red: 0.97, green: 0.38, blue: 0.18)
        case .notice:   return Color(red: 0.98, green: 0.66, blue: 0.10)
        case .ok:       return Color(red: 0.16, green: 0.74, blue: 0.44)
        }
    }

    private var icon: String {
        switch diagnosis.severity {
        case .critical: return "exclamationmark.octagon.fill"
        case .serious:  return "exclamationmark.triangle.fill"
        case .notice:   return "info.circle.fill"
        case .ok:       return "checkmark.seal.fill"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 30, height: 30)
                    .background(tint.opacity(0.14), in: Circle())

                VStack(alignment: .leading, spacing: 3) {
                    Text(diagnosis.headline)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 5) {
                        Text("置信度")
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)
                        Text(diagnosis.confidence)
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(tint)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(tint.opacity(0.13), in: Capsule())
                    }
                }
                Spacer(minLength: 0)
            }

            Text(diagnosis.cause)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if !diagnosis.evidence.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(diagnosis.evidence, id: \.self) { line in
                        HStack(alignment: .top, spacing: 6) {
                            Circle()
                                .fill(tint.opacity(0.55))
                                .frame(width: 3, height: 3)
                                .padding(.top, 6)
                            Text(line)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                    }
                }
            }

            if !diagnosis.alternatives.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("其他可能")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.tertiary)
                    ForEach(diagnosis.alternatives, id: \.self) { line in
                        Text("· " + line)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            if !diagnosis.actions.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    Text("建议")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.tertiary)
                    ForEach(diagnosis.actions, id: \.self) { action in
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: "arrow.turn.down.right")
                                .font(.system(size: 8, weight: .bold))
                                .foregroundStyle(tint)
                                .padding(.top, 3)
                            Text(action)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
        .padding(Theme.cardPad)
        .background(tint.opacity(0.055))
        .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                .stroke(tint.opacity(0.18), lineWidth: 0.8)
        }
    }
}

// MARK: - 进程画像卡

struct ProcessCard: View {
    let snapshot: BatterySnapshot?
    let powerlog: PowerlogReport?
    let historyCount: Int
    let onCapture: () -> Void

    private var displayItems: [BatteryUsageItem] {
        if let report = powerlog, !report.apps.isEmpty {
            return report.apps.prefix(8).map {
                BatteryUsageItem(name: $0.name, percent: $0.percent)
            }
        }
        return snapshot?.topItems(6) ?? []
    }

    private var hasData: Bool { !displayItems.isEmpty }

    private var subtitle: String {
        if let report = powerlog, !report.apps.isEmpty {
            return "Powerlog 实测 · \(report.window_hours) 小时"
        }
        if historyCount > 0 {
            return "\(historyCount) 次历史 · 来自系统电池页"
        }
        return "还没有数据"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
                .padding(.horizontal, Theme.cardPad)

            if hasData {
                list
                footer
            } else {
                emptyState
            }
        }
        .cardSurface(padding: 0)
    }

    // MARK: 头部

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text("进程画像")
                    .font(.headline)
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            Spacer()
            Button(action: onCapture) {
                HStack(spacing: 4) {
                    Image(systemName: "square.and.arrow.down")
                        .font(.system(size: 9, weight: .bold))
                    Text("导入")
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
    }

    // MARK: 列表

    private var list: some View {
        VStack(spacing: 0) {
            ForEach(Array(displayItems.enumerated()), id: \.element.name) { index, item in
                ProcessRow(item: item)
                if index < displayItems.count - 1 {
                    Divider()
                        .padding(.leading, Theme.cardPad)
                }
            }
        }
        .padding(.horizontal, Theme.cardPad)
        .padding(.vertical, 2)
    }

    // MARK: 底部

    private var footer: some View {
        HStack(spacing: 6) {
            Image(systemName: powerlog == nil ? "clock" : "bolt.horizontal.circle")
                .font(.system(size: 9))
                .foregroundStyle(.tertiary)
            Text(footerText)
                .font(.caption2)
                .foregroundStyle(.tertiary)
            Spacer()
            if let report = powerlog, !report.apps.isEmpty {
                Text("合计 \(Int(report.total_mah)) mAh")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, Theme.cardPad)
        .padding(.top, 10)
        .padding(.bottom, Theme.cardPad)
    }

    private var footerText: String {
        if let report = powerlog, !report.apps.isEmpty {
            return "\(report.apps.count) 个 App · \(report.generated_at.replacingOccurrences(of: "T", with: " "))"
        }
        if let snapshot {
            return timeText(snapshot.takenAt)
        }
        return ""
    }

    // MARK: 空状态

    private var emptyState: some View {
        VStack(spacing: 9) {
            Image(systemName: "square.stack.3d.up.slash")
                .font(.system(size: 26, weight: .light))
                .foregroundStyle(.tertiary)
            Text("还没有导入数据")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
            Text("在电脑上跑一次 Powerlog 解析，把生成的 JSON\n放进这个 App，这里会列出每个 App 的真实耗电。\n点右上角「导入」看具体做法。")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
        .padding(.horizontal, Theme.cardPad)
    }

    private func timeText(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "MM-dd HH:mm"
        return f.string(from: date)
    }
}

// MARK: - 单行

struct ProcessRow: View {
    let item: BatteryUsageItem

    private var barColor: Color {
        switch item.percent {
        case ..<5:  return .gray
        case ..<15: return .green
        case ..<30: return .yellow
        case ..<50: return .orange
        default:    return .red
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(item.name)
                    .font(.subheadline)
                    .lineLimit(1)
                Spacer(minLength: 6)
                Text(String(format: "%.0f%%", item.percent))
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(barColor)
            }
            ProgressBar(value: item.percent / 100.0, color: barColor)
        }
        .padding(.vertical, 9)
    }
}
