import CoreLocation
import MapKit
import Photos
import PhotosUI
import SwiftUI
import UIKit

struct HomeView: View {
    @Binding var selectedTab: Int
    @EnvironmentObject private var session: SpoofSession
    @EnvironmentObject private var pairing: PairingStore
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var runner: RouteRunner
    @EnvironmentObject private var health: HealthManager

    @AppStorage("shiba.speedKmh") private var speedKmh: Double = 18
    @AppStorage("shiba.homePanel") private var panelRaw: String = "teleport"
    @AppStorage("shiba.coordinateText") private var coordinateText: String = ""
    @AppStorage("shiba.cannonDistance") private var cannonDistanceText: String = ""
    @AppStorage("shiba.cannonBearing") private var cannonBearing: Double = 0
    @AppStorage("shiba.cannonNorthOffset") private var cannonNorthOffset: Double = 0

    @State private var camera: MapCameraPosition = .region(MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 22.6273, longitude: 120.3014), // 高雄中央公園
        span: MKCoordinateSpan(latitudeDelta: 0.02, longitudeDelta: 0.02)
    ))
    @State private var centerCoordinate = CLLocationCoordinate2D(latitude: 22.6273, longitude: 120.3014)
    @State private var mapSpan = MKCoordinateSpan(latitudeDelta: 0.02, longitudeDelta: 0.02)
    /// 用戶手動拖地圖後暫停跟隨到此時間（約 10 秒），不要跟用戶搶地圖。
    @State private var followPausedUntil: Date?
    /// 程式自己移動鏡頭的保護窗，避免把跟隨動畫誤判成用戶拖圖。
    @State private var programmaticCameraUntil: Date?
    @State private var mapStyleIndex = 0
    @State private var showSpeedSheet = false
    @State private var showJoystick = false
    @State private var showPointList = false
    @State private var showSaveSheet = false
    @State private var showExecuteSheet = false
    @State private var saveName = ""
    @State private var alertText: String?
    @State private var showCannonAim = false
    @State private var cannonAim: CLLocationCoordinate2D?
    @State private var cannonStep = 0 // 0 輸入距離、1 瞄準方向
    @State private var cannonMapStart: CLLocationCoordinate2D?
    @State private var cannonMapStartSet = false
    @State private var cannonMapDragMode = 0 // 0 未定、1 拖初始點、2 畫線
    @FocusState private var cannonDistanceFocused: Bool
    @State private var showScreenshotAim = false
    @State private var screenshotItem: PhotosPickerItem?
    @State private var screenshotImage: UIImage?
    @State private var shotStart: CGPoint? // 正規化座標（相對截圖顯示範圍），用戶自己點選初始點
    @State private var shotStartSet = false
    @State private var shotEnd: CGPoint?
    @State private var shotScreenBearing: Double?
    @State private var shotDragMode = 0 // 0 未定、1 拖起點、2 畫線
    @State private var shotMessage: String?
    @State private var isLoadingLatestShot = false
    @State private var showPhotoPermissionAlert = false
    @State private var placeResults: [PlaceResult] = []
    @State private var showPlaceResults = false
    @State private var isSearchingPlace = false
    @State private var placeQuery = ""
    @State private var clipboardDetected = false
    @State private var cloudImportNames: [String] = []

    private var isRoutePanel: Bool { panelRaw == "route" }

    private var mapStyle: MapStyle {
        switch mapStyleIndex {
        case 1: return .hybrid(elevation: .realistic)
        case 2: return .imagery(elevation: .realistic)
        default: return .standard(elevation: .realistic)
        }
    }

    var body: some View {
        ZStack {
            mapLayer
            crosshair
            VStack(spacing: 8) {
                topBar
                if let notice = session.connectionNotice {
                    connectionBanner(notice)
                }
                if health.isWriting {
                    stepsBanner
                }
                HStack(alignment: .top) {
                    Spacer()
                    rightRail
                }
                Spacer()
                if runner.isRunning {
                    runningCard
                }
                bottomPanel
            }
            .padding(.horizontal, 12)
            .padding(.top, 6)
            .padding(.bottom, 8)

            if showJoystick {
                VStack {
                    Spacer()
                    HStack {
                        JoystickPad { vector in
                            session.updateJoystick(vector: vector)
                        }
                        .padding(.leading, 18)
                        .padding(.bottom, 190)
                        Spacer()
                    }
                }
            }
        }
        .onAppear {
            session.startLocationUpdates()
            session.speedKmh = speedKmh
            detectClipboardCoordinate()
            Task {
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                let names = await CloudImport.checkOnce(library: library)
                if !names.isEmpty { cloudImportNames = names }
            }
        }
        .onChange(of: panelRaw) { _, value in
            if value == "teleport" { detectClipboardCoordinate() }
        }
        .alert("☁️ 雲端新資料", isPresented: Binding(
            get: { !cloudImportNames.isEmpty },
            set: { if !$0 { cloudImportNames = [] } }
        )) {
            Button("好", role: .cancel) { cloudImportNames = [] }
        } message: {
            Text("已自動匯入：\(cloudImportNames.joined(separator: "、"))")
        }
        .onChange(of: speedKmh) { _, value in session.speedKmh = value }
        .onReceive(session.$simulated) { coordinate in
            followSimulatedOnMap(coordinate)
        }
        .sheet(isPresented: $showSpeedSheet) { speedSheet }
        .sheet(isPresented: $showCannonAim) { cannonAimSheet }
        .sheet(isPresented: $showScreenshotAim) { screenshotAimSheet }
        .sheet(isPresented: $showPlaceResults) { placeResultsSheet }
        .sheet(isPresented: $showPointList) { pointListSheet }
        .sheet(isPresented: $showSaveSheet) { saveSheet }
        .sheet(isPresented: $showExecuteSheet) {
            ExecuteRouteSheet(
                routeName: saveName.isEmpty ? "首頁路線（\(library.draftPoints.count) 點）" : saveName,
                points: library.draftPoints.map(\.coordinate)
            )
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

    // MARK: - 地圖

    private var mapLayer: some View {
        MapReader { proxy in
            Map(position: $camera) {
                UserAnnotation()
                if library.draftPoints.count > 1 {
                    MapPolyline(coordinates: library.draftPoints.map(\.coordinate))
                        .stroke(ShibaTheme.blue, lineWidth: 4)
                }
                ForEach(Array(library.draftPoints.enumerated()), id: \.element.id) { index, point in
                    Annotation("", coordinate: point.coordinate) {
                        Text("\(index + 1)")
                            .font(.caption.bold())
                            .foregroundStyle(.white)
                            .frame(width: 24, height: 24)
                            .background(Circle().fill(ShibaTheme.blue))
                            .overlay(Circle().stroke(.white, lineWidth: 2))
                    }
                }
                if runner.isRunning, runner.runPoints.count > 1 {
                    MapPolyline(coordinates: runner.runPoints)
                        .stroke(ShibaTheme.orange, lineWidth: 3)
                }
                if runner.isRunning {
                    ForEach(Array(runner.runPoints.enumerated()), id: \.offset) { index, point in
                        Annotation("", coordinate: point) {
                            routePointPin(index: index)
                        }
                    }
                }
                if let sim = session.simulated {
                    Annotation("", coordinate: sim, anchor: .bottom) {
                        VStack(spacing: 0) {
                            ZStack {
                                Circle().fill(ShibaTheme.red).frame(width: 34, height: 34)
                                Image(systemName: "pawprint.fill")
                                    .font(.system(size: 16))
                                    .foregroundStyle(.white)
                            }
                            Image(systemName: "arrowtriangle.down.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(ShibaTheme.red)
                                .offset(y: -4)
                        }
                    }
                }
            }
            .mapStyle(mapStyle)
            .mapControlVisibility(.hidden)
            .onMapCameraChange(frequency: .continuous) { context in
                centerCoordinate = context.region.center
                mapSpan = context.region.span
                // 路線執行中用戶手動拖圖（鏡頭中心明顯離開模擬位置）→ 暫停跟隨約 10 秒。
                if runner.isRunning,
                   let sim = session.simulated,
                   programmaticCameraUntil.map({ Date() > $0 }) ?? true {
                    let spanMeters = context.region.span.latitudeDelta * 111_000
                    if distanceMeters(context.region.center, sim) > max(40, spanMeters * 0.25) {
                        followPausedUntil = Date().addingTimeInterval(10)
                    }
                }
            }
            .onTapGesture { point in
                guard isRoutePanel, let coord = proxy.convert(point, from: .local) else { return }
                library.draftPoints.append(ShibaCoord(coord))
            }
        }
        .ignoresSafeArea(edges: .top)
    }

    /// 執行中路線座標點圖釘：目前目標點紅色放大、已走過淡化、未走藍色編號；
    /// 點位很多（>60）時改小圓點，只標目標點與每 10 個編號，避免糊成一團。
    @ViewBuilder
    private func routePointPin(index: Int) -> some View {
        let number = index + 1
        let isTarget = number == runner.currentPoint
        let isPassed = number < runner.currentPoint
        let many = runner.runPoints.count > 60
        if many, !isTarget, number % 10 != 0 {
            Circle()
                .fill(isPassed ? Color.gray.opacity(0.45) : ShibaTheme.blue.opacity(0.75))
                .frame(width: 8, height: 8)
                .overlay(Circle().stroke(.white, lineWidth: 1))
        } else {
            Text("\(number)")
                .font(.caption2.bold())
                .foregroundStyle(.white)
                .frame(width: isTarget ? 32 : 22, height: isTarget ? 32 : 22)
                .background(Circle().fill(
                    isTarget ? ShibaTheme.red
                        : isPassed ? Color.gray.opacity(0.55)
                        : ShibaTheme.blue))
                .overlay(Circle().stroke(.white, lineWidth: isTarget ? 3 : 2))
        }
    }

    /// 路線執行中地圖鏡頭平滑跟隨目前模擬位置；用戶手動拖圖後約 10 秒不搶地圖。
    private func followSimulatedOnMap(_ coordinate: CLLocationCoordinate2D?) {
        guard runner.isRunning, let coordinate else { return }
        if let until = followPausedUntil, Date() < until { return }
        followPausedUntil = nil
        // 已經在畫面中央附近就不用動，避免鏡頭抖動。
        if distanceMeters(centerCoordinate, coordinate) < 5 { return }
        programmaticCameraUntil = Date().addingTimeInterval(0.8)
        withAnimation(.easeInOut(duration: 0.5)) {
            camera = .region(MKCoordinateRegion(center: coordinate, span: mapSpan))
        }
    }

    private var crosshair: some View {
        ZStack {
            Rectangle().fill(ShibaTheme.red).frame(width: 2, height: 34)
            Rectangle().fill(ShibaTheme.red).frame(width: 34, height: 2)
            Circle().stroke(ShibaTheme.red, lineWidth: 2).frame(width: 14, height: 14)
        }
        .shadow(color: .white.opacity(0.8), radius: 2)
        .allowsHitTesting(false)
    }

    // MARK: - 頂部與右側按鈕

    private var topBar: some View {
        ZStack {
            HStack {
                statusPill
                Spacer()
            }
            Button {
                showSpeedSheet = true
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "gauge.with.needle")
                    Text("\(formatSpeed(speedKmh)) km/h").font(.subheadline.bold())
                }
                .foregroundStyle(ShibaTheme.navy)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(Capsule().fill(ShibaTheme.card))
                .shadow(color: ShibaTheme.navy.opacity(0.18), radius: 4, y: 2)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
        }
    }

    /// 步數寫入中固定橫幅（沒開啟不顯示）。
    private var stepsBanner: some View {
        Text(health.stepsBannerText)
            .font(.subheadline.bold())
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(Capsule().fill(ShibaTheme.blue))
            .shadow(color: ShibaTheme.navy.opacity(0.25), radius: 4, y: 2)
    }

    private var statusPill: some View {
        Button {
            selectedTab = 3
        } label: {
            HStack(spacing: 5) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 9, height: 9)
                Text(statusLabel)
                    .font(.caption.bold())
                    .foregroundStyle(ShibaTheme.navy)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Capsule().fill(ShibaTheme.card))
            .shadow(color: ShibaTheme.navy.opacity(0.18), radius: 4, y: 2)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    /// 隧道中斷橫幅：顯示原因／重試狀態＋一鍵重新握手。
    private func connectionBanner(_ notice: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(session.isReconnecting ? "隧道連線中斷，自動重新握手中" : "隧道連線中斷",
                  systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline.bold())
                .foregroundStyle(ShibaTheme.red)
            Text(notice)
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(spacing: 10) {
                Button {
                    session.reconnectNow(pairing: pairing)
                } label: {
                    HStack(spacing: 6) {
                        if session.isReconnecting { ProgressView().tint(.white) }
                        Text(session.isReconnecting ? "重新握手中…" : "一鍵重新握手")
                            .font(.subheadline.bold())
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .background(Capsule().fill(session.isReconnecting ? ShibaTheme.navy.opacity(0.55) : ShibaTheme.blue))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(session.isReconnecting)
                if !session.isReconnecting {
                    Button("知道了") { session.dismissConnectionNotice() }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .shibaCard()
    }

    private var statusLabel: String {
        if session.isReconnecting { return "重新握手中…" }
        if session.connectionDropped { return "連線中斷" }
        if !pairing.hasPairingFile { return "未配對" }
        if session.isSpoofing { return "虛擬定位中" }
        if session.channelWarmed { return "通道已握手" }
        if LocalDevVPN.isConnected { return "本機隧道已連接" }
        return "隧道未連線"
    }

    private var statusColor: Color {
        if session.isReconnecting { return ShibaTheme.orange }
        if session.connectionDropped { return ShibaTheme.red }
        if !pairing.hasPairingFile { return ShibaTheme.red }
        if session.isSpoofing || session.channelWarmed { return ShibaTheme.green }
        if LocalDevVPN.isConnected { return ShibaTheme.blue }
        return ShibaTheme.orange
    }

    private var rightRail: some View {
        VStack(spacing: 10) {
            ShibaIconButton(systemImage: "location.fill") {
                if let target = session.simulated ?? session.realCoordinate {
                    withAnimation {
                        camera = .region(MKCoordinateRegion(
                            center: target,
                            span: MKCoordinateSpan(latitudeDelta: 0.01, longitudeDelta: 0.01)
                        ))
                    }
                } else {
                    alertText = "還沒有目前位置，請先確認定位權限。"
                }
            }
            ShibaIconButton(systemImage: "square.3.layers.3d") {
                mapStyleIndex = (mapStyleIndex + 1) % 3
            }
            ShibaIconButton(systemImage: "gamecontroller.fill", active: showJoystick) {
                toggleJoystick()
            }
            ShibaIconButton(systemImage: "stop.circle.fill", tint: ShibaTheme.red) {
                runner.stop()
                session.stop(pairing: pairing)
                if showJoystick { toggleJoystick() }
            }
        }
    }

    private func toggleJoystick() {
        if showJoystick {
            session.stopJoystick()
            showJoystick = false
        } else {
            session.speedKmh = speedKmh
            session.startJoystick(pairing: pairing)
            if session.joystickActive {
                showJoystick = true
            } else if let error = session.lastError {
                alertText = error
                session.lastError = nil
            }
        }
    }

    // MARK: - 運行中卡片

    private var runningCard: some View {
        VStack(spacing: 8) {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(runner.progressText)
                    .font(.subheadline.bold())
                    .foregroundStyle(ShibaTheme.navy)
                    .lineLimit(1)
                Text("\(runner.mode.title)・\(runner.statusText)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let notice = runner.liveActivityNotice {
                    Text(notice)
                        .font(.caption2)
                        .foregroundStyle(ShibaTheme.orange)
                }
            }
            Spacer()
            ShibaIconButton(systemImage: runner.isPaused ? "play.fill" : "pause.fill", size: 40) {
                if runner.isPaused { runner.resume() } else { runner.pause() }
            }
            ShibaIconButton(systemImage: "stop.fill", tint: ShibaTheme.red, size: 40) {
                runner.stop()
            }
        }
        Button {
            runner.skipToNextPoint()
        } label: {
            Text("⏭ 下一個點位")
                .font(.subheadline.bold())
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(ShibaTheme.blue))
                .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)
        }
        .padding(12)
        .shibaCard()
    }

    // MARK: - 底部面板

    private var bottomPanel: some View {
        VStack(spacing: 12) {
            HStack(spacing: 0) {
                panelTab(title: "瞬移", value: "teleport")
                panelTab(title: "路線", value: "route")
                panelTab(title: "💥 炮台", value: "cannon")
            }
            .padding(4)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(ShibaTheme.background))

            if isRoutePanel {
                routePanel
            } else if panelRaw == "cannon" {
                cannonPanel
            } else {
                teleportPanel
            }
        }
        .padding(14)
        .shibaCard(radius: 20)
    }

    private func panelTab(title: String, value: String) -> some View {
        Button {
            panelRaw = value
        } label: {
            Text(title)
                .font(.subheadline.weight(panelRaw == value ? .bold : .regular))
                .foregroundStyle(panelRaw == value ? .white : ShibaTheme.navy)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(panelRaw == value ? ShibaTheme.blue : Color.clear))
                .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var teleportPanel: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                TextField("座標或地名（例：25.033, 121.565／101大樓）", text: $coordinateText)
                    .autocorrectionDisabled()
                    .padding(.horizontal, 12)
                    .padding(.vertical, 11)
                    .background(RoundedRectangle(cornerRadius: 12).fill(ShibaTheme.background))
                ShibaIconButton(systemImage: "doc.on.clipboard", size: 42) {
                    if let text = UIPasteboard.general.string {
                        coordinateText = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                }
                ShibaIconButton(systemImage: "magnifyingglass", size: 42) {
                    searchPlace()
                }
            }
            if clipboardDetected {
                Label("已偵測複製的座標", systemImage: "doc.on.clipboard.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(ShibaTheme.blue)
            }
            Text("可輸入座標或地名／景點（城市、鄉鎮、國家、101大樓、羅浮宮、自由女神），按放大鏡搜尋。留空直接起飛，將飛到地圖中央十字位置（\(formatCoordinate(centerCoordinate.latitude, centerCoordinate.longitude))）")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 10) {
                ShibaPrimaryButton(title: "存入腳印", systemImage: "pawprint.fill", color: ShibaTheme.orange) {
                    saveFootprint()
                }
                .frame(width: 130)
                ShibaPrimaryButton(title: "🚀 一鍵起飛") {
                    fly()
                }
            }
        }
    }


    // MARK: - 💥 柴狗炮台（iOS 替代版）

    private var cannonPanel: some View {
        VStack(spacing: 10) {
            Text("先在遊戲探險頁看與目標的距離，再回來輸入距離、瞄準方向發射。可用地圖畫線，或 📸 匯入遊戲截圖畫線瞄準（更準）。iOS 需切回 ShiBaGPS 操作，發射後切回遊戲，結果與安卓版相同。")
                .font(.caption).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let sim = session.simulated {
                Text("目前模擬定位：\(formatCoordinate(sim.latitude, sim.longitude))")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text("目前還沒有模擬定位：請先瞬移或到設定頁完成通道握手。")
                    .font(.caption).foregroundStyle(ShibaTheme.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if cannonStep == 0 {
                Text("第一步・輸入距離")
                    .font(.subheadline.weight(.bold)).foregroundStyle(ShibaTheme.navy)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 8) {
                    TextField("距離（公尺，例：2032762）", text: $cannonDistanceText)
                        .keyboardType(.numberPad)
                        .focused($cannonDistanceFocused)
                        .submitLabel(.done)
                        .onSubmit { confirmCannonDistance() }
                        .padding(.horizontal, 12).padding(.vertical, 11)
                        .background(RoundedRectangle(cornerRadius: 12).fill(ShibaTheme.background))
                    Text("公尺").foregroundStyle(.secondary)
                }
                ShibaPrimaryButton(title: "確定", systemImage: "checkmark.circle.fill") {
                    confirmCannonDistance()
                }
            } else {
                Text("第二步・瞄準方向")
                    .font(.subheadline.weight(.bold)).foregroundStyle(ShibaTheme.navy)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 8) {
                    Text("✅ 已確定距離 \(cannonDistanceSummary) 公尺")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(ShibaTheme.navy)
                    Spacer()
                    Button("改距離") {
                        cannonStep = 0
                        cannonDistanceFocused = true
                    }
                    .font(.subheadline.weight(.semibold)).foregroundStyle(ShibaTheme.blue)
                }
                HStack(spacing: 8) {
                    Text("方向 \(compassName(cannonBearing)) \(Int(cannonBearing.rounded()))°")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(ShibaTheme.navy)
                        .frame(width: 110, alignment: .leading)
                    Slider(value: $cannonBearing, in: 0...359, step: 1)
                        .tint(ShibaTheme.blue)
                        .onChange(of: cannonBearing) { _, _ in syncCannonAimFromBearing() }
                }
                HStack(spacing: 8) {
                    ShibaPrimaryButton(title: "地圖瞄準", systemImage: "scope", color: ShibaTheme.orange) {
                        syncCannonAimFromBearing()
                        showCannonAim = true
                    }
                    ShibaPrimaryButton(title: "📸 截圖瞄準", color: ShibaTheme.orange) {
                        showScreenshotAim = true
                    }
                }
                ShibaPrimaryButton(title: "💥 發射（\(cannonDistanceSummary) 公尺・\(compassName(cannonBearing)) \(Int(cannonBearing.rounded()))°）") {
                    fireCannon()
                }
            }
        }
    }

    private var cannonDistanceValue: Double? {
        let digits = cannonDistanceText.filter { $0.isNumber || $0 == "." }
        guard let distance = Double(digits), distance > 0 else { return nil }
        return distance
    }

    private var cannonDistanceSummary: String {
        guard let distance = cannonDistanceValue else { return "—" }
        return distance == distance.rounded() ? "\(Int(distance))" : String(format: "%.1f", distance)
    }

    private func confirmCannonDistance() {
        guard cannonDistanceValue != nil else {
            alertText = "請先輸入與目標的距離（公尺），例如 2032762，再按確定。"
            cannonDistanceFocused = true
            return
        }
        cannonDistanceFocused = false
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        cannonStep = 1
    }

    /// 瞄準步驟摘要列：已確定距離＋方位角，可回第一步改距離。
    private var cannonAimSummary: some View {
        HStack(spacing: 8) {
            Text("距離 \(cannonDistanceSummary) 公尺・方向 \(compassName(cannonBearing)) \(Int(cannonBearing.rounded()))°")
                .font(.subheadline.weight(.semibold)).foregroundStyle(ShibaTheme.navy)
            Spacer()
            Button("改距離") {
                showCannonAim = false
                showScreenshotAim = false
                cannonStep = 0
                cannonDistanceFocused = true
            }
            .font(.subheadline.weight(.semibold)).foregroundStyle(ShibaTheme.blue)
        }
    }

    private func syncCannonAimFromBearing() {
        guard let origin = cannonMapStart ?? session.simulated else { return }
        cannonAim = destinationCoordinate(from: origin, bearingDegrees: cannonBearing, distanceMeters: 800)
    }

    private func fireCannon() {
        guard let sim = session.simulated else {
            alertText = "目前還沒有模擬定位：請先瞬移一次，或到設定頁完成通道握手後再發射。"
            return
        }
        guard let distance = cannonDistanceValue else {
            alertText = "請先輸入與目標的距離（公尺），例如 2032762，再按確定。"
            cannonStep = 0
            return
        }
        let target = destinationCoordinate(from: sim, bearingDegrees: cannonBearing, distanceMeters: distance)
        runner.stop()
        session.applyCoordinate(target, pairing: pairing)
        showCannonAim = false
        showScreenshotAim = false
        withAnimation {
            camera = .region(MKCoordinateRegion(
                center: target,
                span: MKCoordinateSpan(latitudeDelta: 0.01, longitudeDelta: 0.01)
            ))
        }
        if session.lastError == nil {
            alertText = "💥 發射完成！方位角 \(Int(cannonBearing.rounded()))°（\(compassName(cannonBearing))）、距離 \(Int(distance)) 公尺，落點 \(formatCoordinate(target.latitude, target.longitude))。請切回遊戲確認。"
        }
    }

    private var cannonAimSheet: some View {
        NavigationStack {
            VStack(spacing: 12) {
                Text("點一下設定初始點（對準藍點），再拖拉畫線到目標方向（線長不管，只取方向）；初始點之後仍可拖移微調，也可用下方方位盤調整角度。")
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                cannonAimSummary
                Text("初始點只是方向參考，實際發射起點仍是目前模擬定位。")
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                cannonMap
                    .frame(height: 340)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                HStack(spacing: 8) {
                    Button {
                        cannonBearing = (cannonBearing + 359).truncatingRemainder(dividingBy: 360)
                        syncCannonAimFromBearing()
                    } label: { Image(systemName: "minus.circle.fill").font(.title3) }
                    VStack(spacing: 2) {
                        Text("\(compassName(cannonBearing)) \(Int(cannonBearing.rounded()))°")
                            .font(.headline).foregroundStyle(ShibaTheme.navy)
                        Slider(value: $cannonBearing, in: 0...359, step: 1)
                            .tint(ShibaTheme.blue)
                            .onChange(of: cannonBearing) { _, _ in syncCannonAimFromBearing() }
                    }
                    Button {
                        cannonBearing = (cannonBearing + 1).truncatingRemainder(dividingBy: 360)
                        syncCannonAimFromBearing()
                    } label: { Image(systemName: "plus.circle.fill").font(.title3) }
                }
                ShibaPrimaryButton(title: "💥 發射（\(cannonDistanceSummary) 公尺・\(compassName(cannonBearing)) \(Int(cannonBearing.rounded()))°）") {
                    fireCannon()
                }
                Spacer(minLength: 0)
            }
            .padding(16)
            .background(ShibaTheme.background.ignoresSafeArea())
            .navigationTitle("💥 柴狗炮台瞄準")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showCannonAim = false }
                }
            }
        }
        .presentationDetents([.large])
        .alert("需要相簿存取權限", isPresented: $showPhotoPermissionAlert) {
            Button("前往設定") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("「貼上最後一張截圖」需要讀取相簿權限，只會讀最後一張截圖供炮台瞄準、不會上傳。請到「設定 → ShiBaGPS → 照片」改為「完整存取」，或改用下方「選截圖」／「貼上圖片」。")
        }
    }

    private var cannonMap: some View {
        let origin = session.simulated ?? centerCoordinate
        return MapReader { proxy in
            Map(initialPosition: .region(MKCoordinateRegion(
                center: origin,
                span: MKCoordinateSpan(latitudeDelta: 0.02, longitudeDelta: 0.02)
            )), interactionModes: []) {
                if let sim = session.simulated {
                    Annotation("", coordinate: sim) {
                        ZStack {
                            Circle().fill(ShibaTheme.blue.opacity(0.45)).frame(width: 22, height: 22)
                            Circle().stroke(.white, lineWidth: 3).frame(width: 22, height: 22)
                        }
                    }
                }
                if let start = cannonMapStart {
                    if let aim = cannonAim {
                        MapPolyline(coordinates: [start, aim])
                            .stroke(ShibaTheme.red, lineWidth: 4)
                        Annotation("", coordinate: aim) {
                            Image(systemName: "scope")
                                .font(.title2.bold())
                                .foregroundStyle(ShibaTheme.red)
                        }
                    }
                    Annotation("", coordinate: start) {
                        ZStack {
                            Circle().fill(ShibaTheme.blue).frame(width: 24, height: 24)
                            Circle().stroke(.white, lineWidth: 3).frame(width: 24, height: 24)
                            Circle().fill(.white).frame(width: 6, height: 6)
                        }
                    }
                }
            }
            .overlay(alignment: .top) {
                if !cannonMapStartSet {
                    Text("點一下設定初始點（對準藍點），再拖拉畫線到目標")
                        .font(.caption.weight(.semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(Capsule().fill(ShibaTheme.navy.opacity(0.85)))
                        .padding(.top, 10)
                        .allowsHitTesting(false)
                }
            }
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { value in
                    guard let coord = proxy.convert(value.location, from: .local) else { return }
                    if !cannonMapStartSet {
                        // 第一次觸摸：設定初始點（可拖放對準藍點），放開後才進入畫線。
                        cannonMapStart = coord
                        return
                    }
                    if cannonMapDragMode == 0, let start = cannonMapStart,
                       let startPx = proxy.convert(start, to: .local) {
                        let dx = value.startLocation.x - startPx.x
                        let dy = value.startLocation.y - startPx.y
                        cannonMapDragMode = (dx * dx + dy * dy < 44 * 44) ? 1 : 2
                    }
                    if cannonMapDragMode == 1 {
                        cannonMapStart = coord
                    } else {
                        cannonAim = coord
                    }
                    if let start = cannonMapStart, let aim = cannonAim {
                        cannonBearing = bearingDegrees(from: start, to: aim)
                    }
                }
                .onEnded { _ in
                    if !cannonMapStartSet, cannonMapStart != nil {
                        cannonMapStartSet = true
                        syncCannonAimFromBearing()
                    }
                    cannonMapDragMode = 0
                }
            )
        }
    }


    // MARK: - 📸 炮台截圖畫線瞄準

    private var screenshotAimSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    Text("在遊戲地圖讓藍點與目標同框截圖，匯入後點一下設定初始點（對準藍點，藍點不一定在畫面中央），再拖拉畫線到目標（線長不管、只取方向）；初始點之後仍可拖移微調。截圖只在本機預覽，不會上傳。")
                        .font(.caption).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    cannonAimSummary
                    screenshotPreview
                        .frame(height: 430)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    ShibaPrimaryButton(
                        title: isLoadingLatestShot ? "讀取最後一張截圖中…" : "📸 貼上最後一張截圖",
                        color: ShibaTheme.blue,
                        enabled: !isLoadingLatestShot
                    ) {
                        loadLatestScreenshot()
                    }
                    if isLoadingLatestShot {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text("正在從相簿讀取最後一張截圖…")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    HStack(spacing: 8) {
                        PhotosPicker(selection: $screenshotItem, matching: .images) {
                            HStack(spacing: 6) {
                                Image(systemName: "photo.on.rectangle")
                                Text(screenshotImage == nil ? "選截圖" : "換截圖").font(.headline)
                            }
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(ShibaTheme.orange))
                            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        ShibaPrimaryButton(title: "貼上圖片", systemImage: "doc.on.clipboard", color: ShibaTheme.orange) {
                            pasteScreenshot()
                        }
                        if screenshotImage != nil {
                            Button {
                                clearScreenshot()
                            } label: {
                                Image(systemName: "trash")
                                    .font(.headline)
                                    .foregroundStyle(ShibaTheme.red)
                                    .frame(width: 48)
                                    .padding(.vertical, 13)
                                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(ShibaTheme.card))
                                    .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    if let shotMessage {
                        Text(shotMessage)
                            .font(.caption).foregroundStyle(ShibaTheme.orange)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    HStack(spacing: 8) {
                        Text("方向 \(compassName(cannonBearing)) \(Int(cannonBearing.rounded()))°")
                            .font(.headline).foregroundStyle(ShibaTheme.navy)
                        Spacer()
                        if let shotScreenBearing {
                            Text("畫面角度 \(Int(shotScreenBearing.rounded()))°")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    HStack(spacing: 8) {
                        Button {
                            cannonNorthOffset = max(-180, cannonNorthOffset - 1)
                        } label: { Image(systemName: "minus.circle.fill").font(.title3) }
                        VStack(spacing: 2) {
                            Text("北向偏移 \(Int(cannonNorthOffset.rounded()))°")
                                .font(.subheadline.weight(.semibold)).foregroundStyle(ShibaTheme.navy)
                            Slider(value: $cannonNorthOffset, in: -180...180, step: 1)
                                .tint(ShibaTheme.blue)
                        }
                        Button {
                            cannonNorthOffset = min(180, cannonNorthOffset + 1)
                        } label: { Image(systemName: "plus.circle.fill").font(.title3) }
                    }
                    Text("遊戲地圖若有旋轉（不是正北朝上），調整北向偏移，讓預覽右上角指南針與遊戲地圖的北向一致；實際方位＝畫面角度＋偏移，偏移會記住。")
                        .font(.caption).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    ShibaPrimaryButton(title: "💥 發射（\(cannonDistanceSummary) 公尺・\(compassName(cannonBearing)) \(Int(cannonBearing.rounded()))°）") {
                        fireCannon()
                    }
                }
                .padding(16)
            }
            .background(ShibaTheme.background.ignoresSafeArea())
            .navigationTitle("📸 截圖瞄準")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showScreenshotAim = false }
                }
            }
            .onChange(of: screenshotItem) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let image = UIImage(data: data) {
                        await MainActor.run { setScreenshot(image) }
                    } else {
                        await MainActor.run { shotMessage = "這張圖片讀取失敗，請換一張截圖再試。" }
                    }
                }
            }
            .onChange(of: cannonNorthOffset) { _, _ in
                applyShotBearing()
            }
        }
        .presentationDetents([.large])
    }

    private var screenshotPreview: some View {
        GeometryReader { geo in
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(ShibaTheme.card)
                if let image = screenshotImage {
                    let rect = fittedRect(imageSize: image.size, in: geo.size)
                    Image(uiImage: image)
                        .resizable()
                        .frame(width: rect.width, height: rect.height)
                        .position(x: rect.midX, y: rect.midY)
                    if let shotStart, let shotEnd {
                        Path { path in
                            path.move(to: shotPoint(shotStart, in: rect))
                            path.addLine(to: shotPoint(shotEnd, in: rect))
                        }
                        .stroke(ShibaTheme.red, lineWidth: 4)
                        Image(systemName: "scope")
                            .font(.title2.bold())
                            .foregroundStyle(ShibaTheme.red)
                            .position(shotPoint(shotEnd, in: rect))
                    }
                    if let shotStart {
                        ZStack {
                            Circle().fill(ShibaTheme.blue).frame(width: 24, height: 24)
                            Circle().stroke(.white, lineWidth: 3).frame(width: 24, height: 24)
                            Circle().fill(.white).frame(width: 6, height: 6)
                        }
                        .position(shotPoint(shotStart, in: rect))
                    }
                    if !shotStartSet {
                        Text("點一下設定初始點（對準藍點），再拖拉畫線到目標")
                            .font(.caption.weight(.semibold)).foregroundStyle(.white)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .background(Capsule().fill(ShibaTheme.navy.opacity(0.85)))
                            .position(x: geo.size.width / 2, y: 24)
                            .allowsHitTesting(false)
                    }
                    // 小指南針：北向箭頭（偏移為正時北在畫面左偏，與實際方位＝畫面角度＋偏移一致）
                    VStack(spacing: 1) {
                        Image(systemName: "location.north.fill")
                            .font(.title3.bold())
                            .foregroundStyle(ShibaTheme.red)
                            .rotationEffect(.degrees(-cannonNorthOffset))
                        Text("北").font(.caption2.bold()).foregroundStyle(ShibaTheme.navy)
                    }
                    .padding(8)
                    .background(Circle().fill(.white.opacity(0.85)))
                    .position(x: geo.size.width - 34, y: 34)
                } else {
                    VStack(spacing: 10) {
                        Image(systemName: "photo.on.rectangle.angled")
                            .font(.largeTitle)
                            .foregroundStyle(ShibaTheme.blue)
                        Text("尚未匯入截圖\n按下方「📸 貼上最後一張截圖」\n或「選截圖」／「貼上圖片」")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .position(x: geo.size.width / 2, y: geo.size.height / 2)
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { value in
                    guard let image = screenshotImage else { return }
                    let rect = fittedRect(imageSize: image.size, in: geo.size)
                    let normalized = CGPoint(
                        x: min(1, max(0, (value.location.x - rect.minX) / rect.width)),
                        y: min(1, max(0, (value.location.y - rect.minY) / rect.height))
                    )
                    if !shotStartSet {
                        // 第一次觸摸：設定初始點（點選/拖放對準藍點），放開後才進入畫線。
                        shotStart = normalized
                        return
                    }
                    if shotDragMode == 0, let shotStart {
                        let startPx = shotPoint(shotStart, in: rect)
                        let dx = value.startLocation.x - startPx.x
                        let dy = value.startLocation.y - startPx.y
                        shotDragMode = (dx * dx + dy * dy < 44 * 44) ? 1 : 2
                    }
                    if shotDragMode == 1 {
                        shotStart = normalized
                    } else {
                        shotEnd = normalized
                    }
                    updateShotBearing(rect: rect)
                }
                .onEnded { _ in
                    if !shotStartSet, shotStart != nil {
                        shotStartSet = true
                    }
                    shotDragMode = 0
                }
            )
        }
    }

    private func fittedRect(imageSize: CGSize, in container: CGSize) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0 else {
            return CGRect(origin: .zero, size: container)
        }
        let scale = min(container.width / imageSize.width, container.height / imageSize.height)
        let size = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
        return CGRect(x: (container.width - size.width) / 2,
                      y: (container.height - size.height) / 2,
                      width: size.width, height: size.height)
    }

    private func shotPoint(_ normalized: CGPoint, in rect: CGRect) -> CGPoint {
        CGPoint(x: rect.minX + normalized.x * rect.width,
                y: rect.minY + normalized.y * rect.height)
    }

    private func updateShotBearing(rect: CGRect) {
        guard let shotStart, let shotEnd else { return }
        let dx = (shotEnd.x - shotStart.x) * rect.width
        let dy = (shotEnd.y - shotStart.y) * rect.height
        guard dx != 0 || dy != 0 else { return }
        // 畫面正上方＝正北：bearing = atan2(dx, -dy)
        var deg = atan2(dx, -dy) * 180 / .pi
        deg = (deg + 360).truncatingRemainder(dividingBy: 360)
        shotScreenBearing = deg
        applyShotBearing()
    }

    private func applyShotBearing() {
        guard let shotScreenBearing else { return }
        cannonBearing = (shotScreenBearing + cannonNorthOffset + 360)
            .truncatingRemainder(dividingBy: 360)
        syncCannonAimFromBearing()
    }

    private func setScreenshot(_ image: UIImage) {
        screenshotImage = image
        shotStart = nil
        shotStartSet = false
        shotEnd = nil
        shotScreenBearing = nil
        shotMessage = nil
    }

    private func pasteScreenshot() {
        if let image = UIPasteboard.general.image {
            setScreenshot(image)
        } else {
            shotMessage = "剪貼簿裡沒有圖片：請先在遊戲截圖，或到相簿複製截圖後再貼上。"
        }
    }

    /// 一鍵讀相簿最後一張截圖（優先 .photoScreenshot，沒有才用最新照片）。
    private func loadLatestScreenshot() {
        guard !isLoadingLatestShot else { return }
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        switch status {
        case .authorized, .limited:
            fetchLatestScreenshot(limited: status == .limited)
        case .notDetermined:
            isLoadingLatestShot = true
            shotMessage = nil
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { newStatus in
                DispatchQueue.main.async {
                    switch newStatus {
                    case .authorized, .limited:
                        fetchLatestScreenshot(limited: newStatus == .limited)
                    default:
                        isLoadingLatestShot = false
                        shotMessage = "未取得相簿權限，無法自動讀最後一張截圖；可改用「選截圖」或「貼上圖片」。"
                        showPhotoPermissionAlert = true
                    }
                }
            }
        default: // .denied / .restricted
            shotMessage = "相簿權限未開啟，無法自動讀最後一張截圖；請到設定開啟完整存取，或改用「選截圖」／「貼上圖片」。"
            showPhotoPermissionAlert = true
        }
    }

    private func fetchLatestScreenshot(limited: Bool) {
        isLoadingLatestShot = true
        shotMessage = nil
        DispatchQueue.global(qos: .userInitiated).async {
            let options = PHFetchOptions()
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            options.fetchLimit = 200
            let result = PHAsset.fetchAssets(with: .image, options: options)
            var latestScreenshot: PHAsset?
            var latestPhoto: PHAsset?
            result.enumerateObjects { asset, _, stop in
                if latestPhoto == nil { latestPhoto = asset }
                if asset.mediaSubtypes.contains(.photoScreenshot) {
                    latestScreenshot = asset
                    stop.pointee = true
                }
            }
            guard let asset = latestScreenshot ?? latestPhoto else {
                DispatchQueue.main.async {
                    isLoadingLatestShot = false
                    shotMessage = limited
                        ? "目前是有限存取，相簿裡讀不到截圖。請到「設定 → ShiBaGPS → 照片」改為「完整存取」，或改用「選截圖」／「貼上圖片」。"
                        : "相簿裡還沒有照片：請先在遊戲截圖，再回來按「📸 貼上最後一張截圖」。"
                    if limited { showPhotoPermissionAlert = true }
                }
                return
            }
            let requestOptions = PHImageRequestOptions()
            requestOptions.deliveryMode = .highQualityFormat
            requestOptions.resizeMode = .none
            requestOptions.isNetworkAccessAllowed = true
            PHImageManager.default().requestImage(
                for: asset,
                targetSize: PHImageManagerMaximumSize,
                contentMode: .aspectFit,
                options: requestOptions
            ) { image, info in
                let degraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
                if degraded { return } // 等原圖回來
                DispatchQueue.main.async {
                    isLoadingLatestShot = false
                    if let image {
                        setScreenshot(image)
                        if limited {
                            shotMessage = "目前是有限存取，讀到的可能不是最新截圖；建議到「設定 → ShiBaGPS → 照片」改為「完整存取」。"
                        }
                    } else {
                        shotMessage = "最後一張截圖讀取失敗，請改用「選截圖」或「貼上圖片」再試。"
                    }
                }
            }
        }
    }

    private func clearScreenshot() {
        screenshotImage = nil
        screenshotItem = nil
        shotStart = nil
        shotStartSet = false
        shotEnd = nil
        shotScreenBearing = nil
        shotMessage = nil
    }

    private var routePanel: some View {
        VStack(spacing: 10) {
            Text("點地圖加入編號點位，或用十字座標加入。目前 \(library.draftPoints.count) 點")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 8) {
                smallButton("加入點位", icon: "plus.circle.fill") {
                    library.draftPoints.append(ShibaCoord(centerCoordinate))
                }
                smallButton("點位清單", icon: "list.number") {
                    showPointList = true
                }
                smallButton("清除", icon: "trash") {
                    library.draftPoints.removeAll()
                }
            }
            HStack(spacing: 10) {
                ShibaPrimaryButton(title: "保存路線", systemImage: "square.and.arrow.down.fill",
                                   color: ShibaTheme.orange,
                                   enabled: library.draftPoints.count >= 2) {
                    prepareSaveName()
                    showSaveSheet = true
                }
                ShibaPrimaryButton(title: "執行", systemImage: "play.fill",
                                   enabled: library.draftPoints.count >= 2) {
                    showExecuteSheet = true
                }
            }
        }
    }

    private func smallButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                Text(title).font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(ShibaTheme.navy)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(ShibaTheme.background))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: - 動作

    private func fly() {
        let trimmed = coordinateText.trimmingCharacters(in: .whitespacesAndNewlines)
        let target: CLLocationCoordinate2D
        if trimmed.isEmpty {
            target = centerCoordinate
        } else if let parsed = CoordinateParser.parseOne(trimmed), looksLikeCoordinate(trimmed) {
            target = parsed
        } else {
            // 不是座標就當地名／景點搜尋。
            searchPlace()
            return
        }
        runner.stop()
        session.teleport(to: target, pairing: pairing)
        library.recordTeleport(
            name: trimmed.isEmpty ? "地圖中央" : trimmed, coordinate: target)
        withAnimation {
            camera = .region(MKCoordinateRegion(
                center: target,
                span: MKCoordinateSpan(latitudeDelta: 0.01, longitudeDelta: 0.01)
            ))
        }
    }


    /// 展開瞬移時偵測剪貼簿座標並預填（iOS 可直接讀剪貼簿）。
    private func detectClipboardCoordinate() {
        guard panelRaw == "teleport",
              let text = UIPasteboard.general.string?
                .trimmingCharacters(in: .whitespacesAndNewlines),
              looksLikeCoordinate(text),
              CoordinateParser.parseOne(text) != nil,
              text != coordinateText
        else { return }
        coordinateText = text
        clipboardDetected = true
    }

    // MARK: - 地名／景點搜尋

    /// 判斷輸入是否為座標（兩個數字），地名含數字（如 101大樓）不誤判。
    private func looksLikeCoordinate(_ text: String) -> Bool {
        let pattern = #"^\s*-?\d{1,3}(?:\.\d+)?\s*[,，\s]\s*-?\d{1,3}(?:\.\d+)?\s*$"#
        return text.range(of: pattern, options: .regularExpression) != nil
    }

    private func searchPlace() {
        let query = coordinateText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            alertText = "請先輸入地名或景點，如 101大樓、羅浮宮、自由女神。"
            return
        }
        if looksLikeCoordinate(query), let parsed = CoordinateParser.parseOne(query) {
            withAnimation {
                camera = .region(MKCoordinateRegion(
                    center: parsed,
                    span: MKCoordinateSpan(latitudeDelta: 0.01, longitudeDelta: 0.01)))
            }
            return
        }
        guard !isSearchingPlace else { return }
        placeQuery = query
        placeResults = []
        isSearchingPlace = true
        showPlaceResults = true
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        request.region = MKCoordinateRegion(
            center: centerCoordinate,
            span: MKCoordinateSpan(latitudeDelta: 60, longitudeDelta: 60))
        MKLocalSearch(request: request).start { response, error in
            Task { @MainActor in
                isSearchingPlace = false
                _ = error
                let items = response?.mapItems ?? []
                placeResults = items.prefix(20).map { item in
                    PlaceResult(
                        name: item.name ?? query,
                        detail: item.placemark.title ?? "",
                        coordinate: item.placemark.coordinate)
                }
                // 清單已先開啟顯示「搜尋中…」；無結果時清單內顯示找不到提示，不再空白。
            }
        }
    }

    private func selectPlace(_ place: PlaceResult, fly: Bool) {
        showPlaceResults = false
        coordinateText = formatCoordinate(place.coordinate.latitude, place.coordinate.longitude)
        withAnimation {
            camera = .region(MKCoordinateRegion(
                center: place.coordinate,
                span: MKCoordinateSpan(latitudeDelta: 0.01, longitudeDelta: 0.01)))
        }
        if fly {
            runner.stop()
            session.teleport(to: place.coordinate, pairing: pairing)
        }
    }

    private var placeResultsSheet: some View {
        NavigationStack {
            Group {
                if isSearchingPlace {
                    VStack(spacing: 12) {
                        ProgressView()
                            .controlSize(.large)
                        Text("搜尋中…")
                            .font(.headline).foregroundStyle(ShibaTheme.navy)
                        Text("正在搜尋「\(placeQuery)」，請稍等幾秒。")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(ShibaTheme.background)
                } else if placeResults.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "magnifyingglass")
                            .font(.largeTitle).foregroundStyle(.secondary)
                        Text("找不到「\(placeQuery)」，換個名稱試試")
                            .font(.headline).foregroundStyle(ShibaTheme.navy)
                            .multilineTextAlignment(.center)
                        Text("可試城市、鄉鎮、國家或景點名稱，或直接輸入座標。")
                            .font(.subheadline).foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(24)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(ShibaTheme.background)
                } else {
                    placeResultsList
                }
            }
            .navigationTitle("搜尋結果（點選移動地圖）")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showPlaceResults = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var placeResultsList: some View {
            List(placeResults) { place in
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(place.name).font(.subheadline.weight(.semibold))
                            .foregroundStyle(ShibaTheme.navy)
                        if !place.detail.isEmpty {
                            Text(place.detail).font(.caption).foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        Text(formatCoordinate(place.coordinate.latitude, place.coordinate.longitude))
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("起飛") { selectPlace(place, fly: true) }
                        .font(.subheadline.bold()).foregroundStyle(.white)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(Capsule().fill(ShibaTheme.blue))
                        .buttonStyle(.plain)
                }
                .contentShape(Rectangle())
                .onTapGesture { selectPlace(place, fly: false) }
            }
    }

    private func saveFootprint() {
        let trimmed = coordinateText.trimmingCharacters(in: .whitespacesAndNewlines)
        let target = trimmed.isEmpty ? centerCoordinate : CoordinateParser.parseOne(trimmed)
        guard let target else {
            alertText = "座標格式不正確，無法存入腳印。地名請先搜尋選定位置後再存入。"
            return
        }
        library.addFootprint(
            name: formatCoordinate(target.latitude, target.longitude),
            coordinate: target
        )
        alertText = "已存入腳印，可到「路徑庫」查看。"
    }

    private func prepareSaveName() {
        let count = library.draftPoints.count
        saveName = "路線 \(count)點"
        guard let first = library.draftPoints.first else { return }
        let location = CLLocation(latitude: first.latitude, longitude: first.longitude)
        CLGeocoder().reverseGeocodeLocation(location) { placemarks, _ in
            if let country = placemarks?.first?.country {
                Task { @MainActor in
                    saveName = "\(country) \(count)點"
                }
            }
        }
    }

    // MARK: - 彈窗

    private var speedSheet: some View {
        SpeedPickerSheet(speedKmh: $speedKmh)
            .presentationDetents([.height(320)])
    }

    private var pointListSheet: some View {
        NavigationStack {
            Group {
                if library.draftPoints.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "mappin.slash").font(.largeTitle).foregroundStyle(.secondary)
                        Text("還沒有點位").font(.headline).foregroundStyle(ShibaTheme.navy)
                        Text("回到首頁切到「路線」，點地圖或按「加入點位」。")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(ShibaTheme.background)
                } else {
                    List {
                        ForEach(Array(library.draftPoints.enumerated()), id: \.element.id) { index, point in
                            HStack(spacing: 10) {
                                Text("\(index + 1)")
                                    .font(.caption.bold()).foregroundStyle(.white)
                                    .frame(width: 24, height: 24)
                                    .background(Circle().fill(ShibaTheme.blue))
                                Text(formatCoordinate(point.latitude, point.longitude))
                                    .font(.subheadline.monospacedDigit())
                                Spacer()
                                Image(systemName: "line.3.horizontal").foregroundStyle(.secondary)
                            }
                        }
                        .onMove { source, destination in
                            library.draftPoints.move(fromOffsets: source, toOffset: destination)
                        }
                        .onDelete { offsets in
                            library.draftPoints.remove(atOffsets: offsets)
                        }
                    }
                    .environment(\.editMode, .constant(.active))
                }
            }
            .navigationTitle("點位清單（\(library.draftPoints.count) 點）")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { showPointList = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var saveSheet: some View {
        NavigationStack {
            VStack(spacing: 16) {
                TextField("路線名稱", text: $saveName)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 12)
                    .background(RoundedRectangle(cornerRadius: 12).fill(ShibaTheme.card))
                Text("將保存 \(library.draftPoints.count) 個點位到路徑庫。")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                ShibaPrimaryButton(title: "保存到路徑庫", systemImage: "square.and.arrow.down.fill",
                                   enabled: !saveName.trimmingCharacters(in: .whitespaces).isEmpty) {
                    library.addRoute(
                        name: saveName.trimmingCharacters(in: .whitespacesAndNewlines),
                        points: library.draftPoints
                    )
                    showSaveSheet = false
                    alertText = "路線已保存到路徑庫。"
                }
                Spacer()
            }
            .padding(16)
            .background(ShibaTheme.background.ignoresSafeArea())
            .navigationTitle("保存路線")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showSaveSheet = false }
                }
            }
        }
        .presentationDetents([.height(280)])
    }
}

struct SpeedPickerSheet: View {
    @Binding var speedKmh: Double
    @Environment(\.dismiss) private var dismiss
    @State private var customText = ""

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Text("目前速度：\(formatSpeed(speedKmh)) km/h")
                    .font(.headline).foregroundStyle(ShibaTheme.navy)
                HStack(spacing: 8) {
                    ForEach([5.0, 10.0, 18.0, 30.0], id: \.self) { preset in
                        ShibaChip(title: "\(formatSpeed(preset))", selected: speedKmh == preset) {
                            speedKmh = preset
                        }
                    }
                    Text("km/h").foregroundStyle(.secondary)
                }
                HStack(spacing: 10) {
                    TextField("自訂速度（0.5–60）", text: $customText)
                        .keyboardType(.decimalPad)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 11)
                        .background(RoundedRectangle(cornerRadius: 12).fill(ShibaTheme.card))
                    Button("套用") {
                        if let value = Double(customText) {
                            speedKmh = min(60, max(0.5, value))
                            dismiss()
                        }
                    }
                    .font(.headline)
                    .foregroundStyle(ShibaTheme.blue)
                }
                Text("速度會套用到路線執行與搖桿移動，並自動保存。")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
            }
            .padding(16)
            .background(ShibaTheme.background.ignoresSafeArea())
            .navigationTitle("移動速度")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}

struct PlaceResult: Identifiable {
    var id = UUID()
    var name: String
    var detail: String
    var coordinate: CLLocationCoordinate2D
}
