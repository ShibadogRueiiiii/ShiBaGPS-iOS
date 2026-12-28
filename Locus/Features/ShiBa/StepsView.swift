import ActivityKit
import Foundation
import HealthKit
import SwiftUI

@MainActor
final class HealthManager: ObservableObject {
    @Published var todaySteps: Int = 0
    @Published var writtenToday: Int = 0
    @Published var isWriting = false
    @Published var authorized = false
    @Published var statusText = ""
    @Published var lastError: String?
    /// 最近一次健康授權結果（含錯誤碼），設定頁／步數頁顯示，方便判別是拒絕還是簽名缺權限。
    @Published private(set) var authDetail: String?
    @Published private(set) var isRequestingAuthorization = false
    /// 健康授權／entitlement 不可用時的降級提示：步數停用，定位等其他功能不受影響。
    @Published private(set) var healthUnavailableReason: String?
    /// 步數 Live Activity 不可用時的降級提示，寫入照常。
    @Published private(set) var liveActivityNotice: String?
    /// 本次寫入工作階段已寫入步數（首頁橫幅／動態島顯示用）。
    @Published private(set) var sessionWritten: Int = 0
    /// 本次寫入的目標步數（0 = 無目標）。
    @Published private(set) var writingTarget: Int = 0

    var remainingSteps: Int { max(0, writingTarget - sessionWritten) }
    var stepsBannerText: String {
        writingTarget > 0
            ? "👣 已寫入\(sessionWritten)步／剩餘\(remainingSteps)步"
            : "👣 已寫入\(sessionWritten)步"
    }

    private var stepsActivity: Activity<StepsActivityAttributes>?

    private let store = HKHealthStore()
    private var timer: Timer?
    private let writtenKey = "shiba.writtenSteps"
    private let writtenDateKey = "shiba.writtenStepsDate"

    var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    private var stepType: HKQuantityType { HKQuantityType(.stepCount) }

    init() {
        loadWritten()
        refreshAuthorization()
    }

    func refreshAuthorization() {
        guard isAvailable else {
            authorized = false
            healthUnavailableReason = "此裝置不支援 Apple 健康，步數功能已停用（定位與路線不受影響）。"
            statusText = healthUnavailableReason ?? ""
            return
        }
        authorized = store.authorizationStatus(for: stepType) == .sharingAuthorized
        if authorized { healthUnavailableReason = nil }
    }

    func requestAuthorization() {
        guard isAvailable else {
            healthUnavailableReason = "此裝置不支援 Apple 健康，步數功能已停用（定位與路線不受影響）。"
            statusText = healthUnavailableReason ?? ""
            return
        }
        guard !isRequestingAuthorization else { return }
        isRequestingAuthorization = true
        // 每次都真的向系統請求，不被上一次失敗的降級提示擋住（換簽名工具覆蓋後可直接重試）。
        healthUnavailableReason = nil
        authDetail = "正在向 Apple 健康請求授權…"
        store.requestAuthorization(toShare: [stepType], read: [stepType]) { [weak self] success, error in
            Task { @MainActor in
                guard let self else { return }
                self.isRequestingAuthorization = false
                self.refreshAuthorization()
                if success {
                    self.healthUnavailableReason = nil
                    self.refreshTodaySteps()
                    if self.authorized {
                        self.authDetail = "健康步數已授權，可以開始寫入。"
                        self.statusText = self.authDetail ?? ""
                    } else {
                        // 系統已詢問過但未開啟寫入：requestAuthorization 不會再跳彈窗，須到健康設定開啟。
                        self.authDetail = "系統未開啟步數寫入授權（可能先前按了不允許）。請到「設定 › 健康 › 資料取用與裝置 › ShiBaGPS」開啟步數，或開 Apple 健康 App › 個人檔案 › App › ShiBaGPS 開啟，之後回來再按授權。"
                        self.statusText = self.authDetail ?? ""
                    }
                } else {
                    self.authorized = false
                    let detail = error.map { "錯誤 \(($0 as NSError).domain) \(($0 as NSError).code)：\($0.localizedDescription)" } ?? "未知錯誤"
                    self.authDetail = detail
                    self.healthUnavailableReason = "健康授權請求失敗，步數暫停用（定位與路線不受影響）。若錯誤含 Missing com.apple.developer.healthkit entitlement，代表目前簽名未含 HealthKit 權限：Sideloadly 與 iloader Import IPA 都不會 provision HealthKit 權限，重簽幾次都一樣；要用步數，請用 AltStore／SideStore 從 ShiBaGPS 來源或 IPA 覆蓋安裝（資料保留，安裝時保留動態島擴充）後回來再按「授權健康步數」；或用付費開發者帳號簽名。\(detail)"
                    self.statusText = self.healthUnavailableReason ?? ""
                }
            }
        }
    }

    func refreshTodaySteps() {
        guard isAvailable else { return }
        loadWritten()
        let start = Calendar.current.startOfDay(for: Date())
        let predicate = HKQuery.predicateForSamples(withStart: start, end: Date(), options: .strictStartDate)
        let query = HKStatisticsQuery(quantityType: stepType, quantitySamplePredicate: predicate,
                                      options: .cumulativeSum) { [weak self] _, result, error in
            let value = result?.sumQuantity()?.doubleValue(for: .count()) ?? 0
            Task { @MainActor in
                guard let self else { return }
                if let error {
                    self.statusText = "讀取今日步數失敗（步數功能降級，定位不受影響）：\(error.localizedDescription)"
                } else {
                    self.todaySteps = Int(value.rounded())
                }
            }
        }
        store.execute(query)
    }

    /// 開始平滑切片寫入：每 20 秒寫一筆，步數依步頻 ±10% 擾動。
    func startWriting(cadence: Double, dailyCap: Int, target: Int) {
        guard isAvailable else {
            statusText = "此裝置不支援 Apple 健康，步數功能已停用（定位與路線不受影響）。"
            return
        }
        refreshAuthorization()
        guard authorized else {
            requestAuthorization()
            statusText = "請先授權健康步數，再按開始。"
            return
        }
        stopWriting()
        isWriting = true
        sessionWritten = 0
        writingTarget = target
        statusText = "寫入中：每 20 秒切片注入"
        startStepsActivity()
        timer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isWriting else { return }
                if self.todaySteps >= dailyCap {
                    self.stopWriting()
                    self.statusText = "已達單日安全上限 \(dailyCap) 步，自動停止。"
                    return
                }
                if target > 0, self.todaySteps >= target {
                    self.stopWriting()
                    self.statusText = "已達目標步數 \(target) 步，自動停止。"
                    return
                }
                let steps = max(1, Int((cadence * 20 * Double.random(in: 0.9...1.1)).rounded()))
                self.writeSteps(steps, seconds: 20)
            }
        }
    }

    func stopWriting() {
        timer?.invalidate()
        timer = nil
        if isWriting { statusText = "已停止寫入" }
        isWriting = false
        endStepsActivity()
    }

    // MARK: - 步數 Live Activity（動態島／鎖屏）

    private func stepsActivityState() -> StepsActivityAttributes.ContentState {
        StepsActivityAttributes.ContentState(written: sessionWritten, target: writingTarget)
    }

    private func startStepsActivity() {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            liveActivityNotice = "動態島／即時動態未開啟或不可用，步數照常寫入（可到系統「設定 → ShiBaGPS → 即時動態」開啟）。"
            return
        }
        // 清掉舊的步數活動，避免重複。
        for activity in Activity<StepsActivityAttributes>.activities {
            Task { await activity.end(nil, dismissalPolicy: .immediate) }
        }
        do {
            stepsActivity = try Activity.request(
                attributes: StepsActivityAttributes(title: "步數寫入"),
                content: ActivityContent(state: stepsActivityState(), staleDate: nil),
                pushType: nil)
            liveActivityNotice = nil
        } catch {
            // 簽名／entitlement／擴充缺失時降級：只提示，不閃退、寫入照常。
            stepsActivity = nil
            liveActivityNotice = "動態島不可用（可能簽名、entitlement 或擴充問題），步數照常寫入，不受影響。"
        }
    }

    private func updateStepsActivity() {
        guard let stepsActivity else { return }
        let content = ActivityContent(state: stepsActivityState(), staleDate: nil)
        Task { await stepsActivity.update(content) }
    }

    private func endStepsActivity() {
        guard let stepsActivity else { return }
        self.stepsActivity = nil
        Task { await stepsActivity.end(nil, dismissalPolicy: .immediate) }
    }

    func quickAdd(_ steps: Int) {
        guard steps > 0 else { return }
        guard isAvailable else {
            statusText = "此裝置不支援 Apple 健康，步數功能已停用（定位與路線不受影響）。"
            return
        }
        refreshAuthorization()
        guard authorized else {
            requestAuthorization()
            statusText = "請先授權健康步數。"
            return
        }
        writeSteps(steps, seconds: max(60, Double(steps) / 2))
    }

    private func writeSteps(_ steps: Int, seconds: Double) {
        let end = Date()
        let start = end.addingTimeInterval(-seconds)
        let quantity = HKQuantity(unit: .count(), doubleValue: Double(steps))
        let sample = HKQuantitySample(type: stepType, quantity: quantity, start: start, end: end)
        store.save(sample) { [weak self] success, error in
            Task { @MainActor in
                guard let self else { return }
                if success {
                    if self.isWriting {
                        self.sessionWritten += steps
                        self.updateStepsActivity()
                    }
                    self.writtenToday += steps
                    self.saveWritten()
                    self.todaySteps += steps
                    self.refreshTodaySteps()
                } else if let error {
                    self.healthUnavailableReason = "步數寫入失敗，步數功能已停用（定位與路線不受影響）：\(error.localizedDescription)"
                    self.statusText = self.healthUnavailableReason ?? ""
                    self.stopWriting()
                }
            }
        }
    }

    private func loadWritten() {
        let today = Calendar.current.startOfDay(for: Date())
        let savedDate = UserDefaults.standard.object(forKey: writtenDateKey) as? Date
        if let savedDate, Calendar.current.isDate(savedDate, inSameDayAs: today) {
            writtenToday = UserDefaults.standard.integer(forKey: writtenKey)
        } else {
            writtenToday = 0
            saveWritten()
        }
    }

    private func saveWritten() {
        UserDefaults.standard.set(writtenToday, forKey: writtenKey)
        UserDefaults.standard.set(Calendar.current.startOfDay(for: Date()), forKey: writtenDateKey)
    }
}

struct StepsView: View {
    @EnvironmentObject private var health: HealthManager
    @EnvironmentObject private var runner: RouteRunner

    @AppStorage("shiba.cadence") private var cadence: Double = 1.8
    @AppStorage("shiba.dailyCap") private var dailyCap: Int = 30000
    @AppStorage("shiba.stepTarget") private var stepTarget: Int = 10000
    @AppStorage("shiba.stepsWithRoute") private var stepsWithRoute: Bool = false

    @State private var customSteps = ""
    @State private var warningText: String?

    private let presets: [(String, Double)] = [
        ("散步", 1.2), ("健走", 1.8), ("快走", 2.5), ("慢跑", 3.3),
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    headerCard
                    if !health.isAvailable {
                        infoCard("此裝置不支援 Apple 健康，步數功能已停用（定位與路線不受影響）。")
                    } else if !health.authorized {
                        authCard
                    }
                    if let reason = health.healthUnavailableReason {
                        infoCard(reason)
                    }
                    if let notice = health.liveActivityNotice {
                        infoCard(notice)
                    }
                    cadenceCard
                    controlCard
                        .disabled(!health.authorized)
                        .opacity(!health.authorized ? 0.5 : 1)
                    quickAddCard
                        .disabled(!health.authorized)
                        .opacity(!health.authorized ? 0.5 : 1)
                    if let warningText {
                        infoCard(warningText)
                    }
                    if !health.statusText.isEmpty {
                        Text(health.statusText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(14)
            }
            .background(ShibaTheme.background.ignoresSafeArea())
            .navigationBarHidden(true)
            .onAppear {
                health.refreshAuthorization()
                health.refreshTodaySteps()
            }
        }
        .alert("ShiBaGPS", isPresented: Binding(
            get: { health.lastError != nil },
            set: { if !$0 { health.lastError = nil } }
        )) {
            Button("好", role: .cancel) { health.lastError = nil }
        } message: {
            Text(health.lastError ?? "")
        }
    }

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("步數")
                .font(.title2.bold())
                .foregroundStyle(ShibaTheme.navy)
            HStack(alignment: .bottom, spacing: 6) {
                Text("\(health.todaySteps)")
                    .font(.system(size: 40, weight: .bold, design: .rounded))
                    .foregroundStyle(ShibaTheme.blue)
                Text("今日總步數")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .padding(.bottom, 8)
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text("本工具寫入")
                        .font(.caption).foregroundStyle(.secondary)
                    Text("\(health.writtenToday) 步")
                        .font(.headline).foregroundStyle(ShibaTheme.navy)
                }
                .padding(.bottom, 6)
            }
            if stepTarget > 0 {
                ProgressView(value: min(1, Double(health.todaySteps) / Double(stepTarget)))
                    .tint(ShibaTheme.blue)
                Text("目標 \(stepTarget) 步（\(min(100, health.todaySteps * 100 / max(1, stepTarget)))%）・單日上限 \(dailyCap) 步")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .shibaCard()
    }

    private var authCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("尚未授權 Apple 健康", systemImage: "heart.fill")
                .font(.headline).foregroundStyle(ShibaTheme.red)
            Text("步數寫入需要健康授權。授權後，步數會寫入 Apple 健康，Pikmin Bloom 等遊戲即可讀取。")
                .font(.subheadline).foregroundStyle(.secondary)
            if let detail = health.authDetail {
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            ShibaPrimaryButton(title: health.isRequestingAuthorization ? "請求授權中…" : "授權健康步數", systemImage: "heart.fill", color: ShibaTheme.red) {
                health.requestAuthorization()
            }
            .disabled(health.isRequestingAuthorization)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .shibaCard()
    }

    private var cadenceCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("擬真步頻").font(.headline).foregroundStyle(ShibaTheme.navy)
                Spacer()
                Text(String(format: "%.1f 步/秒", cadence))
                    .font(.subheadline.bold()).foregroundStyle(ShibaTheme.blue)
            }
            Slider(value: $cadence, in: 1...4, step: 0.1)
                .tint(ShibaTheme.blue)
            HStack(spacing: 8) {
                ForEach(presets, id: \.0) { preset in
                    ShibaChip(title: "\(preset.0) \(preset.1)", selected: abs(cadence - preset.1) < 0.01) {
                        cadence = preset.1
                    }
                }
            }
            Text("平滑切片注入：每 20 秒寫入一筆，步數 ±10% 隨機擾動，較接近真實步行。")
                .font(.caption).foregroundStyle(.secondary)
            Toggle("根據運行路線逐步寫入", isOn: $stepsWithRoute)
                .font(.subheadline)
                .tint(ShibaTheme.blue)
            Text("開啟後，路線開始執行時自動寫入步數，路線停止時自動停止。")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .shibaCard()
    }

    private var controlCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("目標步數").font(.subheadline)
                Spacer()
                TextField("目標", value: $stepTarget, format: .number)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 90)
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 10).fill(ShibaTheme.background))
                Text("步").foregroundStyle(.secondary)
            }
            HStack {
                Text("單日安全上限").font(.subheadline)
                Spacer()
                TextField("上限", value: $dailyCap, format: .number)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 90)
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 10).fill(ShibaTheme.background))
                Text("步").foregroundStyle(.secondary)
            }
            if health.isWriting {
                ShibaPrimaryButton(title: "停止寫入", systemImage: "stop.fill", color: ShibaTheme.red) {
                    health.stopWriting()
                }
            } else {
                ShibaPrimaryButton(title: "開始寫入步數", systemImage: "figure.walk") {
                    health.startWriting(cadence: cadence, dailyCap: dailyCap, target: stepTarget)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .shibaCard()
    }

    private var quickAddCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("快速增加步數").font(.headline).foregroundStyle(ShibaTheme.navy)
            HStack(spacing: 8) {
                ForEach([100, 1000, 3000, 5000], id: \.self) { amount in
                    Button {
                        quickAdd(amount)
                    } label: {
                        Text("+\(amount)")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(ShibaTheme.navy)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(ShibaTheme.background))
                            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            HStack(spacing: 10) {
                TextField("自訂步數", text: $customSteps)
                    .keyboardType(.numberPad)
                    .padding(.horizontal, 12).padding(.vertical, 11)
                    .background(RoundedRectangle(cornerRadius: 12).fill(ShibaTheme.background))
                Button("寫入") {
                    if let amount = Int(customSteps), amount > 0 {
                        quickAdd(amount)
                        customSteps = ""
                    }
                }
                .font(.headline).foregroundStyle(ShibaTheme.blue)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .shibaCard()
    }

    private func quickAdd(_ amount: Int) {
        if health.todaySteps + amount > dailyCap {
            warningText = "提醒：寫入後將超過單日安全上限 \(dailyCap) 步，仍會照常寫入，請自行斟酌。"
        } else {
            warningText = nil
        }
        health.quickAdd(amount)
    }

    private func infoCard(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.subheadline)
            .foregroundStyle(ShibaTheme.orange)
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .shibaCard()
    }
}
