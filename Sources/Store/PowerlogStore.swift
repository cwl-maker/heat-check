import Foundation
import Combine

/// 电脑端 Powerlog 工具导出的报告结构。
/// 字段名与 Python 脚本输出的 JSON 保持一致（snake_case）。
struct PowerlogReport: Codable {

    struct App: Codable, Identifiable {
        var node: Int
        var bundle: String?
        var name: String
        var energy_mah: Double
        var percent: Double

        var id: String {
            (bundle ?? name) + "#\(node)"
        }
    }

    var generated_at: String
    var window_hours: Int
    var source: String
    var total_mah: Double
    var apps: [App]
}

/// 读取 Documents/powerlog.json。
/// 文件由电脑端 tools/powerlog_report.py 生成，通过 iTunes 文件共享放进 App。
final class PowerlogStore: ObservableObject {

    @Published private(set) var report: PowerlogReport?
    @Published private(set) var lastLoad: Date?
    @Published private(set) var loadError: String?

    private let fileURL: URL

    init() {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        fileURL = dir.appendingPathComponent("powerlog.json")
        load()
    }

    func load() {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return
        }
        do {
            let data = try Data(contentsOf: fileURL)
            let decoder = JSONDecoder()
            let parsed = try decoder.decode(PowerlogReport.self, from: data)
            report = parsed
            lastLoad = (try? fileURL.resourceValues(forKeys: [.contentModificationDateKey]))?
                .contentModificationDate
            loadError = nil
        } catch {
            loadError = "文件解析失败：\(error.localizedDescription)"
        }
    }

    /// 把报告转成和电池页一致的行模型，复用现有 UI
    var asUsageItems: [BatteryUsageItem] {
        guard let report else { return [] }
        return report.apps.map {
            BatteryUsageItem(name: $0.name, percent: $0.percent)
        }
    }
}
