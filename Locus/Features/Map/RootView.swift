import SwiftUI

/// ShiBaGPS 五分頁：首頁｜路徑庫｜步數｜設定｜🍄 掃菇區（比照安卓版，討論區已改掃菇區）。
struct RootView: View {
    @EnvironmentObject private var session: SpoofSession
    @EnvironmentObject private var runner: RouteRunner
    @EnvironmentObject private var health: HealthManager

    @State private var selectedTab = 0
    @State private var didAutoCheckUpdate = false
    @State private var autoUpdate: UpdateChecker.Latest?
    @State private var showAutoUpdateAlert = false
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
            MushroomView(selectedTab: $selectedTab)
                .tabItem { Label("🍄 掃菇區", systemImage: "list.bullet.clipboard.fill") }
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
        .onAppear { autoCheckUpdate() }
        .alert("發現新版本", isPresented: $showAutoUpdateAlert) {
            Button("下載新版 IPA") {
                if let url = autoUpdate?.downloadURL {
                    UIApplication.shared.open(url)
                }
            }
            Button("開啟雲端資料夾") {
                if let url = URL(string: UpdateChecker.driveFolderURL) {
                    UIApplication.shared.open(url)
                }
            }
            Button("稍後再說", role: .cancel) {}
        } message: {
            Text("ShiBaGPS iOS \(autoUpdate?.version ?? "") 已發佈（目前版本 \(UpdateChecker.currentVersion)）。下載 IPA 後覆蓋安裝即可，資料都會保留。")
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

    /// 開啟自動檢查更新：背景檢查雲端最高版本，有新版才提示，沒有不打擾。
    private func autoCheckUpdate() {
        guard !didAutoCheckUpdate else { return }
        didAutoCheckUpdate = true
        Task {
            if let latest = try? await UpdateChecker.fetchLatest(), latest.isNewerThanCurrent {
                autoUpdate = latest
                showAutoUpdateAlert = true
            }
        }
    }
}
