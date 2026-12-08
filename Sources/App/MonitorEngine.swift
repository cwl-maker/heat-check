import Foundation
import Combine
import UIKit

/// 采样调度 + 状态持有 + 发热事件生成。
/// UI 只读 @Published 字段，每 2 秒刷新一次。
final class MonitorEngine: ObservableObject {

    // MARK: - 输出

    @Published var system = SystemSnapshot()
    @Published var items: [AttributionItem] = []
    @Published var ascending = true
    @Published var cpuBaseline: Double = 0
    @Published var anomaly = false
    @Published var lastUpdate = Date()

    let store: EventStore

    // MARK: - 内部

    private let sysSampler = SystemSampler()
    private var attribution = AttributionEngine()
    private var timer: Timer?

    /// 最近 60 次整机 CPU（约 2 分钟），用于算自身基线与判异常
    private var cpuHistory: [Double] = []

    /// 当前正在累积的发热时段
    private var currentEvent: HeatEvent?

    init(store: EventStore) {
        self.store = store
    }

    // MARK: - 生命周期

    func start() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            self?.tick()
        }
        if let timer { RunLoop.main.add(timer, forMode: .common) }
        tick()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        closeCurrentEvent()
        store.flush()
    }

    func toggleSort() {
        ascending.toggle()
    }

    // MARK: - 一轮采样

    private func tick() {
        let sys = sysSampler.sample()
        system = sys
        lastUpdate = Date()

        // 自身基线（滚动 2 分钟）
        cpuHistory.append(sys.totalCPU)
        if cpuHistory.count > 60 { cpuHistory.removeFirst() }
        let avg = cpuHistory.reduce(0, +) / Double(max(cpuHistory.count, 1))
        cpuBaseline = avg

        // 异常判定：明显高于平时，且不是充电导致的正常升温
        let high = sys.totalCPU > max(avg * 1.8, 0.55)
        anomaly = high && sys.batteryState != .charging && sys.thermalState != .nominal

        // 归因
        items = attribution.compute(system: sys, anomaly: anomaly)

        // 事件记录
        trackEvent(sys)
    }

    // MARK: - 发热时段

    private func trackEvent(_ sys: SystemSnapshot) {
        let level = HeatEvent.level(of: sys.thermalState)

        if level >= 1 {
            if var ev = currentEvent {
                // 等级可能继续爬升
                ev.level = max(ev.level, level)
                ev.peakCPU = max(ev.peakCPU, sys.totalCPU)
                ev.avgBrightness = (ev.avgBrightness + sys.screenBrightness) / 2
                ev.wasCharging = ev.wasCharging || (sys.batteryState == .charging)
                ev.cellular = ev.cellular || sys.isExpensiveNetwork
                ev.end = Date()
                store.update(ev)
                currentEvent = ev
            } else {
                let ev = HeatEvent(
                    start: Date(),
                    end: Date(),
                    level: level,
                    peakCPU: sys.totalCPU,
                    avgBrightness: sys.screenBrightness,
                    wasCharging: sys.batteryState == .charging,
                    cellular: sys.isExpensiveNetwork
                )
                currentEvent = ev
                store.append(ev)
            }
        } else {
            closeCurrentEvent()
        }
    }

    private func closeCurrentEvent() {
        guard var ev = currentEvent else { return }
        ev.end = Date()
        // 太短（不足 10 秒）的瞬时抖动不保留，避免列表噪音
        if ev.duration < 10 {
            store.delete(ev)
        } else {
            store.update(ev)
        }
        currentEvent = nil
    }
}
