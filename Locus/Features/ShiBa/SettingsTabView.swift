import CoreLocation
import HealthKit
import SwiftUI
import UniformTypeIdentifiers
import UserNotifications

struct SettingsTabView: View {
    @EnvironmentObject private var session: SpoofSession
    @EnvironmentObject private var pairing: PairingStore
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var health: HealthManager

    @State private var vpnConnected = LocalDevVPN.isConnected
    @State private var vpnInstalled = LocalDevVPN.isInstalled
    @State private var notificationStatus = "檢查中"
    @State private var locationStatus = "檢查中"
    @State private var showPairingImporter = false
    @State private var showBackupImporter = false
    @State private var pendingRestoreData: Data?
    @State private var showRestoreChoice = false
    @State private var alertText: String?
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
                    permissionCard
                    linksCard
                    backupCard
                    aboutCard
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
        }
    }

    // MARK: - 連線狀態

    private var connectionCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("連線狀態").font(.headline).foregroundStyle(ShibaTheme.navy)

            statusRow(icon: "link.circle.fill",
                      title: "配對狀態",
                      value: pairing.hasPairingFile ? "已配對" : "尚未配對",
                      ok: pairing.hasPairingFile)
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

            statusRow(icon: "lock.shield.fill",
                      title: "LocalDevVPN 本機隧道",
                      value: vpnConnected ? "已連線" : (vpnInstalled ? "未連線" : "尚未安裝"),
                      ok: vpnConnected)
            ShibaPrimaryButton(title: vpnInstalled ? "開啟 LocalDevVPN 連線" : "安裝 LocalDevVPN",
                               systemImage: "lock.shield.fill") {
                LocalDevVPN.openOrInstall()
            }
            Text("虛擬定位需要 LocalDevVPN 的本機隧道保持連線；連上後回到 ShiBaGPS 即可瞬移與跑路線。")
                .font(.caption).foregroundStyle(.secondary)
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
                          value: health.isAvailable ? (health.authorized ? "已授權" : "尚未授權") : "裝置不支援",
                          ok: health.authorized)
            Text("點任一列可前往系統設定調整權限。")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .shibaCard()
    }

    private func permissionRow(icon: String, title: String, value: String, ok: Bool?) -> some View {
        Button {
            openSystemSettings()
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
