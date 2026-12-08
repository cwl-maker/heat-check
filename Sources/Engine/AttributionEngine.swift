import Foundation

/// 一条归因结果
struct AttributionItem: Identifiable {
    enum Category: String {
        case software   = "软件"
        case display    = "屏幕"
        case charging   = "充电"
        case modem      = "网络"
        case systemBase = "系统"
    }

    let id: String
    let name: String
    let percent: Double          // 0...1
    let category: Category
    let detail: String
    var isAnomaly: Bool = false

    var percentText: String {
        percent < 0.001 ? "<0.1%" : String(format: "%.1f%%", percent * 100)
    }

    var iconName: String {
        switch category {
        case .software:   return "cpu"
        case .display:    return "sun.max.fill"
        case .charging:   return "bolt.fill"
        case .modem:      return "wifi"
        case .systemBase: return "gearshape.fill"
        }
    }
}

/// 归因引擎（v3）。
///
/// 现实约束：iOS 沙盒不允许第三方 App 枚举其他进程，
/// 因此「逐 App 拆分」在本机不可行。这里改为**整机层面的五通道拆分**：
///   1. 软件负载：整机 CPU 占用（所有 App + 后台进程的合计）
///   2. 屏幕：亮度线性映射
///   3. 充电：充电状态 + 低电量加成
///   4. 网络：Wi-Fi / 蜂窝
///   5. 系统基线：内核、驱动、无法归属的固定开销
///
/// 系数是可调的相对热功率，不是实测瓦数；算法目标是把"谁是主要热源"排对。
struct AttributionEngine {

    struct Weights {
        var screenAtFullBrightness: Double = 1.6
        var chargingWired: Double = 2.2
        var cellular: Double = 0.9
        var wifi: Double = 0.2
        var systemBaseline: Double = 0.35
        /// 整机 CPU 100% 时的相对热功率
        var cpuFullLoad: Double = 2.6
    }

    var weights = Weights()

    func compute(system: SystemSnapshot, anomaly: Bool) -> [AttributionItem] {
        var items: [AttributionItem] = []

        // ── 五通道原始功率 ──
        let screen = weights.screenAtFullBrightness * max(system.screenBrightness, 0)

        var charging = 0.0
        if system.batteryState == .charging {
            charging = weights.chargingWired
            if system.batteryLevel >= 0 && system.batteryLevel < 0.5 {
                charging *= 1.2
            }
        }

        let modem = system.isExpensiveNetwork ? weights.cellular : weights.wifi

        // CPU 里扣掉约 12% 的系统恒定底盘，避免空载时"软件"仍然很大
        let software = weights.cpuFullLoad * max(system.totalCPU - 0.12, 0)

        let baseline = weights.systemBaseline

        let total = screen + charging + modem + software + baseline
        guard total > 0 else { return [] }

        // ── 软件负载 ──
        if software / total >= 0.003 {
            let detail: String
            if anomaly {
                detail = String(format: "整机 CPU %.0f%%，显著高于平时，疑似后台异常", system.totalCPU * 100)
            } else {
                detail = String(format: "整机 CPU %.0f%%，所有 App 与后台的合计", system.totalCPU * 100)
            }
            items.append(AttributionItem(
                id: "ch-software",
                name: "软件负载",
                percent: software / total,
                category: .software,
                detail: detail,
                isAnomaly: anomaly
            ))
        }

        // ── 屏幕 ──
        if screen / total >= 0.003 {
            items.append(AttributionItem(
                id: "ch-display",
                name: "屏幕",
                percent: screen / total,
                category: .display,
                detail: String(format: "亮度 %.0f%%", system.screenBrightness * 100)
            ))
        }

        // ── 充电 ──
        if charging / total >= 0.003 {
            var detail = String(format: "电量 %.0f%%", max(system.batteryLevel, 0) * 100)
            if system.batteryLevel >= 0 && system.batteryLevel < 0.5 {
                detail += "，低电量阶段充电功率更高"
            }
            items.append(AttributionItem(
                id: "ch-charging",
                name: "充电",
                percent: charging / total,
                category: .charging,
                detail: detail
            ))
        }

        // ── 网络 ──
        if modem / total >= 0.003 {
            items.append(AttributionItem(
                id: "ch-modem",
                name: system.isExpensiveNetwork ? "蜂窝网络" : "无线网络",
                percent: modem / total,
                category: .modem,
                detail: system.isExpensiveNetwork ? "移动数据，射频功耗更高" : "Wi-Fi 连接"
            ))
        }

        // ── 系统基线 ──
        if baseline / total >= 0.003 {
            items.append(AttributionItem(
                id: "ch-system",
                name: "系统开销",
                percent: baseline / total,
                category: .systemBase,
                detail: "内核、驱动与无法归属的固定开销"
            ))
        }

        return items
    }
}
