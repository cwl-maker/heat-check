import Foundation
import UIKit
import Vision

/// 从「设置 → 电池」截图里 OCR 出来的单条 App 耗电
struct BatteryUsageItem: Identifiable, Equatable, Codable {
    var id: UUID = UUID()
    var name: String
    var percent: Double      // 0...100
    var importedAt: Date = Date()
}

/// 电池页截图识别。
/// 只依赖 Vision 公开框架，不联网、不上传，全部在设备本地完成。
enum BatteryOCR {

    static func recognize(image: UIImage) async -> [BatteryUsageItem] {
        guard let cgImage = image.cgImage else { return [] }
        return await withCheckedContinuation { (cont: CheckedContinuation<[BatteryUsageItem], Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                let items = recognizeSync(cgImage: cgImage)
                cont.resume(returning: items)
            }
        }
    }

    // MARK: - 同步识别

    private static func recognizeSync(cgImage: CGImage) -> [BatteryUsageItem] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.usesLanguageCorrection = true

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return []
        }

        guard let observations = request.results as? [VNRecognizedTextObservation] else {
            return []
        }

        // 按纵向位置排序，保证「App 名」和它下方的「百分比」能按视觉顺序拼起来
        let sorted = observations.sorted { $0.boundingBox.midY > $1.boundingBox.midY }

        var lines: [String] = []
        for obs in sorted {
            guard let top = obs.topCandidates(1).first else { continue }
            let text = top.string.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { lines.append(text) }
        }

        var items = parseSingleLine(lines: lines)
        if items.isEmpty {
            items = parseSplitLines(lines: lines)
        }
        return dedupe(items)
    }

    // MARK: - 形态一：一行内同时有 App 名与百分比
    // 例：「微信   45%」

    private static func parseSingleLine(lines: [String]) -> [BatteryUsageItem] {
        let pattern = #"^\s*(.+?)\s+(\d{1,3})\s*%\s*$"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }

        var result: [BatteryUsageItem] = []
        for line in lines {
            let ns = line as NSString
            let range = NSRange(location: 0, length: ns.length)
            guard let m = regex.firstMatch(in: line, range: range),
                  m.numberOfRanges == 3 else { continue }

            let name = ns.substring(with: m.range(at: 1))
                .trimmingCharacters(in: .whitespaces)
            let pctText = ns.substring(with: m.range(at: 2))
            guard let pct = Double(pctText), pct > 0, pct <= 100 else { continue }
            guard isPlausibleAppName(name) else { continue }

            result.append(BatteryUsageItem(name: name, percent: pct))
        }
        return result
    }

    // MARK: - 形态二：App 名与百分比被拆成两行
    // OCR 在图标较大时经常这样切分

    private static func parseSplitLines(lines: [String]) -> [BatteryUsageItem] {
        var result: [BatteryUsageItem] = []
        let pctOnly = #"^(\d{1,3})\s*%\s*$"#

        for i in 0..<lines.count {
            let line = lines[i]
            let ns = line as NSString
            let range = NSRange(location: 0, length: ns.length)
            guard let regex = try? NSRegularExpression(pattern: pctOnly),
                  let m = regex.firstMatch(in: line, range: range),
                  m.numberOfRanges == 2 else { continue }

            let pctText = ns.substring(with: m.range(at: 1))
            guard let pct = Double(pctText), pct > 0, pct <= 100 else { continue }

            // 往上找最近的一条「看起来像 App 名」的行
            var name: String?
            var j = i - 1
            while j >= 0 && j >= i - 2 {
                let candidate = lines[j].trimmingCharacters(in: .whitespaces)
                if isPlausibleAppName(candidate) {
                    name = candidate
                    break
                }
                j -= 1
            }
            guard let appName = name else { continue }
            result.append(BatteryUsageItem(name: appName, percent: pct))
        }
        return result
    }

    // MARK: - 过滤与去重

    private static func isPlausibleAppName(_ s: String) -> Bool {
        guard s.count >= 1, s.count <= 24 else { return false }
        // 纯数字 / 纯符号不算
        let hasLetter = s.rangeOfCharacter(from: .letters) != nil
        let hasCJK = s.unicodeScalars.contains { $0.value >= 0x4E00 && $0.value <= 0x9FFF }
        return hasLetter || hasCJK
    }

    private static func dedupe(_ items: [BatteryUsageItem]) -> [BatteryUsageItem] {
        var dict: [String: BatteryUsageItem] = [:]
        for item in items {
            if let old = dict[item.name] {
                if item.percent > old.percent { dict[item.name] = item }
            } else {
                dict[item.name] = item
            }
        }
        return dict.values.sorted { $0.percent > $1.percent }
    }
}
