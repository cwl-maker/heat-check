import Foundation

/// 一次异常诊断的完整结论：结论 + 原因 + 依据 + 置信度 + 其他可能 + 建议。
struct Diagnosis: Identifiable {

    enum Severity {
        case critical   // 过热，立刻处理
        case serious    // 明显异常
        case notice     // 值得留意
        case ok         // 正常
    }

    /// 用结论内容做稳定标识，避免每 2 秒刷新时视图整体重建
    var id: String {
        headline + "|" + evidence.joined(separator: "~")
    }

    var severity: Severity
    var headline: String
    var cause: String
    var evidence: [String]
    var confidence: String
    var alternatives: [String]
    var actions: [String]
}

/// 只用整机数据 + 电池页快照做判断，不读写任何其他进程。
enum AnomalyEngine {

    static func diagnose(
        system: SystemSnapshot,
        telemetry: [TelemetryPoint],
        snapshots: SnapshotStore,
        anomalyFlag: Bool
    ) -> Diagnosis {

        let cpu = system.totalCPU
        let charging = system.batteryState == .charging || system.batteryState == .full
        let brightness = system.screenBrightness
        let thermal = system.thermalState
        let level = thermal.rawValue

        // MARK: 1 充电发热——最常见也最容易被误解

        if charging && level >= 2 && system.batteryLevel > 0.6 {
            return Diagnosis(
                severity: level >= 3 ? .critical : .serious,
                headline: "充电发热，属于正常范围",
                cause: "边充边用或处于快充阶段，电池内阻与电源管理芯片会产生额外热量，叠加到整机就明显发烫。",
                evidence: [
                    "电量 \(Int(system.batteryLevel * 100))%，正在充电",
                    "温度档位「\(system.thermalLabel)」",
                    "整机 CPU \(Int(cpu * 100))%"
                ],
                confidence: "高",
                alternatives: [
                    "如果在打游戏或看高清视频，热源会以屏幕和 GPU 为主",
                    "使用了非原装快充头，转换效率低会额外发热"
                ],
                actions: [
                    "拔掉充电器静置 10 分钟，温度通常会明显下降",
                    "避免边充边玩游戏或看高清视频",
                    "摘掉厚手机壳再充"
                ]
            )
        }

        // MARK: 2 CPU 突增——刚有进程开始跑

        let recent = Array(telemetry.suffix(30)).map(\.cpu)
        let earlier = Array(telemetry.dropLast(30).suffix(30)).map(\.cpu)

        if recent.count >= 20, earlier.count >= 15 {
            let recentAvg = recent.reduce(0, +) / Double(recent.count)
            let earlierAvg = earlier.reduce(0, +) / Double(earlier.count)

            if recentAvg > 0.60 && earlierAvg < 0.30 {
                return Diagnosis(
                    severity: .serious,
                    headline: "检测到突发高负载",
                    cause: "最近 5 分钟 CPU 从 \(Int(earlierAvg * 100))% 跳到 \(Int(recentAvg * 100))%，像是某个进程刚刚开始执行。",
                    evidence: [
                        "近 5 分钟均值 \(Int(recentAvg * 100))%",
                        "前 5 分钟均值 \(Int(earlierAvg * 100))%",
                        "当前不在充电" + (charging ? "（实际在充电）" : "")
                    ],
                    confidence: "中",
                    alternatives: [
                        "系统正在做照片索引、iCloud 备份或 Spotlight 重建，通常几分钟后自行结束",
                        "某个 App 刚更新完，首次启动在做资源解压",
                        "后台下载大文件（如视频缓存、游戏资源包）"
                    ],
                    actions: [
                        "等 2–3 分钟观察 CPU 是否回落",
                        "若持续不降，去「设置 → 通用 → 后台 App 刷新」关掉不常用的 App"
                    ]
                )
            }
        }

        // MARK: 3 后台偷跑嫌疑——没有逐 App 数据时的兜底

        if cpu > 0.70 && !charging && brightness < 0.55 && level >= 2 {
            return Diagnosis(
                severity: .serious,
                headline: "疑似有 App 在后台持续运行",
                cause: "屏幕亮度不高、也没在充电，CPU 却长期偏高，这是后台任务的典型特征。",
                evidence: [
                    "整机 CPU \(Int(cpu * 100))%",
                    "亮度 \(Int(brightness * 100))%，未充电",
                    "温度档位「\(system.thermalLabel)」"
                ],
                confidence: snapshots.latest == nil ? "中" : "高",
                alternatives: [
                    "系统相册正在做 AI 识别（人物、场景），夜间充电时最常见",
                    "某个 App 的定位或后台音频没退出",
                    "iCloud 正在同步大文件"
                ],
                actions: [
                    "从屏幕底部上滑停住，逐个划掉不用的 App",
                    "去「设置 → 电池」看过去 24 小时谁排在前三",
                    "抓一次电池页快照，这里会直接点名"
                ]
            )
        }

        // MARK: 4 快照里占比最高的 App

        if let snapshot = snapshots.latest, let top = snapshot.topItems(1).first, top.percent >= 20 {
            var evidence = ["「\(top.name)」占 \(Int(top.percent))%"]
            var confidence = "中"
            var alternatives: [String] = []

            if let base = snapshots.baseline(for: top.name, days: 7), base.samples >= 3 {
                let rise = top.percent - base.average
                evidence.append("近 \(base.days) 天均值 \(Int(base.average))%（\(base.samples) 次采样）")
                if rise >= 8 {
                    confidence = "高"
                    alternatives.append("比平时高出 \(Int(rise)) 个百分点，属于明显异动")
                } else if rise <= -5 {
                    alternatives.append("其实比平时还低，当前不算异常")
                }
            } else {
                alternatives.append("样本还不够，多抓几次就能形成基线")
            }

            if snapshot.coverage < 60 {
                alternatives.append("这张截图可能只截到部分列表，占比合计仅 \(Int(snapshot.coverage))%")
            }

            let severity: Diagnosis.Severity = top.percent >= 40 ? .serious : .notice

            return Diagnosis(
                severity: severity,
                headline: "「\(top.name)」是当前最大热源",
                cause: "它在最近一次快照里占 \(Int(top.percent))%，排在第一位。",
                evidence: evidence,
                confidence: confidence,
                alternatives: alternatives.isEmpty ? ["其余 App 占比都不高"] : alternatives,
                actions: [
                    "如果现在没在用，从后台把它划掉",
                    "「设置 → 通用 → 后台 App 刷新」里关掉它",
                    "它支持关闭后台定位的话也一起关"
                ]
            )
        }

        // MARK: 5 正常

        let healthy = level <= 1 && cpu < 0.55

        return Diagnosis(
            severity: level >= 3 ? .critical : (healthy ? .ok : .notice),
            headline: healthy ? "当前没有发现异常" : "温度略高，但没有找到明确元凶",
            cause: healthy
                ? "温度档位正常，CPU 也在合理区间，属于日常使用水平。"
                : "温度比正常略高，但没有单一进程明显超标，可能是环境温度、刚退出重负载 App，或数据样本不足。",
            evidence: [
                "整机 CPU \(Int(cpu * 100))%",
                "温度档位「\(system.thermalLabel)」",
                snapshots.latest == nil
                    ? "还没有电池页快照"
                    : "最近快照 \(snapshotTimeText(snapshots.latest))"
            ],
            confidence: snapshots.latest == nil ? "低" : "中",
            alternatives: snapshots.latest == nil
                ? ["缺少逐 App 数据，只能看整机，结论偏保守"]
                : ["环境温度高（如阳光直射、被子捂着）也会让整机偏热"],
            actions: snapshots.latest == nil
                ? ["建一个快捷指令定时抓电池页，诊断会具体到 App"]
                : ["保持当前使用习惯即可"]
        )
    }

    // MARK: - 辅助

    private static func snapshotTimeText(_ snapshot: BatterySnapshot?) -> String {
        guard let snapshot else { return "无" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "MM-dd HH:mm"
        return f.string(from: snapshot.takenAt)
    }
}
