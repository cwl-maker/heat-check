import Foundation
import Combine

/// 一次电池页快照：抓取时刻 + 该时刻各 App 的耗电占比。
/// 与 BatteryStore 的区别：这里保留历史序列，用于做基线和异常增长判断。
struct BatterySnapshot: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var takenAt: Date
    var items: [BatteryUsageItem]
    var source: String          // "shortcut" | "manual" | "legacy"

    /// 按占比从大到小，取前 n 个
    func topItems(_ n: Int) -> [BatteryUsageItem] {
        let sorted = items.sorted { $0.percent > $1.percent }
        return Array(sorted.prefix(n))
    }

    /// 合计占比，用于判断截图是否被截断（正常应接近 100）
    var coverage: Double {
        items.reduce(0) { $0 + $1.percent }
    }
}

/// 快照历史。本地 JSON 持久化，环形保留 120 条（约 10 天高频采样）。
final class SnapshotStore: ObservableObject {

    @Published private(set) var snapshots: [BatterySnapshot] = []

    private let fileURL: URL
    private let maxCount = 120

    /// 最近一次快照
    var latest: BatterySnapshot? { snapshots.first }

    init() {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        fileURL = dir.appendingPathComponent("battery_snapshots.json")
        load()
    }

    // MARK: - 增删

    func append(_ snapshot: BatterySnapshot) {
        // 300 秒内、App 集合完全相同，视为同一次抓取的重复导入
        if let last = snapshots.first,
           abs(snapshot.takenAt.timeIntervalSince(last.takenAt)) < 300,
           Set(snapshot.items.map(\.name)) == Set(last.items.map(\.name)) {
            return
        }

        snapshots.insert(snapshot, at: 0)
        if snapshots.count > maxCount {
            snapshots = Array(snapshots.prefix(maxCount))
        }
        save()
    }

    func delete(_ snapshot: BatterySnapshot) {
        snapshots.removeAll { $0.id == snapshot.id }
        save()
    }

    func clear() {
        snapshots = []
        try? FileManager.default.removeItem(at: fileURL)
    }

    // MARK: - 基线

    struct Baseline {
        var average: Double
        var samples: Int
        var peak: Double
        var days: Int
    }

    /// 某个 App 在过去 days 天内的平均与峰值占比
    func baseline(for name: String, days: Int = 7) -> Baseline? {
        let cutoff = Date().addingTimeInterval(-Double(days) * 86400)
        let values = snapshots
            .filter { $0.takenAt >= cutoff }
            .compactMap { snap in
                snap.items.first(where: { $0.name == name })?.percent
            }
        guard !values.isEmpty else { return nil }
        return Baseline(
            average: values.reduce(0, +) / Double(values.count),
            samples: values.count,
            peak: values.max() ?? 0,
            days: days
        )
    }

    /// 同一 App 最近一次与基线的涨幅（百分点）。没有基线返回 nil。
    func rise(for name: String, days: Int = 8) -> Double? {
        guard let now = latest?.items.first(where: { $0.name == name })?.percent,
              let base = baseline(for: name, days: days) else { return nil }
        return now - base.average
    }

    // MARK: - 持久化

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let list = try? decoder.decode([BatterySnapshot].self, from: data) {
            snapshots = list.sorted { $0.takenAt > $1.takenAt }
        }
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(snapshots) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}
