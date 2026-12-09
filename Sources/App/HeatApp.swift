import SwiftUI
import UIKit

@main
struct HeatApp: App {
    @StateObject private var store: EventStore
    @StateObject private var battery: BatteryStore
    @StateObject private var engine: MonitorEngine

    init() {
        let s = EventStore()
        let b = BatteryStore()
        _store = StateObject(wrappedValue: s)
        _battery = StateObject(wrappedValue: b)
        _engine = StateObject(wrappedValue: MonitorEngine(store: s))

        // 后台任务必须在启动完成前注册
        MonitorEngine.registerBackground()
    }

    var body: some Scene {
        WindowGroup {
            RootView(engine: engine, store: store, battery: battery)
                .onAppear { engine.start() }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
                    engine.stop()
                }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
                    engine.start()
                }
        }
    }
}

struct RootView: View {
    @ObservedObject var engine: MonitorEngine
    @ObservedObject var store: EventStore
    @ObservedObject var battery: BatteryStore
    @State private var tab = 0

    var body: some View {
        TabView(selection: $tab) {
            DashboardView(engine: engine)
                .tabItem {
                    Label("实时", systemImage: "thermometer.medium")
                }
                .tag(0)

            HistoryView(engine: engine, store: store, battery: battery)
                .tabItem {
                    Label("记录", systemImage: "clock.arrow.circlepath")
                }
                .tag(1)

            ImportView(store: battery)
                .tabItem {
                    Label("耗电", systemImage: "battery.75")
                }
                .tag(2)
        }
        .tint(Color(red: 0.95, green: 0.37, blue: 0.20))
    }
}
