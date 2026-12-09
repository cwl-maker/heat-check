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

    /// 回到前台时扫一次相册，把快捷指令截的图消化掉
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
            ShortcutGuideView()
        }
    }
}

// MARK: - 快捷指令引导

struct ShortcutGuideView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var opened = false

    private let shortcutName = "HeatCheckCapture"

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    intro

                    VStack(alignment: .leading, spacing: 14) {
                        step(1, "打开「快捷指令」App，底部选「自动化」")
                        step(2, "右上角 + → 创建个人自动化 → 选「充电器」→ 已连接")
                        step(3, "添加动作，依次加四个：\n打开 URL　设置-电池\n等待 1 秒\n截屏\n存储到相簿　HeatCheck")
                        step(4, "关掉「运行前询问」，保存，命名为 \(shortcutName)")
                    }
                    .cardSurface()

                    actionCard

                    note
                }
                .padding(.horizontal, Theme.hPad)
                .padding(.vertical, 16)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("自动抓取电池页")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("为什么要这么做")
                .font(.headline)
            Text("iOS 不允许第三方 App 读取别的 App 的耗电，但「设置 → 电池」这张列表是系统自己统计的真实数据。用快捷指令定时截它，App 就能把「发热」拆到具体 App。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(n)")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 18, height: 18)
                .background(Color.accentColor, in: Circle())
            Text(text)
                .font(.footnote)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }

    private var actionCard: some View {
        VStack(spacing: 10) {
            Button {
                runShortcut()
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "bolt.fill")
                    Text(opened ? "再运行一次" : "现在运行一次")
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 13)
                .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            }
            .buttonStyle(.plain)

            Button {
                if let url = URL(string: "shortcuts://") {
                    UIApplication.shared.open(url)
                }
            } label: {
                Text("打开快捷指令 App")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .cardSurface()
    }

    private var note: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("几点说明")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Text("· 截图会存进相册里的「HeatCheck」文件夹，App 解析完立刻删掉，相册始终是空的。")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
            Text("· 快捷指令会跳转到「设置」页约 1 秒，建议只在插上充电器时触发，那时你通常没在用手机。")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
            Text("· 完全不想被打断的话，把触发条件改成「每天 23:00」，一天抓一次也够用。")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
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
