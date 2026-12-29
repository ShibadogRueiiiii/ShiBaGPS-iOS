import CoreLocation
import SwiftUI

/// 執行模式選擇窗（巡航／繞圈種花／跳點收果／掛盆），參數持久保存。
struct ExecuteRouteSheet: View {
    var routeName: String
    var points: [CLLocationCoordinate2D]
    var onStarted: (() -> Void)? = nil

    @EnvironmentObject private var session: SpoofSession
    @EnvironmentObject private var pairing: PairingStore
    @EnvironmentObject private var runner: RouteRunner
    @Environment(\.dismiss) private var dismiss

    @AppStorage("shiba.speedKmh") private var speedKmh: Double = 18
    @AppStorage("shiba.runMode") private var modeRaw: String = ShibaRunMode.cruise.rawValue
    @AppStorage("shiba.cruiseLaps") private var laps: Int = 1
    @AppStorage("shiba.loopStyle") private var loopStyleRaw: String = ShibaLoopStyle.returnToStart.rawValue
    @AppStorage("shiba.flowerRadius") private var flowerRadius: Double = 28
    @AppStorage("shiba.flowerStartWait") private var flowerStartWait: Double = 1
    @AppStorage("shiba.flowerEndWait") private var flowerEndWait: Double = 3
    @AppStorage("shiba.potFirstWait") private var potFirstWait: Double = 300
    @AppStorage("shiba.potWait") private var potWait: Double = 300
    @AppStorage("shiba.potRadius") private var potRadius: Double = 10

    private var mode: ShibaRunMode { ShibaRunMode(rawValue: modeRaw) ?? .cruise }

    @State private var tzWarning: TzLookup.Info?
    @State private var savedProgress: SavedRouteProgress?
    @State private var showProgressChoice = false
    @State private var pendingResume: SavedRouteProgress?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(routeName)
                        .font(.title3.bold())
                        .foregroundStyle(ShibaTheme.navy)
                    Text("共 \(points.count) 個點位・速度 \(formatSpeed(speedKmh)) km/h（首頁上方膠囊可調整）")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                    Text("執行模式").font(.headline).foregroundStyle(ShibaTheme.navy)
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                        ForEach(ShibaRunMode.allCases) { item in
                            Button {
                                modeRaw = item.rawValue
                            } label: {
                                VStack(spacing: 6) {
                                    Image(systemName: item.icon).font(.title3)
                                    Text(item.title).font(.subheadline.weight(.semibold))
                                }
                                .foregroundStyle(mode == item ? .white : ShibaTheme.navy)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(mode == item ? ShibaTheme.blue : ShibaTheme.card))
                                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .stroke(ShibaTheme.blue.opacity(mode == item ? 0 : 0.35), lineWidth: 1))
                                .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    modeParams
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .shibaCard()

                    FieldExecuteCard(routeName: routeName, points: points)

                    if !pairing.hasPairingFile {
                        Label("尚未配對：請先到「設定」完成本機配對或匯入配對檔。", systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline)
                            .foregroundStyle(ShibaTheme.orange)
                    }
                    if !LocalDevVPN.isConnected {
                        Label("迴圈隧道尚未連線：請先開啟 LocalDevVPN 或 Clash Mi 並連上隧道。", systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline)
                            .foregroundStyle(ShibaTheme.orange)
                    }

                    ShibaPrimaryButton(
                        title: mode == .pot ? "確認完成開始掛盆" : "開始執行",
                        systemImage: "play.fill"
                    ) {
                        if let progress = RouteProgressStore.validProgress(name: routeName, points: points) {
                            savedProgress = progress
                            showProgressChoice = true
                        } else {
                            confirmTimezoneThenStart()
                        }
                    }
                }
                .padding(16)
            }
            .background(ShibaTheme.background.ignoresSafeArea())
            .navigationTitle("執行路線")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .confirmationDialog("這條路線有上次進度", isPresented: $showProgressChoice, titleVisibility: .visible) {
            Button("繼續上次進度") {
                pendingResume = savedProgress
                confirmTimezoneThenStart()
            }
            Button("重新開始", role: .destructive) {
                if let progress = savedProgress {
                    RouteProgressStore.clear(fingerprint: progress.fingerprint)
                }
                pendingResume = nil
                confirmTimezoneThenStart()
            }
            Button("取消", role: .cancel) {}
        } message: {
            if let progress = savedProgress {
                Text("上次停在第 \(progress.pointIndex)/\(progress.pointsCount) 點・第 \(progress.lap) 圈（\(ShibaRunMode(rawValue: progress.modeRaw)?.title ?? "")）。要繼續上次進度，還是重新開始？")
            }
        }
        .alert("時區提醒", isPresented: Binding(
            get: { tzWarning != nil },
            set: { if !$0 { tzWarning = nil } }
        )) {
            Button("確定執行") {
                tzWarning = nil
                start()
            }
            Button("取消", role: .cancel) { tzWarning = nil }
        } message: {
            if let info = tzWarning {
                Text("當前路線為\(info.label)，當地時間 \(info.localTimeText)，與台灣時區不同。確定要執行嗎？")
            }
        }
    }

    @ViewBuilder
    private var modeParams: some View {
        switch mode {
        case .cruise:
            VStack(alignment: .leading, spacing: 12) {
                Stepper("巡航圈數：\(laps == 0 ? "無限" : "\(laps) 圈")", value: $laps, in: 0...99)
                Text("圈數設為 0 表示無限循環，直到手動停止。")
                    .font(.caption).foregroundStyle(.secondary)
                Text("循環方式").font(.subheadline.weight(.semibold))
                HStack(spacing: 8) {
                    ForEach(ShibaLoopStyle.allCases) { style in
                        ShibaChip(title: style.title, selected: loopStyleRaw == style.rawValue) {
                            loopStyleRaw = style.rawValue
                        }
                    }
                }
            }
        case .flower:
            VStack(alignment: .leading, spacing: 12) {
                numberRow("繞圈半徑（公尺）", value: $flowerRadius, range: 5...100)
                numberRow("起點等待（秒）", value: $flowerStartWait, range: 0...60)
                numberRow("最後一點停留（秒）", value: $flowerEndWait, range: 0...60)
                Text("每個座標為中心，12 點鐘方向起步逆時針繞完整一圈，再移到下一個中心。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        case .fruit:
            VStack(alignment: .leading, spacing: 8) {
                Text("每個座標先瞬移到西邊 10 公尺停留 1 秒，再往東移動 20 公尺停留 3 秒，接著瞬移到下一個點。")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        case .pot:
            VStack(alignment: .leading, spacing: 12) {
                numberRow("首點停留時間（秒）", value: $potFirstWait, range: 0...3600)
                numberRow("瞬移停等時間（秒）", value: $potWait, range: 0...3600)
                numberRow("互動範圍（公尺）", value: $potRadius, range: 0...100)
                Text("停留期間以座標為中心、互動範圍為半徑繞圈（時速用首頁速度設定），時間到瞬移下一點同樣繞。設 0 = 原地停留。")
                    .font(.caption).foregroundStyle(.secondary)
                Label("請確認是否已經開啟逐步寫入步數、遊戲內腳印有無開啟。", systemImage: "bell.fill")
                    .font(.subheadline)
                    .foregroundStyle(ShibaTheme.orange)
            }
        }
    }

    private func numberRow(_ title: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        HStack {
            Text(title).font(.subheadline)
            Spacer()
            TextField(title, value: value, format: .number)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .frame(width: 80)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 10).fill(ShibaTheme.background))
            Stepper("", value: value, in: range, step: 1)
                .labelsHidden()
        }
        .onChange(of: value.wrappedValue) { _, newValue in
            value.wrappedValue = min(range.upperBound, max(range.lowerBound, newValue))
        }
    }

    /// 執行前時區提示：路線地區非台灣時區先彈窗確認，台灣不彈。
    private func confirmTimezoneThenStart() {
        if let first = points.first {
            let info = TzLookup.lookup(first)
            if !info.isTaiwan {
                tzWarning = info
                return
            }
        }
        start()
    }

    private func start() {
        if let resume = pendingResume {
            runner.start(name: routeName, points: points, params: resume.params,
                         session: session, pairing: pairing, resume: resume)
            pendingResume = nil
            onStarted?()
            dismiss()
            return
        }
        var params = ShibaRunParams()
        params.mode = mode
        params.speedKmh = speedKmh
        params.laps = laps
        params.loopStyle = ShibaLoopStyle(rawValue: loopStyleRaw) ?? .returnToStart
        params.flowerRadius = flowerRadius
        params.flowerStartWait = flowerStartWait
        params.flowerEndWait = flowerEndWait
        params.potFirstWait = potFirstWait
        params.potWait = potWait
        params.potRadius = potRadius
        runner.start(name: routeName, points: points, params: params, session: session, pairing: pairing)
        onStarted?()
        dismiss()
    }
}
