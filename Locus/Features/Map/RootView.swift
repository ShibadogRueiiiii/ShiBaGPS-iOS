import SwiftUI

/// ShiBaGPS 五分頁：首頁｜路徑庫｜步數｜設定｜討論區（比照安卓版）。
struct RootView: View {
    @EnvironmentObject private var session: SpoofSession
    @EnvironmentObject private var runner: RouteRunner
    @EnvironmentObject private var health: HealthManager

    @State private var selectedTab = 0
    @AppStorage("shiba.stepsWithRoute") private var stepsWithRoute: Bool = false
    @AppStorage("shiba.cadence") private var cadence: Double = 1.8
    @AppStorage("shiba.dailyCap") private var dailyCap: Int = 30000
    @AppStorage("shiba.stepTarget") private var stepTarget: Int = 10000

    var body: some View {
        TabView(selection: $selectedTab) {
            HomeView(selectedTab: $selectedTab)
                .tabItem { Label("首頁", systemImage: "house.fill") }
                .tag(0)
            LibraryView()
                .tabItem { Label("路徑庫", systemImage: "road.lanes") }
                .tag(1)
            StepsView()
                .tabItem { Label("步數", systemImage: "figure.walk") }
                .tag(2)
            SettingsTabView()
                .tabItem { Label("設定", systemImage: "gearshape.fill") }
                .tag(3)
            DiscussionView()
                .tabItem { Label("討論區", systemImage: "bubble.left.and.bubble.right.fill") }
                .tag(4)
        }
        .tint(ShibaTheme.blue)
        .onChange(of: runner.isRunning) { _, running in
            guard stepsWithRoute else { return }
            if running {
                health.startWriting(cadence: cadence, dailyCap: dailyCap, target: stepTarget)
            } else {
                health.stopWriting()
            }
        }
        .alert("ShiBaGPS", isPresented: Binding(
            get: { session.lastError != nil },
            set: { if !$0 { session.lastError = nil } }
        )) {
            Button("好", role: .cancel) { session.lastError = nil }
        } message: {
            Text(session.lastError ?? "")
        }
    }
}
