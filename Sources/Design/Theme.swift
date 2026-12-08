import SwiftUI

/// 全局视觉常量与语义色。遵循 Apple HIG：
/// 语义色随深浅色自动适配、圆角克制、留白充分。
enum Theme {
    static let cardRadius: CGFloat = 20
    static let heroRadius: CGFloat = 26
    static let hPad: CGFloat = 20
    static let cardPad: CGFloat = 18
}

// MARK: - 热等级配色

extension ProcessInfo.ThermalState {
    var accent: Color {
        switch self {
        case .nominal:  return Color(red: 0.16, green: 0.74, blue: 0.44)
        case .fair:     return Color(red: 0.98, green: 0.66, blue: 0.10)
        case .serious:  return Color(red: 0.97, green: 0.38, blue: 0.18)
        case .critical: return Color(red: 0.78, green: 0.16, blue: 0.50)
        @unknown default: return Color.gray
        }
    }

    var heroGradient: LinearGradient {
        LinearGradient(
            colors: [accent.opacity(0.98), accent.opacity(0.62)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}

// MARK: - 卡片表面

struct CardSurface: ViewModifier {
    var padding: CGFloat = Theme.cardPad

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
    }
}

extension View {
    /// 标准白卡（深色模式下自动变深灰卡）
    func cardSurface(padding: CGFloat = Theme.cardPad) -> some View {
        modifier(CardSurface(padding: padding))
    }
}

// MARK: - 分组标题

struct GroupHeader: View {
    let title: String
    var subtitle: String? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
            if let subtitle {
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            Spacer()
        }
        .padding(.horizontal, 4)
    }
}

// MARK: - 通用数字胶囊

struct MetricTile: View {
    let title: String
    let value: String
    var systemImage: String? = nil
    var tint: Color = .primary

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Text(value)
                .font(.system(size: 17, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - 空状态

struct EmptyStateBox: View {
    let systemImage: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: systemImage)
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(.tertiary)
            Text(title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
            Text(message)
                .font(.caption)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 26)
    }
}
