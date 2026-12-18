import CoreLocation
import SwiftUI
import UIKit

/// 🍄 掃菇區（iOS 替代版）：iOS 無法擷取其他 App 畫面，無法像安卓版自動掃菇辨識；
/// 改為手動記錄目前模擬座標的蘑菇種類，一鍵複製遊戲格式分享。
struct MushroomKind: Identifiable, Hashable {
    var id: String
    var displayName: String   // 如「大火蘑菇」
    var gameName: String      // 如「大 火元素蘑菇」
    var category: String
}

enum MushroomCatalog {
    static let categories = ["大屬性蘑菇", "一般屬性蘑菇", "大彩色蘑菇", "一般彩色蘑菇", "小彩色蘑菇", "活動蘑菇"]

    static let all: [MushroomKind] = {
        var kinds: [MushroomKind] = []
        let elements = [("fire", "火", "火元素"), ("water", "水", "水元素"),
                        ("electric", "電", "電元素"), ("crystal", "水晶", "水晶元素"),
                        ("poison", "毒", "毒元素")]
        for (variant, short, game) in elements {
            kinds.append(MushroomKind(id: variant, displayName: "大\(short)蘑菇",
                                      gameName: "大 \(game)蘑菇", category: "大屬性蘑菇"))
        }
        for (variant, short, game) in elements {
            kinds.append(MushroomKind(id: "normal_\(variant)", displayName: "一般\(short)蘑菇",
                                      gameName: "一般 \(game)蘑菇", category: "一般屬性蘑菇"))
        }
        let colors = [("red", "紅", "紅色"), ("blue", "藍", "藍色"), ("yellow", "黃", "黃色"),
                      ("white", "白", "白色"), ("purple", "紫", "紫色"), ("pink", "粉紅", "粉紅色"),
                      ("gray", "灰", "灰色"), ("iceblue", "冰藍", "冰藍")]
        for (sizeID, sizeName, category) in [("big", "大", "大彩色蘑菇"),
                                             ("normal", "一般", "一般彩色蘑菇"),
                                             ("small", "小", "小彩色蘑菇")] {
            for (variant, short, game) in colors {
                kinds.append(MushroomKind(id: "\(sizeID)_\(variant)",
                                          displayName: "\(sizeName)\(short)蘑菇",
                                          gameName: "\(sizeName) \(game)蘑菇",
                                          category: category))
            }
        }
        kinds.append(MushroomKind(id: "event_normal", displayName: "一般活動蘑菇",
                                  gameName: "一般 活動蘑菇", category: "活動蘑菇"))
        kinds.append(MushroomKind(id: "event_giant", displayName: "巨大活動蘑菇",
                                  gameName: "巨大 活動蘑菇", category: "活動蘑菇"))
        return kinds
    }()

    static func kind(id: String) -> MushroomKind? { all.first { $0.id == id } }
}

struct MushroomRecord: Codable, Identifiable {
    var id = UUID()
    var kindID: String
    var latitude: Double
    var longitude: Double
    var createdAt: Date = Date()

    var kind: MushroomKind? { MushroomCatalog.kind(id: kindID) }
    var copyText: String {
        String(format: "%@\n%.6f,%.6f", kind?.gameName ?? "蘑菇", latitude, longitude)
    }
}

@MainActor
final class MushroomStore: ObservableObject {
    @Published var records: [MushroomRecord] = [] { didSet { save() } }
    private let key = "shiba.mushroomRecords"
    private var loading = false

    init() {
        loading = true
        if let data = UserDefaults.standard.data(forKey: key),
           let decoded = try? JSONDecoder().decode([MushroomRecord].self, from: data) {
            records = decoded
        }
        loading = false
    }

    private func save() {
        guard !loading else { return }
        if let data = try? JSONEncoder().encode(records) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    /// 最近用過的種類（常用），依最近記錄排序去重，最多 6 種。
    var recentKinds: [MushroomKind] {
        var seen = Set<String>()
        var result: [MushroomKind] = []
        for record in records {
            guard !seen.contains(record.kindID), let kind = record.kind else { continue }
            seen.insert(record.kindID)
            result.append(kind)
            if result.count >= 6 { break }
        }
        return result
    }
}

struct MushroomView: View {
    @Binding var selectedTab: Int
    @EnvironmentObject private var session: SpoofSession
    @StateObject private var store = MushroomStore()

    @AppStorage("shiba.mushroomKind") private var selectedKindID: String = "fire"
    @State private var searchText = ""
    @State private var alertText: String?
    @State private var showClearConfirm = false

    private var selectedKind: MushroomKind {
        MushroomCatalog.kind(id: selectedKindID) ?? MushroomCatalog.all[0]
    }

    private var filteredKinds: [MushroomKind] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return MushroomCatalog.all }
        return MushroomCatalog.all.filter {
            $0.displayName.contains(query) || $0.gameName.contains(query) || $0.category.contains(query)
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                HStack {
                    Text("🍄 掃菇區")
                        .font(.title2.bold())
                        .foregroundStyle(ShibaTheme.navy)
                    Spacer()
                    Text("已記錄 \(store.records.count) 筆")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                limitationCard
                recordCard
                kindPickerCard
                recordsCard
                scanRouteCard
            }
            .padding(14)
        }
        .background(ShibaTheme.background.ignoresSafeArea())
        .alert("ShiBaGPS", isPresented: Binding(
            get: { alertText != nil },
            set: { if !$0 { alertText = nil } }
        )) {
            Button("好", role: .cancel) { alertText = nil }
        } message: {
            Text(alertText ?? "")
        }
        .confirmationDialog("清空全部蘑菇記錄？", isPresented: $showClearConfirm, titleVisibility: .visible) {
            Button("清空", role: .destructive) { store.records.removeAll() }
            Button("取消", role: .cancel) {}
        }
    }

    private var limitationCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("iOS 無法自動掃菇，改手動記錄", systemImage: "exclamationmark.triangle.fill")
                .font(.headline).foregroundStyle(ShibaTheme.orange)
            Text("iOS 系統不允許擷取其他 App 的畫面，所以安卓版的螢幕擷取＋範本自動辨識在 iOS 做不到。這裡改為手動記錄：飛到蘑菇位置、選種類、按記錄，再一鍵複製遊戲格式分享給朋友。")
                .font(.subheadline).foregroundStyle(.secondary).lineSpacing(3)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .shibaCard()
    }

    private var recordCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("記錄目前位置的蘑菇").font(.headline).foregroundStyle(ShibaTheme.navy)
            if let sim = session.simulated {
                Text("目前模擬座標：\(formatCoordinate(sim.latitude, sim.longitude))")
                    .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
            } else {
                Text("目前還沒有模擬定位：請先到首頁瞬移（或設定頁完成通道握手）再回來記錄。")
                    .font(.subheadline).foregroundStyle(ShibaTheme.orange)
            }
            Text("已選種類：\(selectedKind.displayName)（\(selectedKind.gameName)）")
                .font(.subheadline.weight(.semibold)).foregroundStyle(ShibaTheme.blue)
            ShibaPrimaryButton(title: "🍄 記錄這顆蘑菇", systemImage: "plus.circle.fill",
                               enabled: session.simulated != nil) {
                recordCurrent()
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .shibaCard()
    }

    private var kindPickerCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("選擇蘑菇種類（36 種）").font(.headline).foregroundStyle(ShibaTheme.navy)
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("搜尋種類，如：大火、冰藍、巨大", text: $searchText)
                    .autocorrectionDisabled()
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 12).fill(ShibaTheme.background))

            if searchText.isEmpty, !store.recentKinds.isEmpty {
                Text("常用").font(.subheadline.weight(.semibold)).foregroundStyle(ShibaTheme.navy)
                kindGrid(store.recentKinds)
            }
            ForEach(MushroomCatalog.categories, id: \.self) { category in
                let kinds = filteredKinds.filter { $0.category == category }
                if !kinds.isEmpty {
                    Text(category).font(.subheadline.weight(.semibold)).foregroundStyle(ShibaTheme.navy)
                    kindGrid(kinds)
                }
            }
            if filteredKinds.isEmpty {
                Text("找不到符合的種類，請換個關鍵字。")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .shibaCard()
    }

    private func kindGrid(_ kinds: [MushroomKind]) -> some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
            ForEach(kinds) { kind in
                ShibaChip(title: kind.displayName, selected: selectedKindID == kind.id) {
                    selectedKindID = kind.id
                }
            }
        }
    }

    private var recordsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("蘑菇記錄").font(.headline).foregroundStyle(ShibaTheme.navy)
                Spacer()
                if !store.records.isEmpty {
                    Button("清空") { showClearConfirm = true }
                        .font(.subheadline).foregroundStyle(ShibaTheme.red)
                }
            }
            if store.records.isEmpty {
                Text("還沒有記錄。飛到蘑菇旁邊，選好種類按「記錄這顆蘑菇」。")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else {
                ShibaPrimaryButton(title: "📋 一鍵複製全部（遊戲格式）", systemImage: "doc.on.doc.fill") {
                    UIPasteboard.general.string = store.records.map(\.copyText).joined(separator: "\n")
                    alertText = "已複製 \(store.records.count) 筆蘑菇座標，可直接貼上分享。"
                }
                ForEach(store.records) { record in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(record.kind?.gameName ?? "蘑菇")
                                .font(.subheadline.weight(.semibold)).foregroundStyle(ShibaTheme.navy)
                            Text(formatCoordinate(record.latitude, record.longitude))
                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button {
                            UIPasteboard.general.string = record.copyText
                            alertText = "已複製這筆蘑菇座標。"
                        } label: {
                            Image(systemName: "doc.on.doc").foregroundStyle(ShibaTheme.blue)
                        }
                        .buttonStyle(.plain)
                        Button {
                            store.records.removeAll { $0.id == record.id }
                        } label: {
                            Image(systemName: "trash").foregroundStyle(ShibaTheme.red)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.vertical, 4)
                    if record.id != store.records.last?.id {
                        Divider()
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .shibaCard()
    }

    private var scanRouteCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("🛣 掃菇路線").font(.headline).foregroundStyle(ShibaTheme.navy)
            Text("想逐點找菇：到「路徑庫」選一條掃菇路線，用巡航模式執行，沿途切回遊戲逐點查看，看到蘑菇就回這裡記錄目前座標。")
                .font(.subheadline).foregroundStyle(.secondary).lineSpacing(3)
            ShibaPrimaryButton(title: "前往路徑庫選路線", systemImage: "road.lanes", color: ShibaTheme.orange) {
                selectedTab = 1
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .shibaCard()
    }

    private func recordCurrent() {
        guard let sim = session.simulated else {
            alertText = "目前還沒有模擬定位，請先到首頁瞬移或完成通道握手。"
            return
        }
        store.records.insert(
            MushroomRecord(kindID: selectedKind.id, latitude: sim.latitude, longitude: sim.longitude),
            at: 0)
        alertText = "已記錄 \(selectedKind.gameName)（\(formatCoordinate(sim.latitude, sim.longitude))）。"
    }
}
