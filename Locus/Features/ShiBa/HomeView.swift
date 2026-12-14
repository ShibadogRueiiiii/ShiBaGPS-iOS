import CoreLocation
import MapKit
import SwiftUI

struct HomeView: View {
    @Binding var selectedTab: Int
    @EnvironmentObject private var session: SpoofSession
    @EnvironmentObject private var pairing: PairingStore
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var runner: RouteRunner

    @AppStorage("shiba.speedKmh") private var speedKmh: Double = 18
    @AppStorage("shiba.homePanel") private var panelRaw: String = "teleport"
    @AppStorage("shiba.coordinateText") private var coordinateText: String = ""

    @State private var camera: MapCameraPosition = .region(MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 22.6273, longitude: 120.3014), // 高雄中央公園
        span: MKCoordinateSpan(latitudeDelta: 0.02, longitudeDelta: 0.02)
    ))
    @State private var centerCoordinate = CLLocationCoordinate2D(latitude: 22.6273, longitude: 120.3014)
    @State private var mapStyleIndex = 0
    @State private var showSpeedSheet = false
    @State private var showJoystick = false
    @State private var showPointList = false
    @State private var showSaveSheet = false
    @State private var showExecuteSheet = false
    @State private var saveName = ""
    @State private var alertText: String?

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
        }
        .onChange(of: speedKmh) { _, value in session.speedKmh = value }
        .sheet(isPresented: $showSpeedSheet) { speedSheet }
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
            }
            .onTapGesture { point in
                guard isRoutePanel, let coord = proxy.convert(point, from: .local) else { return }
                library.draftPoints.append(ShibaCoord(coord))
            }
        }
        .ignoresSafeArea(edges: .top)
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

    private var statusLabel: String {
        if !pairing.hasPairingFile { return "未配對" }
        if session.isSpoofing { return "虛擬定位中" }
        if session.channelWarmed { return "通道已握手" }
        if LocalDevVPN.isConnected { return "本機隧道已連接" }
        return "隧道未連線"
    }

    private var statusColor: Color {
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
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(runner.progressText)
                    .font(.subheadline.bold())
                    .foregroundStyle(ShibaTheme.navy)
                    .lineLimit(1)
                Text("\(runner.mode.title)・\(runner.statusText)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            ShibaIconButton(systemImage: runner.isPaused ? "play.fill" : "pause.fill", size: 40) {
                if runner.isPaused { runner.resume() } else { runner.pause() }
            }
            ShibaIconButton(systemImage: "stop.fill", tint: ShibaTheme.red, size: 40) {
                runner.stop()
            }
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
            }
            .padding(4)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(ShibaTheme.background))

            if isRoutePanel {
                routePanel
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
                TextField("輸入座標（例：25.033000, 121.565400）", text: $coordinateText)
                    .keyboardType(.numbersAndPunctuation)
                    .autocorrectionDisabled()
                    .padding(.horizontal, 12)
                    .padding(.vertical, 11)
                    .background(RoundedRectangle(cornerRadius: 12).fill(ShibaTheme.background))
                ShibaIconButton(systemImage: "doc.on.clipboard", size: 42) {
                    if let text = UIPasteboard.general.string {
                        coordinateText = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                }
            }
            Text("留空直接起飛，將飛到地圖中央十字位置（\(formatCoordinate(centerCoordinate.latitude, centerCoordinate.longitude))）")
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
        } else if let parsed = CoordinateParser.parseOne(trimmed) {
            target = parsed
        } else {
            alertText = "座標格式不正確，請輸入「緯度, 經度」，例如 25.033000, 121.565400。"
            return
        }
        runner.stop()
        session.teleport(to: target, pairing: pairing)
        withAnimation {
            camera = .region(MKCoordinateRegion(
                center: target,
                span: MKCoordinateSpan(latitudeDelta: 0.01, longitudeDelta: 0.01)
            ))
        }
    }

    private func saveFootprint() {
        let trimmed = coordinateText.trimmingCharacters(in: .whitespacesAndNewlines)
        let target = trimmed.isEmpty ? centerCoordinate : CoordinateParser.parseOne(trimmed)
        guard let target else {
            alertText = "座標格式不正確，無法存入腳印。"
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
