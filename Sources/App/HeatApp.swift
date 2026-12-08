import SwiftUI
import UIKit

@main
struct HeatApp: App {
    @StateObject private var store: EventStore
    @StateObject private var engine: MonitorEngine

    init() {
        let s = EventStore()
        _store = StateObject(wrappedValue: s)
        _engine = StateObject(wrappedValue: MonitorEngine(store: s))
    }

    var body: some Scene {
        WindowGroup {
            RootView(engine: engine, store: store)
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
    @State private var tab = 0

    var body: some View {
        TabView(selection: $tab) {
            DashboardView(engine: engine)
                .tabItem {
                    Label("实时", systemImage: "thermometer.medium")
                }
                .tag(0)

            HistoryView(engine: engine, store: store)
                .tabItem {
                    Label("记录", systemImage: "clock.arrow.circlepath")
                }
                .tag(1)

            ImportView(engine: engine)
                .tabItem {
                    Label("耗电", systemImage: "battery.75")
                }
                .tag(2)
        }
        .tint(Color(red: 0.95, green: 0.37, blue: 0.20))
    }
}
