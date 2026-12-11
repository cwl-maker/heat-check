import SwiftUI
import UIKit

@main
struct HeatApp: App {
    @StateObject private var store: EventStore
    @StateObject private var snapshots: SnapshotStore
    @StateObject private var engine: MonitorEngine

    init() {
        let s = EventStore()
        let snaps = SnapshotStore()
        _store = StateObject(wrappedValue: s)
        _snapshots = StateObject(wrappedValue: snaps)
        _engine = StateObject(wrappedValue: MonitorEngine(store: s))

        // 后台任务必须在启动完成前注册
        MonitorEngine.registerBackground()
    }

    var body: some Scene {
        WindowGroup {
            RootView(engine: engine, store: store, snapshots: snapshots)
                .onAppear { engine.start() }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
                    engine.stop()
                }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
                    engine.start()
                    ingestPhoto()
                }
                .task {
                    // 首次启动建好专属相册，快捷指令才有地方存图
                    await SnapshotIngest.ensureAlbum()
                }
        }
    }

    /// 回到前台时扫一次相册，把新截图消化掉
    private func ingestPhoto() {
        Task { @MainActor in
            // 先看专属相簿（快捷指令通道），再看系统截图（零配置通道）
            if let snapshot = await SnapshotIngest.scanAndIngest() {
                snapshots.append(snapshot)
                return
            }
            if let snapshot = await SnapshotIngest.scanScreenshots() {
                snapshots.append(snapshot)
            }
        }
    }
}

struct RootView: View {
    @ObservedObject var engine: MonitorEngine
    @ObservedObject var store: EventStore
    @ObservedObject var snapshots: SnapshotStore

    @State private var tab = 0
    @State private var showGuide = false

    var body: some View {
        TabView(selection: $tab) {
            DashboardView(
                engine: engine,
                snapshots: snapshots,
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
            CaptureGuideView()
        }
    }
}

// MARK: - 抓取引导

struct CaptureGuideView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var showAdvanced = false
    @State private var opened = false

    private let shortcutName = "HeatCheckCapture"

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    mainCard

                    advancedCard

                    note
                }
                .padding(.horizontal, Theme.hPad)
                .padding(.vertical, 16)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("抓取电池页")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    // MARK: 主路径：截屏即识别

    private var mainCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                Text("推荐做法")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.accentColor, in: Capsule())
                Spacer()
                Text("不需要任何配置")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            Text("截一张屏就行")
                .font(.title3.weight(.semibold))

            VStack(alignment: .leading, spacing: 14) {
                step(1, "打开「设置 → 电池」", "滑到「按 App 查看」，让列表显示出来")
                step(2, "按侧边键 + 音量上键截屏", "和平时截屏一样，不用管截到哪张")
                step(3, "回到这个 App", "它会自动找最近那张截图，识别完直接列进「进程画像」")
            }

            Divider()

            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "checkmark.shield.fill")
                    .font(.caption)
                    .foregroundStyle(.green)
                    .padding(.top, 1)
                Text("识别在你手机本地完成，截图不会被上传，也不会被删除。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .cardSurface()
    }

    // MARK: 进阶：全自动

    private var advancedCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    showAdvanced.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "gearshape.2")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("想让它自己定时抓？（可选）")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                    Spacer()
                    Image(systemName: showAdvanced ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if showAdvanced {
                Divider()
                    .padding(.vertical, 12)

                VStack(alignment: .leading, spacing: 12) {
                    Text("用快捷指令在插上充电器时自动截电池页，完全不用手动。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    VStack(alignment: .leading, spacing: 10) {
                        step(1, "打开「快捷指令」→ 自动化 → +", nil)
                        step(2, "选「充电器」→ 已连接", nil)
                        step(3, "加四个动作：打开 URL 填 `prefs:root=BATTERY_USAGE`、等待 1 秒、截屏、存储到相簿（选 HeatCheck）", nil)
                        step(4, "关掉「运行前询问」，命名 \(shortcutName)", nil)
                    }

                    Button {
                        runShortcut()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "bolt.fill")
                            Text(opened ? "再运行一次" : "先试运行一次")
                        }
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    Button {
                        if let url = URL(string: "shortcuts://") {
                            UIApplication.shared.open(url)
                        }
                    } label: {
                        Text("打开快捷指令 App")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .cardSurface()
    }

    private var note: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("为什么不能一键设置")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Text("iOS 不允许任何 App 自动创建快捷指令。导入接口从 iOS 15 起要求 Apple 签名，而签名工具只在 Mac 上。所以自动化的最后一步只能由你在手机上点几下。")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func step(_ n: Int, _ title: String, _ detail: String?) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(n)")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 18, height: 18)
                .background(Color.accentColor, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.footnote)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail {
                    Text(detail)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
    }

    private func runShortcut() {
        let encoded = shortcutName.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? shortcutName
        guard let url = URL(string: "shortcuts://run-shortcut?name=\(encoded)") else { return }
        UIApplication.shared.open(url) { success in
            if success {
                DispatchQueue.main.async { opened = true }
            }
        }
    }
}
