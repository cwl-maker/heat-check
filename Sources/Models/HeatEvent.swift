import Foundation

/// 一次「发热时段」。由整机 thermalState 抬升触发，
/// 记录当时的可观测环境（CPU、亮度、充电、网络），
/// 用于事后归纳「你手机到底在什么情况下会热」。
struct HeatEvent: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var start: Date
    var end: Date?

    /// 1 = fair（温热） 2 = serious（较热） 3 = critical（过热）
    var level: Int
    var peakCPU: Double          // 0...1
    var avgBrightness: Double    // 0...1
    var wasCharging: Bool
    var cellular: Bool

    var label: String {
        switch level {
        case 1: return "温热"
        case 2: return "较热"
        case 3: return "过热"
        default: return "正常"
        }
    }

    var duration: TimeInterval {
        (end ?? Date()).timeIntervalSince(start)
    }

    var durationText: String {
        let s = Int(duration)
        if s < 60 { return "\(s) 秒" }
        if s < 3600 { return "\(s / 60) 分钟" }
        return String(format: "%.1f 小时", Double(s) / 3600)
    }

    /// 归纳触发条件，给历史页做“原因标签”
    var causeTags: [String] {
        var tags: [String] = []
        if wasCharging { tags.append("充电中") }
        if avgBrightness > 0.6 { tags.append("屏幕偏亮") }
        if peakCPU > 0.5 { tags.append("CPU 高负载") }
        if cellular { tags.append("蜂窝网络") }
        if tags.isEmpty { tags.append("待机/轻负载") }
        return tags
    }

    static func level(of state: ProcessInfo.ThermalState) -> Int {
        switch state {
        case .nominal:  return 0
        case .fair:     return 1
        case .serious:  return 2
        case .critical: return 3
        @unknown default: return 0
        }
    }
}
