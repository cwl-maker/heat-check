import Foundation
import Combine

/// 一条归因结果
struct AttributionItem: Identifiable {
    enum Category: String {
        case process = "应用"
        case display = "屏幕"
        case charging = "充电"
        case modem = "网络"
        case systemBase = "系统"
    }

    let id: String
    let name: String
    let percent: Double          // 0...1
    let category: Category
    let detail: String
    var isRunaway: Bool = false

    var percentText: String {
        percent < 0.001 ? "<0.1%" : String(format: "%.1f%%", percent * 100)
    }
}

/// 归因引擎：不做标定实验，用「进程占用 + 经验功率系数」做估算。
/// 系数可以在设置里改，改完立刻重算，用户可以自己调到手感对为止。
struct AttributionEngine {

    struct Weights {
        /// 满亮度屏幕的相对热功率
        var screenAtFullBrightness: Double = 1.6
        /// 有线充电的相对热功率
        var chargingWired: Double = 2.2
        /// 无线充电的额外倍率
        var wirelessMultiplier: Double = 1.35
        /// 蜂窝网络的相对热功率
        var cellular: Double = 0.9
        /// WiFi 的相对热功率
        var wifi: Double = 0.2
        /// 系统基线（内核、驱动、无法归属的部分）
        var systemBaseline: Double = 0.35
    }

    var weights = Weights()

    /// - Parameters:
    ///   - processes: 本次进程快照（cpuPercent 已填好）
    ///   - system: 整机状态
    ///   - runawayPids: 被判定为异常偷跑的 pid
    func compute(processes: [ProcessSample],
                 system: SystemSnapshot,
                 runawayPids: Set<pid_t>) -> [AttributionItem] {

        var items: [AttributionItem] = []

        // 1. SoC 池：所有进程的 CPU 占用之和（100 = 1 核）
        let socTotal = processes.reduce(0.0) { $0 + max($1.cpuPercent, 0) } / 100.0

        // 2. 非进程通道
        let screenPower = weights.screenAtFullBrightness * system.screenBrightness

        var chargingPower = 0.0
        if system.batteryState == .charging {
            chargingPower = weights.chargingWired * weights.wirelessMultiplier
            // 低电量阶段充得更猛，更热
            if system.batteryLevel >= 0 && system.batteryLevel < 0.5 {
                chargingPower *= 1.2
            }
        }

        let modemPower = system.isExpensiveNetwork ? weights.cellular : weights.wifi

        let baseline = weights.systemBaseline

        let total = socTotal + screenPower + chargingPower + modemPower + baseline
        guard total > 0 else { return [] }

        // 3. 进程项：只保留占比 > 0.3% 的，避免列表刷屏
        for p in processes {
            let power = max(p.cpuPercent, 0) / 100.0
            guard power > 0 else { continue }
            let pct = power / total
            guard pct >= 0.003 else { continue }

            var detail = "CPU \(String(format: "%.1f%%", p.cpuPercent))"
            if p.memoryBytes > 0 {
                detail += " · 内存 \(formatBytes(p.memoryBytes))"
            }
            if p.wakeupRate > 5 {
                detail += " · 唤醒 \(Int(p.wakeupRate))/s"
            }

            items.append(AttributionItem(
                id: "pid-\(p.id)",
                name: p.displayName,
                percent: pct,
                category: .process,
                detail: detail,
                isRunaway: runawayPids.contains(p.id)
            ))
        }

        // 4. 非进程项
        if screenPower / total >= 0.003 {
            items.append(AttributionItem(
                id: "chan-display",
                name: "屏幕",
                percent: screenPower / total,
                category: .display,
                detail: "亮度 \(Int(system.screenBrightness * 100))%"
            ))
        }
        if chargingPower / total >= 0.003 {
            items.append(AttributionItem(
                id: "chan-charging",
                name: "充电",
                percent: chargingPower / total,
                category: .charging,
                detail: "电量 \(Int(system.batteryLevel * 100))%"
            ))
        }
        if modemPower / total >= 0.003 {
            items.append(AttributionItem(
                id: "chan-modem",
                name: system.isExpensiveNetwork ? "蜂窝网络" : "无线网络",
                percent: modemPower / total,
                category: .modem,
                detail: system.isExpensiveNetwork ? "移动数据" : "Wi-Fi"
            ))
        }
        if baseline / total >= 0.003 {
            items.append(AttributionItem(
                id: "chan-system",
                name: "系统开销",
                percent: baseline / total,
                category: .systemBase,
                detail: "内核与驱动基线"
            ))
        }

        return items
    }

    private func formatBytes(_ b: UInt64) -> String {
        let mb = Double(b) / 1024 / 1024
        return mb >= 1024 ? String(format: "%.1f GB", mb / 1024)
                          : String(format: "%.0f MB", mb)
    }
}

// MARK: - 偷跑检测

/// 用「进程自己的历史基线」判异常，不依赖任何离线标定。
final class RunawayDetector {

    private struct Baseline {
        var meanCPU: Double = 0
        var samples: Int = 0
        var lastSeen: Date = .distantPast
    }

    private var baselines: [pid_t: Baseline] = [:]

    /// 连续超阈值的计数
    private var strikeCount: [pid_t: Int] = [:]

    private let strikeThreshold = 4      // 连续 4 次采样
    private let multiple = 3.0           // 超过自身均值 3 倍
    private let floorCPU = 8.0           // 且绝对值不低于 8%

    func update(processes: [ProcessSample]) -> Set<pid_t> {
        var runaway = Set<pid_t>()

        for p in processes {
            var b = baselines[p.id] ?? Baseline()

            // 已有足够历史才判定
            if b.samples >= 5 && b.meanCPU > 0.5 {
                let isHigh = p.cpuPercent > max(b.meanCPU * multiple, floorCPU)
                if isHigh {
                    strikeCount[p.id, default: 0] += 1
                    if strikeCount[p.id, default: 0] >= strikeThreshold {
                        runaway.insert(p.id)
                    }
                } else {
                    strikeCount[p.id] = 0
                }
            }

            // 缓慢更新基线，避免把一次峰值永久记进去
            if b.samples == 0 {
                b.meanCPU = p.cpuPercent
            } else {
                b.meanCPU = b.meanCPU * 0.9 + p.cpuPercent * 0.1
            }
            b.samples += 1
            b.lastSeen = Date()
            baselines[p.id] = b
        }

        // 清理已经退出的进程
        let alive = Set(processes.map(\.id))
        baselines = baselines.filter { alive.contains($0.key) }
        strikeCount = strikeCount.filter { alive.contains($0.key) }

        return runaway
    }
}
