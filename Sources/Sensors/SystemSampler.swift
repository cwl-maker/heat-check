import Foundation
import UIKit
import Darwin
import Network

/// 整机层面的一次采样
struct SystemSnapshot {
    var timestamp = Date()

    // 热与电源
    var thermalState: ProcessInfo.ThermalState = .nominal
    var lowPowerMode = false
    var batteryLevel: Float = -1          // 0...1，-1 表示未知
    var batteryState: UIDevice.BatteryState = .unknown

    // 显示
    var screenBrightness: Double = 0      // 0...1

    // 整机 CPU（0...1）
    var totalCPU: Double = 0
    var userCPU: Double = 0
    var systemCPU: Double = 0

    // 网络
    var isExpensiveNetwork = false        // 蜂窝
    var isWiFi = true

    // 估算温度区间
    var estimatedTemperature: ClosedRange<Double>? {
        switch thermalState {
        case .nominal:  return 25...35
        case .fair:     return 35...40
        case .serious:  return 40...45
        case .critical: return 45...50
        @unknown default: return nil
        }
    }

    var thermalLabel: String {
        switch thermalState {
        case .nominal:  return "正常"
        case .fair:     return "温热"
        case .serious:  return "较热"
        case .critical: return "过热"
        @unknown default: return "未知"
        }
    }
}

/// 采集整机信号。全部走公开 API。
final class SystemSampler {

    private var lastCPU: host_cpu_load_info?
    private let monitor = NetworkMonitor()

    init() {
        UIDevice.current.isBatteryMonitoringEnabled = true
        monitor.start()
    }

    func sample() -> SystemSnapshot {
        var s = SystemSnapshot()

        s.thermalState = ProcessInfo.processInfo.thermalState
        s.lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
        s.batteryLevel = UIDevice.current.batteryLevel
        s.batteryState = UIDevice.current.batteryState
        s.screenBrightness = Double(UIScreen.main.brightness)

        let (user, sys, total) = cpuLoad()
        s.userCPU = user
        s.systemCPU = sys
        s.totalCPU = total

        s.isExpensiveNetwork = monitor.isExpensive
        s.isWiFi = monitor.isWiFi

        return s
    }

    // MARK: - 整机 CPU

    private func cpuLoad() -> (user: Double, system: Double, total: Double) {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(
            MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size
        )

        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return (0, 0, 0) }

        defer { lastCPU = info }
        guard let prev = lastCPU else { return (0, 0, 0) }

        let user = Double(info.cpu_ticks.0 &- prev.cpu_ticks.0)
        let system = Double(info.cpu_ticks.1 &- prev.cpu_ticks.1)
        let idle = Double(info.cpu_ticks.2 &- prev.cpu_ticks.2)
        let nice = Double(info.cpu_ticks.3 &- prev.cpu_ticks.3)
        let sum = user + system + idle + nice
        guard sum > 0 else { return (0, 0, 0) }

        return (user / sum, system / sum, (user + system + nice) / sum)
    }
}

// MARK: - 网络类型

final class NetworkMonitor {
    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "net.monitor")

    private(set) var isWiFi = true
    private(set) var isExpensive = false

    func start() {
        monitor.pathUpdateHandler = { [weak self] path in
            self?.isWiFi = path.usesInterfaceType(.wifi)
            self?.isExpensive = path.isExpensive
        }
        monitor.start(queue: queue)
    }
}
