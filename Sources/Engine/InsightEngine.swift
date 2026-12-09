import Foundation
import SwiftUI

/// 一条结论或建议
struct Insight: Identifiable {
    let id = UUID()
    let icon: String
    let tint: Color
    let title: String
    let body: String
}

/// 学习引擎 + 建议引擎。
/// 全部是规则与统计，不做机器学习，结论可解释、可追溯。
struct InsightEngine {

    // MARK: - 长期学习：从历史事件里找规律

    func learn(events: [HeatEvent], battery: [BatteryUsageItem]) -> [Insight] {
        guard events.count >= 3 else {
            return [Insight(
                icon: "hourglass",
                tint: .secondary,
                title: "还在积累数据",
                body: "再用几天，这里会总结出你的发热规律。目前只有 \(events.count) 条记录。"
            )]
        }

        var result: [Insight] = []
        let total = Double(events.count)

        // 充电
        let charging = events.filter { $0.wasCharging }.count
        if Double(charging) / total > 0.6 {
            result.append(Insight(
                icon: "bolt.fill",
                tint: .orange,
                title: "充电是主要热源",
                body: "\(events.count) 次发热里有 \(charging) 次发生在充电时。锂电池快充本身就会发热，充到 80% 后功率会自然下降。"
            ))
        }

        // 高 CPU
        let highCPU = events.filter { $0.peakCPU > 0.5 }.count
        if Double(highCPU) / total > 0.5 {
            result.append(Insight(
                icon: "cpu",
                tint: .red,
                title: "高负载引起",
                body: "\(highCPU) 次发热时整机 CPU 超过 50%，通常对应游戏、视频、导航这类持续运算。"
            ))
        }

        // 亮度
        let bright = events.filter { $0.avgBrightness > 0.6 }.count
        if Double(bright) / total > 0.5 {
            result.append(Insight(
                icon: "sun.max.fill",
                tint: .yellow,
                title: "屏幕亮度贡献明显",
                body: "\(bright) 次发热时亮度高于 60%。开自动亮度、或手动压到 50% 以下，能直接减少一部分热。"
            ))
        }

        // 蜂窝
        let cellular = events.filter { $0.cellular }.count
        if Double(cellular) / total > 0.5 {
            result.append(Insight(
                icon: "antenna.radiowaves.left.and.right",
                tint: .blue,
                title: "移动数据更容易热",
                body: "\(cellular) 次发热发生在蜂窝网络下。射频功放比 Wi-Fi 费电，能连 Wi-Fi 时优先连。"
            ))
        }

        // 可疑 App：电池页占比最高者
        if let top = battery.first, top.percent >= 20 {
            result.append(Insight(
                icon: "app.badge",
                tint: .purple,
                title: "重点关注：\(top.name)",
                body: "电池页显示它占了 \(Int(top.percent))% 的耗电。如果它也是你发热时段常用的 App，很可能就是主因。"
            ))
        }

        if result.isEmpty {
            result.append(Insight(
                icon: "checkmark.seal.fill",
                tint: .green,
                title: "没有集中的触发条件",
                body: "\(events.count) 次发热的条件比较分散，没有单一主因，属于正常波动范围。"
            ))
        }

        return result
    }

    // MARK: - 即时建议：根据当前状态给动作

    func advise(system: SystemSnapshot, anomaly: Bool) -> [Insight] {
        var result: [Insight] = []

        if system.thermalState == .critical {
            return [Insight(
                icon: "exclamationmark.octagon.fill",
                tint: .red,
                title: "立即停止使用",
                body: "手机已经过热。放到阴凉通风处，取下保护壳，不要继续充电或玩游戏。"
            )]
        }

        if system.thermalState == .serious {
            result.append(Insight(
                icon: "pause.circle.fill",
                tint: .orange,
                title: "暂停两分钟",
                body: "温度偏高。锁屏放下手机，让它自然散热，比边充边用更有效。"
            ))
        }

        if system.batteryState == .charging && system.batteryLevel >= 0 && system.batteryLevel < 0.5 {
            result.append(Insight(
                icon: "bolt.fill",
                tint: .orange,
                title: "低电量快充会发热",
                body: "这是正常现象，充到 80% 后功率会自动降低。想凉一点可以取下手机壳。"
            ))
        }

        if system.screenBrightness > 0.8 {
            result.append(Insight(
                icon: "sun.max.fill",
                tint: .yellow,
                title: "调低屏幕亮度",
                body: "当前亮度 \(Int(system.screenBrightness * 100))%，屏幕是持续热源。压到 50% 以下会有明显改善。"
            ))
        }

        if system.totalCPU > 0.6 && system.batteryState != .charging {
            result.append(Insight(
                icon: "cpu",
                tint: .red,
                title: "有程序在大量占用 CPU",
                body: "整机 CPU \(Int(system.totalCPU * 100))%。上滑打开多任务界面，关掉暂时不用的 App。"
            ))
        }

        if anomaly {
            result.append(Insight(
                icon: "exclamationmark.triangle.fill",
                tint: .orange,
                title: "疑似后台异常",
                body: "CPU 明显高于你的日常水平，且不在充电。检查是否有 App 在后台持续定位、下载或播放。"
            ))
        }

        if system.isExpensiveNetwork && system.totalCPU > 0.4 {
            result.append(Insight(
                icon: "wifi",
                tint: .blue,
                title: "切换到 Wi-Fi",
                body: "移动数据下射频功耗更高。附近有 Wi-Fi 时切换过去，能减少一部分发热。"
            ))
        }

        if result.isEmpty {
            result.append(Insight(
                icon: "checkmark.circle.fill",
                tint: .green,
                title: "当前状态良好",
                body: "温度在正常范围，没有需要处理的异常。"
            ))
        }

        return result
    }
}
