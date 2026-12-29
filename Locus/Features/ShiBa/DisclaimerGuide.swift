import Foundation
import SwiftUI

enum ShibaDisclaimer {
    static let version = 1
    static let agreedVersionKey = "shiba.disclaimerAgreedVersion"

    struct Section: Identifiable {
        var id: String { heading }
        var heading: String
        var body: String
        var danger: Bool = false
    }

    static let intro = "感謝您使用「ShiBaGPS」（以下簡稱「本軟體」）。在使用本軟體所提供之任何功能前，請您務必仔細閱讀並充分理解本免責聲明之全部條款："

    static let sections: [Section] = [
        Section(
            heading: "一、學習與研究用途限定",
            body: "本軟體所提供之「虛擬定位」、「路線自動移動」、「搖桿」、「步數寫入」等功能，僅供個人技術學習、軟體開發測試與學術研究交流使用。嚴禁用於任何商業牟利、非法侵入、散播惡意程式或損害第三方利益之活動。"
        ),
        Section(
            heading: "二、遵守第三方服務條款",
            body: "使用者在使用本軟體與第三方應用程式（包括但不限於各類手機遊戲、社群通訊、地圖導航應用等）互動時，應自行嚴格遵守該第三方平台之「服務條款（Terms of Service）」及「使用者協議規範」。"
        ),
        Section(
            heading: "三、帳號風險與責任免除",
            body: "使用模擬定位或自動化工具可能存在違反第三方服務規章而遭到警告、軟鎖、降權或永久封禁（Ban）之風險。任何因使用本軟體所導致之帳號受罰、遊戲資產損失、資料損毀或其他直接／間接損害，均由使用者本人承擔全部後果，本軟體及其開發者概不承擔任何法律、行政或民事損害賠償責任。",
            danger: true
        ),
        Section(
            heading: "四、真實定位與安全規範",
            body: "本軟體產生的虛擬 GPS 座標嚴禁應用於任何涉及緊急求援、醫療導航、道路駕駛安全、差勤打卡造假或其他具法律效益之真實生活場景。若因不當使用觸犯相關法規，使用者須自行承擔全部法律責任。"
        ),
        Section(
            heading: "五、條款之同意與接受",
            body: "當您繼續使用本軟體之任何功能時，即視為您已完整閱讀、完全理解並同意無條件遵守本聲明之全部條款。若您不同意本聲明書之任一部分，請立即停止使用本工具並將其解除安裝。"
        ),
    ]
}

struct DisclaimerView: View {
    /// true = 首次開啟的同意流程；false = 設定頁重看。
    var requiresAgreement: Bool
    var onAgree: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var checked = false

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("🛡 免責聲明書（無責條款）")
                        .font(.title3.bold())
                        .foregroundStyle(ShibaTheme.navy)
                    Text(ShibaDisclaimer.intro)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    ForEach(ShibaDisclaimer.sections) { section in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(section.heading)
                                .font(.headline)
                                .foregroundStyle(section.danger ? ShibaTheme.red : ShibaTheme.navy)
                            Text(section.body)
                                .font(.subheadline)
                                .foregroundStyle(.primary)
                                .lineSpacing(3)
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .shibaCard()
                    }
                }
                .padding(16)
            }

            if requiresAgreement {
                VStack(spacing: 12) {
                    Button {
                        checked.toggle()
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: checked ? "checkmark.square.fill" : "square")
                                .font(.title3)
                                .foregroundStyle(checked ? ShibaTheme.blue : .secondary)
                            Text("我已詳細閱讀並同意上述免責聲明條款")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(ShibaTheme.navy)
                            Spacer()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    HStack(spacing: 10) {
                        Button("關閉") {
                            exit(0)
                        }
                        .font(.headline)
                        .foregroundStyle(.secondary)
                        .frame(width: 90)
                        .padding(.vertical, 13)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(ShibaTheme.card))
                        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                        ShibaPrimaryButton(title: "同意並進入", systemImage: "checkmark.circle.fill",
                                           enabled: checked) {
                            UserDefaults.standard.set(ShibaDisclaimer.version,
                                                      forKey: ShibaDisclaimer.agreedVersionKey)
                            onAgree?()
                        }
                    }
                }
                .padding(16)
                .background(ShibaTheme.background)
            }
        }
        .background(ShibaTheme.background.ignoresSafeArea())
        .navigationTitle("免責聲明")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct GuideView: View {
    private let items: [(String, String, String)] = [
        ("arrow.down.app.fill", "安裝與更新",
         "第一次安裝需要電腦：用 Sideloadly（Windows／Mac）以你的 Apple ID 簽名安裝 IPA，裝好後到 iPhone「設定 → 一般 → VPN 與裝置管理」點你的 Apple ID 按「信任」，才能打開 ShiBaGPS。免費簽名 7 天到期、同時最多 3 個側載 App（ShiBaGPS＋動態島擴充佔 2 個；迴圈隧道 App 從 App Store 下載，不佔名額）。迴圈隧道二選一：已安裝的 LocalDevVPN（已下架，請勿刪除）或免費的 Clash Mi（新用戶用這個，檢核網站有 Loopback 匯入教學）。新版發佈在 Google 雲端資料夾 ShiBaGPS-iOS，開啟 App 時會自動背景檢查更新，有新版才跳提示（沒有不打擾），也可到「設定」按「🔄 檢查更新」手動比對並下載最新版，覆蓋安裝資料保留。"),
        ("figure.walk.circle.fill", "第一次使用：配對＋隧道",
         "iOS 27 以上可直接在手機上配對：到「設定」按「在本機配對」，依畫面指示到系統設定輸入六位數代碼。iOS 18–26 請先用電腦產生 RPPairing 配對檔，再到設定匯入。配對完成後，開啟迴圈隧道連線（已安裝的 LocalDevVPN，或新用戶安裝免費的 Clash Mi 並匯入 Loopback 設定），虛擬定位才能運作。"),
        ("antenna.radiowaves.left.and.right", "通道握手測試（行動網路巡航）",
         "到「設定」的「本機迴圈通道（LocalDevVPN／Clash Mi）」按「📡 測試通道握手（準備連線）」，ShiBaGPS 會用配對憑證真的建立定位模擬連線驗證，成功會顯示耗時並保持連線暖機，首頁狀態膠囊顯示「通道已握手」。行動網路免 Wi-Fi SOP：1. 確認迴圈隧道已連線（LocalDevVPN／Clash Mi Loopback）；2. 下拉控制中心暫時關閉「行動數據」（或先連著 Wi-Fi）；3. 按「測試通道握手」；4. 握手成功後立刻開回行動數據，即可全程使用 4G／5G 正常巡航。設定頁也會顯示免費簽名預計到期倒數（以此版本第一次開啟時間起算 7 天），重新簽名覆蓋安裝新版後自動重置。若握手失敗，畫面會顯示診斷階段與錯誤碼，並依序檢查：①先連 Wi-Fi 或暫關行動數據再握手；②迴圈隧道已連線；③移除配對檔後重新在本機配對；④開發者模式已開啟。"),
        ("arrow.triangle.2.circlepath.circle.fill", "每 7 天連電腦重新簽名（Sideloadly）",
         "ShiBaGPS 用電腦 Sideloadly 簽名安裝。免費簽名 7 天到期，每 7 天內一定要連電腦，用 Sideloadly 把 IPA 覆蓋安裝重新簽名一次，路線、標籤、腳印與設定都會保留；到期沒重簽 App 就打不開，設定頁有到期倒數，建議到期前先重簽。有新版時下載最新 IPA，一樣用 Sideloadly 覆蓋安裝。免費簽名同時最多 3 個名額：ShiBaGPS＋動態島擴充佔 2 個。閃退排查：開啟就閃退，多半是簽名到期或擴充問題，先連電腦 Sideloadly 重簽；握手失敗，先關其他 VPN、只留 Clash Mi Loopback 或 LocalDevVPN 這一條迴圈隧道再重連，仍失敗就移除配對檔重新配對。路線運行中若隧道中斷，ShiBaGPS 會顯示原因並自動重新握手最多 3 次（間隔 2／5／10 秒），失敗會停止並提示手動處理，不會無限重試耗電。"),
        ("paperplane.fill", "首頁瞬移與地名搜尋",
         "在「瞬移」分頁輸入座標（緯度, 經度，含負經度）按「🚀 一鍵起飛」；留空則飛到地圖中央紅色十字的位置。也可以輸入城市／鄉鎮／國家／地標（如 101大樓、羅浮宮、自由女神）按放大鏡搜尋，多個結果會跳清單，點選移動地圖、按「起飛」直接飛過去。拖動地圖即可瞄準。右側按鈕可回到目前位置、切換地圖圖層、開搖桿、停止並還原真實定位。"),
        ("scope", "💥 柴狗炮台（iOS 版）",
         "兩步驟操作。第一步輸入距離：先在遊戲探險頁看與目標的距離，切回 ShiBaGPS 首頁「💥 炮台」分頁輸入距離（公尺，支援大數字如 2032762，會記住上次輸入），按「確定」鎖定距離進入瞄準（要改按「改距離」）。第二步瞄準方向，初始點由你自己選、不要固定在畫面中央：①地圖瞄準：點一下設定初始點（對準藍點），再拖拉畫線到目標方向（線長不管、只取方向），初始點之後仍可拖移微調，也可用方位盤滑桿調整；初始點只是方向參考，實際發射起點仍是目前模擬定位。②📸 截圖瞄準（更準）：先在遊戲地圖讓藍點與目標同框截圖（藍點不一定在中央），回炮台按「📸 截圖瞄準」，再按「📸 貼上最後一張截圖」就會自動讀相簿裡最新截圖（第一次會請求相簿權限，只讀最後一張供瞄準、不上傳；也可以相簿選取或剪貼簿貼上），點一下設定初始點對準截圖中的藍點，再拖拉畫線到目標，方位角自動同步；若遊戲地圖有旋轉、不是正北朝上，調整「北向偏移」滑桿，讓預覽右上角指南針與遊戲地圖的北向一致（偏移會記住）。瞄準後按「💥 發射」（按鈕會顯示距離與方位角）即以測地線公式算落點瞬移，並顯示落點座標與方位角，發射後切回遊戲確認。與安卓版差異：iOS 不能懸浮窗覆蓋遊戲，所以需切回 ShiBaGPS 操作、發射後切回遊戲，移動結果相同。使用前請先瞬移一次或完成通道握手，讓程式知道目前模擬定位。"),
        ("gauge.with.needle", "移動速度",
         "點首頁上方速度膠囊可選 5／10／18／30 km/h 或自訂 0.5–60 km/h，設定會自動保存，並套用到路線執行與搖桿。"),
        ("road.lanes", "首頁畫路線",
         "切到「路線」分頁，點地圖加入編號點位，或按「加入點位」用十字座標加入。「點位清單」可拖拉排序與刪除；「保存路線」存入路徑庫（預設名稱如「台灣 19點」）；「執行」直接選擇模式開始跑。"),
        ("play.circle.fill", "四種執行模式",
         "巡航：依點位順序移動，可設圈數（0＝無限）與回到起點／折返。繞圈種花：每點為中心繞圓（半徑預設 28 公尺、起訖停留可調）。跳點收果：西邊 10 公尺停 1 秒、東移停 3 秒、瞬移下一點。掛盆：逐點瞬移停留（秒數可調，預設 300 秒），另有「互動範圍」欄位（預設 10 公尺、可手動輸入並保存）：停留期間以座標為中心、該半徑繞圈（時速用首頁速度設定），時間到瞬移下一點同樣繞，設 0 則原地停留。執行前請確認逐步寫入步數與遊戲內腳印已開啟。路線執行中首頁進度卡有「⏭ 下一個點位」快轉鈕：按了立即跳過目前正在前往／停留的點前往下一個路徑點（繞圈種花跳下一個中心點重新繞圈、掛盆跳下一個點重新計停留；最後一個點按了進下一圈或結束；暫停中按了跳點後維持暫停，按繼續才移動）。執行中地圖鏡頭會平滑跟隨目前模擬位置（紅色狗掌），你手動拖地圖後會暫停跟隨約 10 秒再恢復，不會跟你搶地圖。執行中首頁地圖會畫出整條路線連線與每個座標點的編號圖釘：目前目標點紅色放大、已走過的點淡化、未走的藍色；點位很多時自動改小圓點只標部分編號，停止後清除執行路線顯示、不影響草稿點。進度記憶：暫停或停止路線時會自動保存進度（模式、目前點位、圈數與參數，不同路線各自記憶），下次點擊執行同一條路線會彈窗詢問「繼續上次進度」或「重新開始」；選重新開始會清除該進度從頭跑，路線點位變更導致進度失效時會自動忽略。"),
        ("gamecontroller.fill", "搖桿",
         "先瞬移到目標附近，點右側搖桿按鈕叫出搖桿，拖動即可朝該方向移動，速度依上方膠囊設定。"),
        ("cloud.fill", "雲端自動匯入與外部匯入",
         "開啟程式約 2.5 秒後會自動檢查雲端：刷盆資料夾的新 GPX 自動匯入路徑庫並歸「掛盆路線」標籤，純點資料夾的新檔（docx/txt/gpx）自動匯入腳印並歸「純點座標」標籤；沒有新檔完全不提醒，已匯入的不會重複匯入，刪掉也不會再匯回來。路徑庫「匯入路線」也支援易移備份、AutoFarm .route.json 與備份 ZIP（書籤進腳印，含帳號的設定檔不讀）；「匯入資料夾」可遞迴匯入整個資料夾的 GPX，資料夾名自動變標籤、路線名以檔名為準。重複匯入同一條路線會先提醒。路線卡的魔杖按鈕可最佳化路線（第一點固定，改為閉合迴圈總長最短順序）。路徑庫「🕘 紀錄」分頁看最近瞬移點與最近執行路線（各上限 100），可清空紀錄。"),
        ("doc.on.clipboard.fill", "複製座標自動偵測",
         "在其他 App 複製座標後回到 ShiBaGPS 展開瞬移，欄位會自動預填並顯示「已偵測複製的座標」，按一鍵起飛即可。"),
        ("stethoscope", "一鍵診斷程式",
         "設定頁「🩺 一鍵診斷並上傳」會檢查配對憑證、迴圈隧道、模擬定位與權限狀態並上傳後台（不含密碼），方便柴柴幫你看問題。"),
        ("pawprint.fill", "路徑庫：腳印與路線",
         "上方子分頁切換腳印／路線。路線可匯入 GPX（名稱以檔名為準）或貼上座標建立；卡片可執行、釘選、加標籤、分享（9 程式收果版）、編輯座標、刪除。標籤分類可新增、長按改名／刪除，一條路線可多標籤；排序支援時間、名稱、置頂、近期使用；多選可批次刪除與加入標籤。腳印卡片按「瞬移」直接飛過去。"),
        ("figure.walk", "步數寫入",
         "先在步數頁按「授權健康步數」（設定頁健康列也可直接請求），跳出 Apple 健康彈窗後開啟步數。注意：Sideloadly 與 iloader Import IPA 都不會 provision HealthKit 權限，授權會失敗並顯示錯誤碼；要用步數請用 AltStore／SideStore 從 ShiBaGPS 來源或 IPA 覆蓋安裝（資料保留，安裝時保留動態島擴充）後回來再按授權，或付費開發者帳號簽名。若彈窗不再出現（先前按過不允許），到「設定 › 健康 › 資料取用與裝置 › ShiBaGPS」開啟步數。步頻 1–4 步/秒（散步 1.2／健走 1.8／快走 2.5／慢跑 3.3），每 20 秒平滑切片寫入並 ±10% 擾動。可設目標步數與單日安全上限（預設 30000），或用快速增加一次寫入。開啟「根據運行路線逐步寫入」後，路線執行時自動寫步數。步數寫入開啟且有目標時，首頁上方固定橫幅與動態島／鎖屏會即時顯示「已寫入 X 步／剩餘 Y 步」，沒開啟不顯示。"),
        ("gearshape.fill", "設定：備份與還原",
         "設定頁可檢核配對、迴圈隧道與各項權限狀態，開啟柴狗路線生成器與 LINE 社群。備份會匯出全部路線、標籤、腳印與設定為 JSON；還原可選擇合併（略過重複）或覆蓋。"),
        ("square.and.arrow.up.fill", "分享路線（9 程式版本）",
         "路徑庫路線卡片按分享圖示，只分享收果版（原始座標依序＋幾何中心終點）。可勾選 9 個程式版本（Easy GPS Mock／JoyStick／Flashman／iAnyGo／藍色地圖／PoGoskill／魅影／FakeGPS／Lockito，勾選會記住），「分享已選版本」打包 ZIP、「一鍵全部打包」9 個全包，檔名為「路線名稱_版本名_收果版.gpx」。按「☁️ 上傳到 Gofile」會把勾選檔案逐一分開上傳到同一資料夾取得連結（沒勾選上傳全部 9 個），收件者進連結自選下載；部分失敗可只重試失敗檔。"),
        ("clock.badge.exclamationmark.fill", "執行前時區提示",
         "路線在台灣以外地區執行前，會彈窗提示如「當前路線為美國東岸，當地時間 08:30」，按「確定執行」才開始；台灣時區路線不彈窗。提醒你留意遊戲內時間與當地時區的差異。"),
        ("capsule.portrait.fill", "動態島與鎖屏進度",
         "路線運行時會啟動 Live Activity：動態島與鎖屏顯示路線名、模式、點位進度、圈數與預計完成時間，暫停／繼續／停止會同步更新，點一下即可回到 ShiBaGPS。注意免費簽名同時最多 3 個側載 App，動態島擴充功能也算一個（ShiBaGPS＋擴充佔 2 個，迴圈隧道 App 不佔名額）；若安裝失敗或動態島沒出現，請先移除其他側載 App，並確認系統「設定 → ShiBaGPS → 即時動態」已開啟。"),
        ("exclamationmark.triangle.fill", "注意事項",
         "虛擬定位可能違反遊戲服務條款，帳號風險請自行評估。路線運行時請保持迴圈隧道連線；若定位中斷，畫面會顯示原因並自動重新握手最多 3 次，也可按橫幅「一鍵重新握手」。健康授權或動態島不可用時，該功能會停用並顯示提示，定位與路線不受影響。"),
    ]

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                ForEach(items, id: \.1) { item in
                    VStack(alignment: .leading, spacing: 6) {
                        Label(item.1, systemImage: item.0)
                            .font(.headline)
                            .foregroundStyle(ShibaTheme.navy)
                        Text(item.2)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineSpacing(3)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .shibaCard()
                }
            }
            .padding(16)
        }
        .background(ShibaTheme.background.ignoresSafeArea())
        .navigationTitle("使用指南")
        .navigationBarTitleDisplayMode(.inline)
    }
}
