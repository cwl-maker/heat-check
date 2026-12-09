import Foundation
import Combine

/// 电池页 OCR 结果的本地存储。
/// 每次导入覆盖上一次，保留导入时间以便判断数据新旧。
final class BatteryStore: ObservableObject {

    @Published private(set) var items: [BatteryUsageItem] = []
    @Published private(set) var lastImport: Date?

    private let fileURL: URL
    private let metaURL: URL

    init() {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        fileURL = dir.appendingPathComponent("battery_usage.json")
        metaURL = dir.appendingPathComponent("battery_meta.json")
        load()
    }

    private func load() {
        if let data = try? Data(contentsOf: fileURL) {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            if let list = try? decoder.decode([BatteryUsageItem].self, from: data) {
                items = list.sorted { $0.percent > $1.percent }
            }
        }
        if let data = try? Data(contentsOf: metaURL),
           let text = String(data: data, encoding: .utf8),
           let t = ISO8601DateFormatter().date(from: text) {
            lastImport = t
        }
    }

    func replace(with new: [BatteryUsageItem]) {
        items = new.sorted { $0.percent > $1.percent }
        lastImport = Date()
        save()
    }

    func clear() {
        items = []
        lastImport = nil
        try? FileManager.default.removeItem(at: fileURL)
        try? FileManager.default.removeItem(at: metaURL)
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(items) {
            try? data.write(to: fileURL, options: .atomic)
        }
        if let t = lastImport {
            let text = ISO8601DateFormatter().string(from: t)
            try? text.data(using: .utf8)?.write(to: metaURL, options: .atomic)
        }
    }
}
