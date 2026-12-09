import Foundation
import Combine
import UIKit
import BackgroundTasks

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

    /// 实时曲线数据，环形保留 720 点（约 2 小时）
    @Published var telemetry: [TelemetryPoint] = []

    let store: EventStore

    // MARK: - 内部

    private let sysSampler = SystemSampler()
    private var attribution = AttributionEngine()
    private let insights = InsightEngine()
    private var timer: Timer?

    private var cpuHistory: [Double] = []
    private var currentEvent: HeatEvent?
    private var lastTelemetry = Date.distantPast

    static let refreshTaskID = "com.hotcheck.app.refresh"
    private static var backgroundRegistered = false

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
        scheduleBackground()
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

        // 曲线：每 10 秒一个点
        if Date().timeIntervalSince(lastTelemetry) >= 10 {
            lastTelemetry = Date()
            telemetry.append(TelemetryPoint(
                time: Date(),
                cpu: sys.totalCPU,
                level: HeatEvent.level(of: sys.thermalState),
                brightness: sys.screenBrightness
            ))
            if telemetry.count > 720 {
                telemetry.removeFirst(telemetry.count - 720)
            }
        }

        // 事件记录
        trackEvent(sys)
    }

    // MARK: - 发热时段

    private func trackEvent(_ sys: SystemSnapshot) {
        let level = HeatEvent.level(of: sys.thermalState)

        if level >= 1 {
            if var ev = currentEvent {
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
        // 不足 10 秒的瞬时抖动不保留
        if ev.duration < 10 {
            store.delete(ev)
        } else {
            store.update(ev)
        }
        currentEvent = nil
    }

    // MARK: - 学习与建议（供 UI 调用）

    func currentAdvice() -> [Insight] {
        insights.advise(system: system, anomaly: anomaly)
    }

    func learnings(battery: [BatteryUsageItem]) -> [Insight] {
        insights.learn(events: store.events, battery: battery)
    }

    // MARK: - 后台刷新

    /// 必须在 App 启动完成前调用（App.init 里）
    static func registerBackground() {
        guard !backgroundRegistered else { return }
        backgroundRegistered = true
        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: refreshTaskID,
            using: nil
        ) { task in
            guard let refresh = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            BackgroundProbe.run(task: refresh)
        }
    }

    /// 安排下一次后台刷新。系统只保证「不早于」，实际时间由系统决定。
    private func scheduleBackground() {
        let request = BGAppRefreshTaskRequest(identifier: Self.refreshTaskID)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }
}

// MARK: - 后台单次采样

/// 后台唤醒时执行一次轻量采样：只读热状态与充电状态，
/// 发现温度升高就补记一条事件，然后直接写文件（不经过 UI 对象）。
enum BackgroundProbe {

    static func run(task: BGAppRefreshTask) {
        scheduleNext()

        let state = ProcessInfo.processInfo.thermalState
        let level = HeatEvent.level(of: state)

        if level >= 1 {
            UIDevice.current.isBatteryMonitoringEnabled = true
            let charging = UIDevice.current.batteryState == .charging
            let ev = HeatEvent(
                start: Date().addingTimeInterval(-30),
                end: Date(),
                level: level,
                peakCPU: 0,
                avgBrightness: Double(UIScreen.main.brightness),
                wasCharging: charging,
                cellular: false
            )
            appendDirectly(ev)
        }

        task.setTaskCompleted(success: true)
    }

    private static func scheduleNext() {
        let request = BGAppRefreshTaskRequest(identifier: MonitorEngine.refreshTaskID)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }

    /// 直接写 JSON，避免在后台线程创建 ObservableObject
    private static func appendDirectly(_ ev: HeatEvent) {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let url = dir.appendingPathComponent("heat_events.json")

        var list: [HeatEvent] = []
        if let data = try? Data(contentsOf: url) {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            if let l = try? decoder.decode([HeatEvent].self, from: data) {
                list = l
            }
        }
        list.insert(ev, at: 0)
        if list.count > 300 { list = Array(list.prefix(300)) }

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(list) {
            try? data.write(to: url, options: .atomic)
        }
    }
}
