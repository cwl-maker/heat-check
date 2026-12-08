import Foundation
import Combine
import UIKit

/// 采样调度 + 状态持有。UI 只读 @Published 字段。
final class MonitorEngine: ObservableObject {

    @Published var items: [AttributionItem] = []
    @Published var system = SystemSnapshot()
    @Published var processCount = 0
    @Published var probeMessage = ""
    @Published var canReadOthers = false
    @Published var ascending = true

    private let sampler = ProcessSampler()
    private let sysSampler = SystemSampler()
    private let detector = RunawayDetector()
    private var engine = AttributionEngine()

    private let queue = DispatchQueue(label: "heat.monitor", qos: .userInitiated)
    private var prev: [pid_t: (cpu: UInt64, wake: UInt64, disk: UInt64)] = [:]
    private var prevTime: Date?
    private var timer: Timer?
    private var busy = false

    func start() {
        sampler.probe()
        probeMessage = sampler.probeMessage
        canReadOthers = sampler.canReadOthers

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
    }

    func toggleSort() { ascending.toggle() }

    // MARK: - 一轮采样

    private func tick() {
        let sys = sysSampler.sample()
        system = sys

        queue.async { [weak self] in
            guard let self, !self.busy else { return }
            self.busy = true
            defer { self.busy = false }

            var procs = self.sampler.snapshot()
            let now = Date()
            let dt = max(now.timeIntervalSince(self.prevTime ?? now), 0.1)

            for i in procs.indices {
                let p = procs[i]
                guard let old = self.prev[p.id] else { continue }
                let dCPU = p.cpuNanos > old.cpu ? p.cpuNanos - old.cpu : 0
                let dWake = p.wakeups > old.wake ? p.wakeups - old.wake : 0
                let dDisk = p.diskWriteBytes > old.disk ? p.diskWriteBytes - old.disk : 0

                // 100 = 占满 1 个核心
                procs[i].cpuPercent = Double(dCPU) / (dt * 1_000_000_000) * 100
                procs[i].wakeupRate = Double(dWake) / dt
                procs[i].diskWriteRate = Double(dDisk) / dt
            }

            self.prev = Dictionary(
                procs.map { ($0.id, (cpu: $0.cpuNanos, wake: $0.wakeups, disk: $0.diskWriteBytes)) },
                uniquingKeysWith: { a, _ in a }
            )
            self.prevTime = now

            let runaway = self.detector.update(processes: procs)
            let result = self.engine.compute(processes: procs, system: sys, runawayPids: runaway)

            DispatchQueue.main.async {
                self.items = result
                self.processCount = procs.count
            }
        }
    }
}
