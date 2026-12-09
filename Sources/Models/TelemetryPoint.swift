import Foundation

/// 一次轻量采样点，用于画实时曲线。
/// 每 10 秒记录一个，环形保留最近 2 小时（720 个）。
struct TelemetryPoint: Identifiable, Codable {
    var id: UUID = UUID()
    var time: Date
    var cpu: Double          // 0...1
    var level: Int           // 0...3
    var brightness: Double   // 0...1
}
