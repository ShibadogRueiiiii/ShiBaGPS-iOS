import CoreLocation
import Network
import HealthKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import UserNotifications

struct SettingsTabView: View {
    @EnvironmentObject private var session: SpoofSession
    @EnvironmentObject private var pairing: PairingStore
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var health: HealthManager
    @EnvironmentObject private var auth: AuthManager

    @State private var vpnConnected = LocalDevVPN.isConnected
    @State private var vpnInstalled = LocalDevVPN.isInstalled
    @State private var clashMiInstalled = LocalDevVPN.isClashMiInstalled
    @State private var notificationStatus = "檢查中"
    @State private var locationStatus = "檢查中"
    @State private var showPairingImporter = false
    @State private var showBackupImporter = false
    @State private var pendingRestoreData: Data?
    @State private var showRestoreChoice = false
    @State private var alertText: String?
    @State private var checkingUpdate = false
    @State private var updateInfo: (version: String, fileID: String)?
    @State private var showUpdateAlert = false
    @State private var updateError = false
    @State private var showCellularHandshakeWarning = false
    @State private var uploadingDiagnostic = false
    @Environment(\.scenePhase) private var scenePhase

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.1.0"
    }

    private var disclaimerAgreed: Bool {
        UserDefaults.standard.integer(forKey: ShibaDisclaimer.agreedVersionKey) >= ShibaDisclaimer.version
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    HStack {
                        Text("設定")
                            .font(.title2.bold())
                            .foregroundStyle(ShibaTheme.navy)
                        Spacer()
                        Text("版本 \(appVersion)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    connectionCard
                    signingCard
                    permissionCard
                    linksCard
                    backupCard
                    diagnosticCard
                    if auth.isLoggedIn {
                        fieldLinkCard
                    }
                    aboutCard
                    LoginCard()
                }
                .padding(14)
            }
            .background(ShibaTheme.background.ignoresSafeArea())
            .navigationBarHidden(true)
            .onAppear { refreshStatuses() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { refreshStatuses() }
            }
            .sheet(isPresented: $showPairingImporter) {
                PairingDocumentPicker(
                    onPick: { url in
                        showPairingImporter = false
                        do {
                            try pairing.importPairing(from: url)
                            alertText = "配對檔匯入成功。"
                        } catch {
                            alertText = "匯入失敗：\(error.localizedDescription)"
                        }
                    },
                    onCancel: { showPairingImporter = false }
                )
                .ignoresSafeArea()
            }
            .fileImporter(isPresented: $showBackupImporter,
                          allowedContentTypes: [.json, .data],
                          allowsMultipleSelection: false) { result in
                handleBackupImport(result)
            }
            .confirmationDialog("還原備份", isPresented: $showRestoreChoice, titleVisibility: .visible) {
                Button("合併還原（略過重複）") { restore(merge: true) }
                Button("覆蓋還原（取代現有資料）", role: .destructive) { restore(merge: false) }
                Button("取消", role: .cancel) { pendingRestoreData = nil }
            } message: {
                Text("合併會保留現有路線與腳印；覆蓋會以備份內容完全取代。")
            }
            .alert("ShiBaGPS", isPresented: Binding(
                get: { alertText != nil },
                set: { if !$0 { alertText = nil } }
            )) {
                Button("好", role: .cancel) { alertText = nil }
            } message: {
                Text(alertText ?? "")
            }
            .alert("發現新版本", isPresented: $showUpdateAlert) {
                Button("下載新版 IPA") {
                    if let info = updateInfo,
                       let url = URL(string: "https://drive.google.com/uc?export=download&id=\(info.fileID)") {
                        UIApplication.shared.open(url)
                    }
                }
                Button("開啟雲端資料夾") {
                    openURL(Self.driveFolderURL)
                }
                Button("稍後再說", role: .cancel) {}
            } message: {
                Text("ShiBaGPS iOS \(updateInfo?.version ?? "") 已發佈（目前版本 \(appVersion)）。下載 IPA 後，用電腦 Sideloadly 覆蓋安裝重新簽名，資料都會保留。每 7 天內一定要連電腦重新簽名一次。")
            }
            .alert("檢查更新失敗", isPresented: $updateError) {
                Button("開啟雲端資料夾") { openURL(Self.driveFolderURL) }
                Button("好", role: .cancel) {}
            } message: {
                Text("無法讀取雲端資料夾，請確認網路連線後再試，或直接開啟雲端資料夾下載最新版。")
            }
        }
    }

    static let driveFolderID = UpdateChecker.driveFolderID
    static let driveFolderURL = UpdateChecker.driveFolderURL

    /// 手動檢查更新（開啟自動檢查在 RootView，邏輯共用 UpdateChecker）。
    private func checkForUpdate() {
        guard !checkingUpdate else { return }
        checkingUpdate = true
        Task {
            defer { checkingUpdate = false }
            do {
                let latest = try await UpdateChecker.fetchLatest()
                if latest.isNewerThanCurrent {
                    updateInfo = (latest.version, latest.fileID)
                    showUpdateAlert = true
                } else {
                    alertText = "目前版本已達最新（\(appVersion)）。"
                }
            } catch {
                updateError = true
            }
        }
    }

    // MARK: - 連線狀態

    private var connectionCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("連線狀態").font(.headline).foregroundStyle(ShibaTheme.navy)

            if pairing.hasPairingFile {
                Label("已載入合法信任憑證（RPPairing）", systemImage: "checkmark.seal.fill")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(ShibaTheme.green)
            } else {
                Label("尚未配對：請先完成本機配對或匯入配對檔", systemImage: "exclamationmark.circle.fill")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(ShibaTheme.orange)
            }
            NavigationLink {
                PairOnDeviceView()
            } label: {
                rowLabel(icon: "iphone.gen3", title: "在本機配對（iOS 27 免電腦）")
            }
            .buttonStyle(.plain)
            Button {
                showPairingImporter = true
            } label: {
                rowLabel(icon: "square.and.arrow.down", title: "匯入配對檔（iOS 18–26）")
            }
            .buttonStyle(.plain)
            Button {
                do {
                    try pairing.importPairingFromClipboard()
                    alertText = "已從剪貼簿匯入配對檔。"
                } catch {
                    alertText = "匯入失敗：\(error.localizedDescription)"
                }
            } label: {
                rowLabel(icon: "doc.on.clipboard", title: "從剪貼簿貼上配對檔")
            }
            .buttonStyle(.plain)
            if pairing.hasPairingFile {
                Button(role: .destructive) {
                    do {
                        try pairing.removePairing()
                        alertText = "已移除配對檔。"
                    } catch {
                        alertText = "移除失敗：\(error.localizedDescription)"
                    }
                } label: {
                    rowLabel(icon: "trash", title: "移除配對檔", tint: ShibaTheme.red)
                }
                .buttonStyle(.plain)
            }

            Divider()

            Text("本機迴圈通道（LocalDevVPN／Clash Mi）").font(.headline).foregroundStyle(ShibaTheme.navy)
            HStack(spacing: 10) {
                Image(systemName: "lock.shield.fill")
                    .foregroundStyle(ShibaTheme.blue)
                    .frame(width: 24)
                Text("Tunnel IP").font(.subheadline).foregroundStyle(ShibaTheme.navy)
                Spacer()
                Circle().fill(vpnConnected ? ShibaTheme.green : ShibaTheme.orange)
                    .frame(width: 9, height: 9)
                Text(LocalDevVPN.detectedTunnelIP ?? "未連線")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            }
            ShibaPrimaryButton(title: vpnInstalled ? "開啟 LocalDevVPN 連線"
                                        : (clashMiInstalled ? "開啟 Clash Mi 連線" : "安裝 Clash Mi（免費）"),
                               systemImage: "lock.shield.fill") {
                LocalDevVPN.openTunnelApp()
            }

            Button {
                NetworkInterfaceCheck.current { usesCellular, usesWiFi in
                    if usesCellular && !usesWiFi {
                        showCellularHandshakeWarning = true
                    } else {
                        session.testHandshake(pairing: pairing)
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    if session.handshakeState == .testing {
                        ProgressView().tint(.white)
                    } else {
                        Text("📡").font(.title3)
                    }
                    Text(session.handshakeState == .testing ? "握手測試中…" : "測試通道握手（準備連線）")
                        .font(.headline)
                    Spacer()
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 16).padding(.vertical, 14)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(session.handshakeState == .testing ? ShibaTheme.navy.opacity(0.55) : ShibaTheme.blue))
                .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(session.handshakeState == .testing)

            handshakeResultView
                .alert("目前使用行動網路", isPresented: $showCellularHandshakeWarning) {
                    Button("仍要嘗試") { session.testHandshake(pairing: pairing) }
                    Button("取消", role: .cancel) {}
                } message: {
                    Text("偵測到行動數據開啟且未連 Wi-Fi，這種情況下握手常失敗（Connection Reset）。建議照下方 SOP：先連 Wi-Fi，或暫時關閉行動數據再握手，成功後立刻開回。")
                }

            VStack(alignment: .leading, spacing: 4) {
                Text("行動網路免 Wi-Fi 巡航 SOP（通道驗收秘訣）")
                    .font(.subheadline.weight(.bold)).foregroundStyle(ShibaTheme.navy)
                Text("1. 確認迴圈隧道已連線（LocalDevVPN 按 Connect，或 Clash Mi 的 Loopback 已連線）。")
                Text("2. 下拉控制中心，暫時關閉「行動數據」（或先連著 Wi-Fi）。")
                Text("3. 按上方「📡 測試通道握手（準備連線）」。")
                Text("4. 握手成功後，立刻開回行動數據，即可全程使用 4G／5G 行動網路正常巡航。")
            }
            .font(.caption).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .shibaCard()
    }

    @ViewBuilder
    private var handshakeResultView: some View {
        switch session.handshakeState {
        case .idle, .testing:
            EmptyView()
        case .success(let ms, let channelIP, _):
            VStack(alignment: .leading, spacing: 4) {
                Text("✅ 握手成功")
                    .font(.subheadline.weight(.bold)).foregroundStyle(ShibaTheme.green)
                Text("通道 \(channelIP)・耗時 \(ms) ms，連線已保持暖機，現在瞬移／跑路線會直接沿用。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(ShibaTheme.green.opacity(0.12)))
        case .failure(let title, let advice):
            VStack(alignment: .leading, spacing: 4) {
                Text("❌ 握手失敗：\(title)")
                    .font(.subheadline.weight(.bold)).foregroundStyle(ShibaTheme.red)
                Text(advice)
                    .font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(ShibaTheme.red.opacity(0.10)))
        }
    }

    // MARK: - 簽名到期倒數

    /// 免費簽名約 7 天到期。以「此版本第一次開啟時間」推估安裝時間：
    /// 版本號變更（覆蓋安裝新版）時重置記錄；bundle 修改時間只在合理範圍
    /// （2024 年後且不晚於現在）才採用，側載後 bundle 時間常是 1970 年附近不可信。
    private var signingExpiry: (expiry: Date, remaining: TimeInterval) {
        let defaults = UserDefaults.standard
        let versionKey = "shiba.signing.recordedVersion"
        let dateKey = "shiba.signing.recordedDate"
        let now = Date()
        let recorded = defaults.double(forKey: dateKey)
        let recordedDate = recorded > 0 ? Date(timeIntervalSince1970: recorded) : nil
        let recordedValid = recordedDate.map {
            $0 > Date(timeIntervalSince1970: 1_704_067_200) && $0 <= now.addingTimeInterval(3600)
        } ?? false
        let install: Date
        if defaults.string(forKey: versionKey) == appVersion, recordedValid, let recordedDate {
            install = recordedDate
        } else {
            let bundlePath = Bundle.main.bundlePath
            let modified = (try? FileManager.default.attributesOfItem(atPath: bundlePath)[.modificationDate] as? Date) ?? nil
            if let modified,
               modified > Date(timeIntervalSince1970: 1_704_067_200),
               modified <= now.addingTimeInterval(3600),
               modified > now.addingTimeInterval(-7 * 24 * 3600) {
                install = modified
            } else {
                install = now
            }
            defaults.set(appVersion, forKey: versionKey)
            defaults.set(install.timeIntervalSince1970, forKey: dateKey)
        }
        let expiry = install.addingTimeInterval(7 * 24 * 3600)
        return (expiry, expiry.timeIntervalSinceNow)
    }

    private var signingCard: some View {
        let info = signingExpiry
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy/MM/dd HH:mm"
        let days = max(0, Int(info.remaining) / 86400)
        let hours = max(0, (Int(info.remaining) % 86400) / 3600)
        return VStack(alignment: .leading, spacing: 8) {
            Text("免費簽名到期倒數").font(.headline).foregroundStyle(ShibaTheme.navy)
            HStack(spacing: 10) {
                Image(systemName: info.remaining < 86400 ? "clock.badge.exclamationmark.fill" : "clock.fill")
                    .foregroundStyle(info.remaining < 86400 ? ShibaTheme.red : ShibaTheme.blue)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text("預計到期：\(formatter.string(from: info.expiry))")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(ShibaTheme.navy)
                    Text(info.remaining > 0
                         ? "還剩 \(days) 天 \(hours) 小時；重新簽名覆蓋安裝後，倒數自動重置為 7 天。"
                         : "簽名可能已到期，請用 Sideloadly 重新簽名覆蓋安裝（資料保留）。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .shibaCard()
    }

    // MARK: - 權限檢核

    private var permissionCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("核心權限檢核").font(.headline).foregroundStyle(ShibaTheme.navy)
            permissionRow(icon: "location.fill", title: "定位權限", value: locationStatus,
                          ok: locationStatus == "已授權")
            permissionRow(icon: "wifi", title: "區域網路", value: "配對時系統詢問，請允許", ok: nil)
            permissionRow(icon: "bell.fill", title: "通知權限", value: notificationStatus,
                          ok: notificationStatus == "已授權")
            permissionRow(icon: "heart.fill", title: "健康連接（步數）",
                          value: health.isAvailable ? (health.authorized ? "已授權" : "尚未授權，點此授權") : "裝置不支援",
                          ok: health.authorized) {
                // HealthKit 不能靠跳 App 設定頁授權，必須直接向系統請求。
                health.requestAuthorization()
            }
            if let detail = health.authDetail {
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Text("健康列點下去會直接請求 Apple 健康授權；其他列前往系統設定調整。")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .shibaCard()
    }

    private func permissionRow(icon: String, title: String, value: String, ok: Bool?,
                               action: (() -> Void)? = nil) -> some View {
        Button {
            if let action { action() } else { openSystemSettings() }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .foregroundStyle(ShibaTheme.blue)
                    .frame(width: 24)
                Text(title).font(.subheadline).foregroundStyle(ShibaTheme.navy)
                Spacer()
                Text(value).font(.caption).foregroundStyle(.secondary)
                if let ok {
                    Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                        .foregroundStyle(ok ? ShibaTheme.green : ShibaTheme.orange)
                }
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - 連結

    private var linksCard: some View {
        VStack(spacing: 10) {
            Button {
                checkForUpdate()
            } label: {
                HStack(spacing: 8) {
                    if checkingUpdate {
                        ProgressView().tint(ShibaTheme.navy)
                    } else {
                        Text("🔄").font(.title3)
                    }
                    Text(checkingUpdate ? "檢查更新中…" : "檢查更新（目前版本 \(appVersion)）").font(.headline)
                    Spacer()
                }
                .foregroundStyle(ShibaTheme.navy)
                .padding(.horizontal, 16).padding(.vertical, 14)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(ShibaTheme.card))
                .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(checkingUpdate)

            Button {
                openURL("https://picmingpxset.vercel.app/")
            } label: {
                HStack(spacing: 8) {
                    Text("🛣").font(.title3)
                    Text("柴狗路線生成器").font(.headline)
                    Spacer()
                    Image(systemName: "arrow.up.right.square").font(.subheadline)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 16).padding(.vertical, 14)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(ShibaTheme.blue))
                .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.plain)

            Button {
                openURL("https://line.me/ti/g2/iXurN_a4Igx90UOYJNT1XqEdLmDSA95IK6mnDg")
            } label: {
                HStack(spacing: 8) {
                    Text("💬").font(.title3)
                    Text("加入 LINE 社群").font(.headline)
                    Spacer()
                    Image(systemName: "arrow.up.right.square").font(.subheadline)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 16).padding(.vertical, 14)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(ShibaTheme.green))
                .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.plain)
        }
    }

    private var fieldLinkCard: some View {
        VStack(spacing: 10) {
            Button {
                openURL("https://picmingpxset.vercel.app/field")
            } label: {
                HStack(spacing: 8) {
                    Text("🌱").font(.title3)
                    Text("柴狗田地登記").font(.headline)
                    Spacer()
                    Image(systemName: "arrow.up.right.square").font(.subheadline)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 16).padding(.vertical, 14)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(ShibaTheme.green))
                .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.plain)
            NavigationLink {
                ChangelogView()
            } label: {
                HStack(spacing: 8) {
                    Text("📜").font(.title3)
                    Text("版本紀錄").font(.headline)
                    Spacer()
                    Image(systemName: "chevron.right").font(.subheadline)
                }
                .foregroundStyle(ShibaTheme.navy)
                .padding(.horizontal, 16).padding(.vertical, 14)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(ShibaTheme.card))
                .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
    }

    // MARK: - 一鍵診斷

    private var diagnosticCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("一鍵診斷程式").font(.headline).foregroundStyle(ShibaTheme.navy)
            Text("檢查配對、迴圈隧道、權限與資料狀態並上傳後台，方便柴柴幫你看問題（不含密碼）。")
                .font(.caption).foregroundStyle(.secondary)
            Button {
                runDiagnostic()
            } label: {
                HStack(spacing: 6) {
                    if uploadingDiagnostic { ProgressView().tint(.white) }
                    Text(uploadingDiagnostic ? "診斷上傳中…" : "🩺 一鍵診斷並上傳")
                        .font(.subheadline.weight(.bold))
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(ShibaTheme.blue))
                .contentShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(uploadingDiagnostic)
        }
        .padding(16)
        .shibaCard()
    }

    private func runDiagnostic() {
        uploadingDiagnostic = true
        let tunnelIP = LocalDevVPN.detectedTunnelIP ?? "未連線"
        let items: [(Bool, String)] = [
            (pairing.hasPairingFile, "配對憑證：\(pairing.hasPairingFile ? "已載入" : "未配對")"),
            (LocalDevVPN.isConnected, "迴圈隧道：\(LocalDevVPN.isConnected ? "已連線（\(tunnelIP)）" : "未連線")"),
            (session.simulated != nil, "模擬定位：\(session.simulated != nil ? "已設定" : "尚未瞬移/握手")"),
            (true, "定位權限：\(locationStatus)"),
            (true, "通知權限：\(notificationStatus)"),
            (true, "路徑庫：\(library.routes.count) 條路線・\(library.footprints.count) 個腳印・\(library.tags.count) 個標籤"),
        ]
        let conclusion = items.allSatisfy(\.0) ? "診斷正常" : "診斷有項目需處理"
        let report = (["【ShiBaGPS iOS 一鍵診斷結果】",
                       "App 版本：\(appVersion)",
                       "裝置：\(DiagnosticUpload.deviceModel())",
                       "系統：iOS \(UIDevice.current.systemVersion)"]
            + items.enumerated().map { "\($0.offset + 1). \($0.element.0 ? "✅" : "⚠️") \($0.element.1)" })
            .joined(separator: "\n")
        Task {
            let ok = await DiagnosticUpload.upload(
                appVersion: appVersion,
                userName: UserDefaults.standard.string(forKey: "shiba.diagnosticUserName") ?? "",
                conclusion: conclusion, report: report)
            uploadingDiagnostic = false
            alertText = ok
                ? "診斷已上傳後台（\(conclusion)），柴柴會幫你看。"
                : "診斷上傳失敗，請檢查網路後再試。診斷結果：\n\(report)"
        }
    }

    // MARK: - 備份還原

    private var backupCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("備份與還原").font(.headline).foregroundStyle(ShibaTheme.navy)
            Text("備份全部路線、標籤分類、腳印與設定（\(library.routes.count) 條路線・\(library.footprints.count) 個腳印）。")
                .font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 10) {
                ShareLink(item: backupFileURL()) {
                    HStack(spacing: 6) {
                        Image(systemName: "square.and.arrow.up")
                        Text("匯出備份").font(.subheadline.weight(.bold))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(ShibaTheme.blue))
                    .contentShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                }
                Button {
                    showBackupImporter = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "square.and.arrow.down")
                        Text("還原備份").font(.subheadline.weight(.bold))
                    }
                    .foregroundStyle(ShibaTheme.navy)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(ShibaTheme.background))
                    .contentShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .shibaCard()
    }

    private func backupFileURL() -> URL {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        let name = "ShibaBACKUP_\(formatter.string(from: Date())).json"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        if let data = library.makeBackupData() {
            try? data.write(to: url, options: .atomic)
        }
        return url
    }

    private func handleBackupImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            do {
                pendingRestoreData = try Data(contentsOf: url)
                showRestoreChoice = true
            } catch {
                alertText = "讀取備份檔失敗：\(error.localizedDescription)"
            }
        case .failure(let error):
            alertText = "還原失敗：\(error.localizedDescription)"
        }
    }

    private func restore(merge: Bool) {
        guard let data = pendingRestoreData else { return }
        pendingRestoreData = nil
        do {
            try library.restore(from: data, merge: merge)
            alertText = merge ? "合併還原完成。" : "覆蓋還原完成。"
        } catch {
            alertText = "還原失敗：備份檔格式不正確。"
        }
    }

    // MARK: - 關於

    private var aboutCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("關於").font(.headline).foregroundStyle(ShibaTheme.navy)
            NavigationLink {
                GuideView()
            } label: {
                rowLabel(icon: "book.fill", title: "使用指南")
            }
            .buttonStyle(.plain)
            NavigationLink {
                DisclaimerView(requiresAgreement: false)
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "shield.fill")
                        .foregroundStyle(ShibaTheme.blue)
                        .frame(width: 24)
                    Text("免責聲明").font(.subheadline).foregroundStyle(ShibaTheme.navy)
                    Spacer()
                    Text(disclaimerAgreed ? "已同意" : "尚未同意")
                        .font(.caption).foregroundStyle(.secondary)
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            HStack(spacing: 10) {
                Image(systemName: "info.circle.fill")
                    .foregroundStyle(ShibaTheme.blue)
                    .frame(width: 24)
                Text("ShiBaGPS iOS").font(.subheadline).foregroundStyle(ShibaTheme.navy)
                Spacer()
                Text("版本 \(appVersion)").font(.caption).foregroundStyle(.secondary)
            }
            Text("定位引擎基於 MIT 授權開源專案 Locus 與 idevice 函式庫，介面與功能為 ShiBaGPS 原創設計。")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .shibaCard()
    }

    // MARK: - 共用列

    private func statusRow(icon: String, title: String, value: String, ok: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(ShibaTheme.blue)
                .frame(width: 24)
            Text(title).font(.subheadline).foregroundStyle(ShibaTheme.navy)
            Spacer()
            Circle().fill(ok ? ShibaTheme.green : ShibaTheme.orange).frame(width: 9, height: 9)
            Text(value).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
        }
    }

    private func rowLabel(icon: String, title: String, tint: Color = ShibaTheme.navy) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(tint == ShibaTheme.navy ? ShibaTheme.blue : tint)
                .frame(width: 24)
            Text(title).font(.subheadline).foregroundStyle(tint)
            Spacer()
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
    }

    private func refreshStatuses() {
        vpnConnected = LocalDevVPN.isConnected
        vpnInstalled = LocalDevVPN.isInstalled
        clashMiInstalled = LocalDevVPN.isClashMiInstalled
        pairing.refresh()
        health.refreshAuthorization()
        switch CLLocationManager().authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse: locationStatus = "已授權"
        case .denied, .restricted: locationStatus = "已拒絕"
        case .notDetermined: locationStatus = "尚未詢問"
        @unknown default: locationStatus = "未知"
        }
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            let text: String
            switch settings.authorizationStatus {
            case .authorized, .provisional, .ephemeral: text = "已授權"
            case .denied: text = "已拒絕"
            case .notDetermined: text = "尚未詢問"
            @unknown default: text = "未知"
            }
            Task { @MainActor in notificationStatus = text }
        }
    }

    private func openSystemSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }

    private func openURL(_ string: String) {
        if let url = URL(string: string) {
            UIApplication.shared.open(url)
        }
    }
}


/// 一次性偵測目前網路介面（握手前判斷是否行動網路且無 Wi-Fi）。
enum NetworkInterfaceCheck {
    static func current(completion: @escaping (_ usesCellular: Bool, _ usesWiFi: Bool) -> Void) {
        let monitor = NWPathMonitor()
        var finished = false
        monitor.pathUpdateHandler = { path in
            guard !finished else { return }
            finished = true
            monitor.cancel()
            let cellular = path.usesInterfaceType(.cellular)
            let wifi = path.usesInterfaceType(.wifi)
            DispatchQueue.main.async { completion(cellular, wifi) }
        }
        monitor.start(queue: DispatchQueue.global(qos: .userInitiated))
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
            guard !finished else { return }
            finished = true
            monitor.cancel()
            DispatchQueue.main.async { completion(false, false) }
        }
    }
}
