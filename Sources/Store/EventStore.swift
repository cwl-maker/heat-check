import Foundation
import Combine

/// 发热事件的本地持久化。存 Documents/heat_events.json，
/// 上限 300 条，超出丢弃最旧的。
final class EventStore: ObservableObject {

    @Published private(set) var events: [HeatEvent] = []

    private let fileURL: URL
    private let maxCount = 300
    private var lastSave = Date.distantPast

    init() {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        fileURL = dir.appendingPathComponent("heat_events.json")
        load()
    }

    // MARK: - 读写

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        let decoder = JSONDecoder()
        // 必须与 save() 的 .iso8601 保持一致，否则解码失败、记录全部丢失
        decoder.dateDecodingStrategy = .iso8601
        guard let list = try? decoder.decode([HeatEvent].self, from: data) else { return }
        events = list.sorted { $0.start > $1.start }
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(events) else { return }
        try? data.write(to: fileURL, options: .atomic)
        lastSave = Date()
    }

    /// 节流保存：高频更新时最多每 10 秒落一次盘，避免写放大
    private func saveThrottled() {
        if Date().timeIntervalSince(lastSave) > 10 { save() }
    }

    // MARK: - 对外

    func append(_ event: HeatEvent) {
        events.insert(event, at: 0)
        if events.count > maxCount {
            events = Array(events.prefix(maxCount))
        }
        save()
    }

    /// 更新事件（内存立即生效，落盘节流）
    func update(_ event: HeatEvent) {
        guard let i = events.firstIndex(where: { $0.id == event.id }) else { return }
        events[i] = event
        saveThrottled()
    }

    /// 强制落盘，退出前调用
    func flush() {
        save()
    }

    func delete(_ event: HeatEvent) {
        events.removeAll { $0.id == event.id }
        save()
    }

    func clearAll() {
        events.removeAll()
        save()
    }

    // MARK: - 统计

    /// 今日事件
    var todayEvents: [HeatEvent] {
        let cal = Calendar.current
        return events.filter { cal.isDateInToday($0.start) }
    }

    /// 最近 7 天按小时的「发热强度」分布，用于画热力条（0...23 时）
    func hourlyHeatLast7Days() -> [Double] {
        var bins = [Double](repeating: 0, count: 24)
        let cal = Calendar.current
        let cutoff = Date().addingTimeInterval(-7 * 24 * 3600)
        for e in events where e.start > cutoff {
            let h = cal.component(.hour, from: e.start)
            bins[h] += max(Double(e.level), 0.5)
        }
        let peak = bins.max() ?? 0
        guard peak > 0 else { return bins }
        return bins.map { $0 / peak }
    }

    struct CauseCount: Identifiable {
        let id = UUID()
        let name: String
        let count: Int
    }

    /// 最常出现的触发组合
    func topCauses(limit: Int = 3) -> [CauseCount] {
        var counter: [String: Int] = [:]
        for e in events {
            for t in e.causeTags { counter[t, default: 0] += 1 }
        }
        return counter.sorted { $0.value > $1.value }
            .prefix(limit)
            .map { CauseCount(name: $0.key, count: $0.value) }
    }
}
