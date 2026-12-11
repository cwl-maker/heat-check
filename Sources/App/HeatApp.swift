import SwiftUI
import UIKit

@main
struct HeatApp: App {
    @StateObject private var store: EventStore
    @StateObject private var snapshots: SnapshotStore
    @StateObject private var powerlog: PowerlogStore
    @StateObject private var engine: MonitorEngine

    init() {
        let s = EventStore()
        let snaps = SnapshotStore()
        let pl = PowerlogStore()
        _store = StateObject(wrappedValue: s)
        _snapshots = StateObject(wrappedValue: snaps)
        _powerlog = StateObject(wrappedValue: pl)
        _engine = StateObject(wrappedValue: MonitorEngine(store: s))

        // 后台任务必须在启动完成前注册
        MonitorEngine.registerBackground()
    }

    var body: some Scene {
        WindowGroup {
            RootView(engine: engine, store: store, snapshots: snapshots, powerlog: powerlog)
                .onAppear { engine.start() }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
                    engine.stop()
                }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
                    engine.start()
                    powerlog.load()
                    ingestPhoto()
                }
                .task {
                    // 首次启动建好专属相册，快捷指令才有地方存图
                    await SnapshotIngest.ensureAlbum()
                }
        }
    }

    /// 回到前台时扫一次专属相簿（快捷指令通道）
    private func ingestPhoto() {
        Task { @MainActor in
            if let snapshot = await SnapshotIngest.scanAndIngest() {
                snapshots.append(snapshot)
            }
        }
    }
}

struct RootView: View {
    @ObservedObject var engine: MonitorEngine
    @ObservedObject var store: EventStore
    @ObservedObject var snapshots: SnapshotStore
    @ObservedObject var powerlog: PowerlogStore

    @State private var tab = 0
    @State private var showGuide = false

    var body: some View {
        TabView(selection: $tab) {
            DashboardView(
                engine: engine,
                snapshots: snapshots,
                powerlog: powerlog,
                onCapture: { showGuide = true }
            )
            .tabItem {
                Label("实时", systemImage: "thermometer.medium")
            }
            .tag(0)

            HistoryView(engine: engine, store: store, snapshots: snapshots)
                .tabItem {
                    Label("记录", systemImage: "clock.arrow.circlepath")
                }
                .tag(1)
        }
        .tint(Color(red: 0.95, green: 0.37, blue: 0.20))
        .sheet(isPresented: $showGuide) {
            PowerlogGuideView()
        }
    }
}

// MARK: - Powerlog 引导

struct PowerlogGuideView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var showShortcut = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    introCard
                    stepsCard
                    shortcutCard
                    noteCard
                }
                .padding(.horizontal, Theme.hPad)
                .padding(.vertical, 16)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("导入 Powerlog")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    private var introCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("真实数据")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.accentColor, in: Capsule())
                Spacer()
                Text("需要一台电脑")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            Text("iOS 不允许 App 读取别的 App 的耗电，但系统内部有一张 Powerlog 表，记录每个 App 实际用了多少毫安时。它随加密备份一起导出，拿到的是实测值。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .cardSurface()
    }

    private var stepsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("三步一次搞定")
                .font(.headline)

            step(1, "电脑上备份一次", "iTunes 里勾选「加密本地备份」，设一个密码并记住，点「立即备份」。")
            step(2, "跑解析脚本", "在项目目录执行：\npython tools\\powerlog_report.py --password 你的密码")
            step(3, "把 JSON 放进 App", "脚本会生成 powerlog_日期.json，改名为 powerlog.json，通过 iTunes 的「文件共享」拖进「发热检查」。")

            Divider()

            Text("放进来的文件不会上传，全部在本机解析。每次想更新数据，重复第 2、3 步即可。")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .cardSurface()
    }

    private var shortcutCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    showShortcut.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "wand.and.stars")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("没有电脑时的备用做法")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                    Spacer()
                    Image(systemName: showShortcut ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if showShortcut {
                Divider()
                    .padding(.vertical, 12)

                Text("用快捷指令在插上充电器时自动截电池页，存进相册的「HeatCheck」文件夹，App 会 OCR 出百分比。精度不如 Powerlog，但不用电脑。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .cardSurface()
    }

    private var noteCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("为什么不能在手机上直连")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Text("Powerlog 位于系统共享容器的 BatteryLife 目录，未越狱的 App 没有权限进入。备份是唯一不破坏系统完整性的取数方式——它走的是 Apple 官方通道。")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func step(_ n: Int, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(n)")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 18, height: 18)
                .background(Color.accentColor, in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.primary)
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }
}
