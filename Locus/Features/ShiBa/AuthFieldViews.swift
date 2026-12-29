import CoreLocation
import SwiftUI
import UIKit

/// 設定區最下方登入區（比照安卓；未登入不顯示任何隱藏功能入口）。
struct LoginCard: View {
    @EnvironmentObject private var auth: AuthManager
    @State private var account = ""
    @State private var password = ""
    @State private var identity = ""
    @State private var showRegister = false
    @State private var showChangePassword = false
    @State private var oldPassword = ""
    @State private var newPassword = ""
    @State private var busy = false
    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if auth.isLoggedIn {
                HStack {
                    Text("👤 \(auth.displayName)").font(.headline).foregroundStyle(ShibaTheme.navy)
                    Spacer()
                    Button("🔑 變更密碼") { showChangePassword = true }
                        .font(.subheadline.weight(.semibold))
                    Button("登出", role: .destructive) { auth.logout() }
                        .font(.subheadline.weight(.semibold))
                }
            } else {
                Text("登入").font(.headline).foregroundStyle(ShibaTheme.navy)
                TextField("帳號", text: $account)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 10).fill(ShibaTheme.background))
                SecureField("密碼", text: $password)
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 10).fill(ShibaTheme.background))
                HStack(spacing: 10) {
                    Button {
                        busy = true
                        Task {
                            message = await auth.login(account: account, password: password)
                            if message == nil { password = "" }
                            busy = false
                        }
                    } label: {
                        Text(busy ? "登入中…" : "登入")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(RoundedRectangle(cornerRadius: 13).fill(ShibaTheme.blue))
                    }
                    .buttonStyle(.plain)
                    .disabled(busy)
                    Button("📝 註冊點這") { showRegister = true }
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(RoundedRectangle(cornerRadius: 13).fill(ShibaTheme.background))
                }
                Text("管理員送出申請後一天內請找柴柴報到，不然打死")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            if let message {
                Text(message).font(.caption).foregroundStyle(ShibaTheme.orange)
            }
        }
        .padding(16)
        .shibaCard()
        .sheet(isPresented: $showRegister) {
            NavigationStack {
                Form {
                    TextField("身分（顯示名稱）", text: $identity)
                    TextField("帳號", text: $account)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("密碼", text: $password)
                    Button("送出申請（待審核）") {
                        busy = true
                        Task {
                            let error = await auth.register(
                                identity: identity, account: account, password: password)
                            busy = false
                            if let error {
                                message = error
                            } else {
                                message = "申請已送出，管理員核准後即可登入。記得找柴柴報到！"
                                showRegister = false
                            }
                        }
                    }
                    .disabled(busy)
                }
                .navigationTitle("註冊申請")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { showRegister = false }
                    }
                }
            }
            .presentationDetents([.medium])
        }
        .sheet(isPresented: $showChangePassword) {
            NavigationStack {
                Form {
                    SecureField("舊密碼", text: $oldPassword)
                    SecureField("新密碼", text: $newPassword)
                    Button("變更密碼") {
                        busy = true
                        Task {
                            let error = await auth.changePassword(
                                oldPassword: oldPassword, newPassword: newPassword)
                            busy = false
                            message = error ?? "密碼已變更。"
                            if error == nil {
                                oldPassword = ""
                                newPassword = ""
                                showChangePassword = false
                            }
                        }
                    }
                    .disabled(busy)
                }
                .navigationTitle("變更密碼")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { showChangePassword = false }
                    }
                }
            }
            .presentationDetents([.medium])
        }
    }
}

/// 版本紀錄（只登入用戶；最新到最舊，每版加一條）。
struct ChangelogView: View {
    static let entries: [(String, String)] = [
        ("1.4.13", "田地登記執行修正：未登入點田地路線會提示先登入、路線名省略「朵/苗」也認得（例：印度 新花田1 12收）。"),
        ("1.4.12", "登入系統（共用安卓後端、註冊審核）、田地登記連動（預留/第一顆剛開/已全開/新花區）、設定田地連結與版本紀錄。"),
        ("1.4.11", "雲端自動匯入刷盆/純點、資料夾遞迴匯入 GPX、易移/AutoFarm 匯入、🕘紀錄、重複匯入提醒、最佳化路線、複製座標偵測、一鍵診斷上傳。"),
        ("1.4.10", "下一個點位快轉、地圖跟隨模擬位置、執行中路線點位圖釘、進度記憶（繼續/重新開始）。"),
        ("1.4.9", "步數授權修正與簽名工具說明（AltStore/SideStore 才有 HealthKit 權限）。"),
        ("1.4.7", "HealthKit entitlement 嵌入 IPA。"),
        ("1.4.6", "採果改名跳點收果。"),
        ("1.4.5", "安裝流程只留 Sideloadly，每 7 天連電腦覆蓋重簽。"),
        ("1.4.4", "隧道中斷自動重新握手、降級提示不閃退。"),
        ("1.4.3", "炮台一鍵貼上最後一張截圖。"),
        ("1.4.2", "炮台兩步驟（距離確定＋自選初始點）、地名搜尋載入提示。"),
        ("1.4.1", "取消掃菇、炮台截圖瞄準。"),
        ("1.4.0", "柴狗炮台、地名搜尋、掛盆互動範圍、步數剩餘顯示、自動檢查更新。"),
    ]

    var body: some View {
        List(Self.entries, id: \.0) { entry in
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.0).font(.headline).foregroundStyle(ShibaTheme.navy)
                Text(entry.1).font(.subheadline).foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
        }
        .navigationTitle("版本紀錄")
    }
}

/// 執行路線時的田地登記卡（只登入用戶且辨識為田地路徑時顯示）。
struct FieldExecuteCard: View {
    var routeName: String
    var points: [CLLocationCoordinate2D]

    @EnvironmentObject private var auth: AuthManager
    @EnvironmentObject private var field: FieldRegistryClient
    @State private var selectedFlowers: Set<String> = []
    @State private var hours = 23
    @State private var busy = false
    @State private var message: String?

    private static let flowerOptions = [
        "櫻花", "玫瑰", "三色堇", "向日葵", "鬱金香", "繡球花", "牽牛花", "百合",
        "粉蝶花", "紅梅花", "酢漿草", "銀蓮花", "風信子", "勿忘草", "油菜花",
        "康乃馨", "菊花", "牡丹", "彼岸花", "大波斯菊", "梅花", "一般花瓣",
    ]
    private static let colors = ["白色", "黃色", "紅色", "藍色"]

    private var entry: FieldData.Entry? {
        guard auth.isLoggedIn else { return nil }
        return FieldRegistryClient.identify(name: routeName, points: points, isSuper: auth.isSuper)
    }

    /// 未登入但這條是田地路線：給明確提示，避免用戶以為登記壞掉
    /// （只提示要登入，不顯示登記狀態/花種等資料）。
    private var isFieldRouteWhenLoggedOut: Bool {
        guard !auth.isLoggedIn else { return false }
        return FieldRegistryClient.identify(
            name: routeName, points: points, isSuper: false) != nil
    }

    var body: some View {
        if isFieldRouteWhenLoggedOut {
            VStack(alignment: .leading, spacing: 8) {
                Text("🌱 田地登記")
                    .font(.headline).foregroundStyle(ShibaTheme.navy)
                Text("這條是田地登記路線，登入後可在這裡預留登記。請到「設定」最下方登入，再回來點執行。")
                    .font(.subheadline)
                    .foregroundStyle(ShibaTheme.orange)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .shibaCard()
        } else if let entry {
            let record = field.record(for: entry)
            let mine = record?.user == auth.displayName
            let takenByOther = record != nil && record!.state != "free" && !mine && !auth.isSuper
            VStack(alignment: .leading, spacing: 10) {
                Text("🌱 田地登記（\(entry.categoryName)・\(entry.route)）")
                    .font(.headline).foregroundStyle(ShibaTheme.navy)
                if let record, record.state != "free" {
                    Text(statusText(record, mine: mine))
                        .font(.subheadline)
                        .foregroundStyle(record.state == "done" ? ShibaTheme.red : ShibaTheme.orange)
                } else {
                    Text("🟢 還沒種，可以預留。").font(.subheadline).foregroundStyle(ShibaTheme.green)
                }
                if takenByOther {
                    Text("注意‼️這裡有人種了")
                        .font(.title3.bold()).foregroundStyle(ShibaTheme.red)
                } else {
                    flowerPicker
                    HStack(spacing: 8) {
                        ForEach([23, 6, 3], id: \.self) { value in
                            ShibaChip(title: "倒數 \(value) 小時", selected: hours == value) {
                                hours = value
                            }
                        }
                    }
                    actionButtons(entry: entry, record: record, mine: mine)
                }
                if let message {
                    Text(message).font(.caption).foregroundStyle(ShibaTheme.blue)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .shibaCard()
            .task { await field.pollIfNeeded() }
        }
    }

    private func statusText(_ record: FieldRegistryClient.Record, mine: Bool) -> String {
        let state = record.state == "done" ? "🔴 已完成" : "🟡 正在種"
        var text = "\(state)・\(record.user)・\(record.flower)"
        if record.state == "done", let expires = record.expires {
            let remaining = max(0, Int(expires.timeIntervalSinceNow / 60))
            text += "・首棵剩餘 \(remaining / 60) 小時 \(remaining % 60) 分鐘"
        }
        if mine { text += "（你登記的）" }
        return text
    }

    private var flowerPicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("種什麼花（可複選）").font(.subheadline.weight(.semibold))
            ForEach(Self.colors, id: \.self) { color in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Self.flowerOptions, id: \.self) { flower in
                            let label = flower == "櫻花" || flower == "向日葵"
                                || flower == "紅梅花" || flower == "粉蝶花"
                                ? flower : "\(color)\(flower)"
                            ShibaChip(title: label, selected: selectedFlowers.contains(label)) {
                                if selectedFlowers.contains(label) {
                                    selectedFlowers.remove(label)
                                } else {
                                    selectedFlowers.insert(label)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func actionButtons(entry: FieldData.Entry,
                               record: FieldRegistryClient.Record?,
                               mine: Bool) -> some View {
        let flowerText = selectedFlowers.sorted().joined(separator: "、")
        HStack(spacing: 8) {
            if record == nil || record!.state == "free" {
                fieldButton("預留") {
                    guard !flowerText.isEmpty else { message = "請先選花。"; return }
                    await perform(field.write(
                        action: "reserve", entry: entry, owner: auth.displayName,
                        flower: flowerText, status: "busy",
                        expectedOwner: "", expectedStatus: "free",
                        isSuper: auth.isSuper, hours: hours,
                        expires: Date().addingTimeInterval(Double(hours) * 3600)))
                }
            } else if mine || auth.isSuper {
                if record!.state == "busy" {
                    fieldButton("第一顆剛開") {
                        let flower = flowerText.isEmpty ? record!.flower : flowerText
                        guard !flower.isEmpty else { message = "請先選花。"; return }
                        let expires = Date().addingTimeInterval(Double(hours) * 3600)
                        await perform(field.write(
                            action: "reserve", entry: entry, owner: auth.displayName,
                            flower: flower, status: "busy",
                            expectedOwner: record!.user, expectedStatus: "busy",
                            isSuper: auth.isSuper, hours: hours,
                            expires: expires, firstExpires: expires))
                    }
                    fieldButton("🟡 已全開") {
                        let flower = flowerText.isEmpty ? record!.flower : flowerText
                        guard !flower.isEmpty else { message = "請先選花。"; return }
                        let firstExpires = record!.firstExpires
                            ?? Date().addingTimeInterval(Double(hours) * 3600)
                        let error = await field.write(
                            action: "complete", entry: entry, owner: auth.displayName,
                            flower: flower, status: "done",
                            expectedOwner: record!.user, expectedStatus: record!.state,
                            isSuper: auth.isSuper, hours: hours, expires: firstExpires)
                        if error == nil {
                            let remaining = max(0, Int(firstExpires.timeIntervalSinceNow / 60))
                            let first = points.first
                            let coord = first.map {
                                String(format: "%.6f,%.6f", $0.latitude, $0.longitude)
                            } ?? ""
                            UIPasteboard.general.string =
                                "\(entry.route) \(flower) \(coord)\n首棵花點剩餘時間：\(remaining / 60)小時\(remaining % 60)分鐘"
                            message = "已全開，資訊已一鍵複製。"
                        } else {
                            message = error
                        }
                    }
                }
                fieldButton(record!.state == "busy" ? "取消種植" : "清除") {
                    await perform(field.write(
                        action: "register", entry: entry, owner: record!.user,
                        flower: "", status: "free",
                        expectedOwner: record!.user, expectedStatus: record!.state,
                        isSuper: auth.isSuper))
                }
            }
        }
        .disabled(busy)
    }

    private func fieldButton(_ title: String, action: @escaping () async -> Void) -> some View {
        Button {
            busy = true
            Task {
                await action()
                busy = false
            }
        } label: {
            Text(title)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(RoundedRectangle(cornerRadius: 11).fill(ShibaTheme.blue))
        }
        .buttonStyle(.plain)
    }

    private func perform(_ error: String?) async {
        message = error ?? "已同步田地登記網站。"
    }
}
