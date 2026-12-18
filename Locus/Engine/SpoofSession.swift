import CoreLocation
import Foundation
import MapKit
import UIKit
import UserNotifications

enum TravelMode: String, CaseIterable, Identifiable {
    case walk, run, cycle, drive

    var id: String { rawValue }

    var title: String {
        switch self {
        case .walk: return "步行"
        case .run: return "跑步"
        case .cycle: return "騎車"
        case .drive: return "開車"
        }
    }

    var icon: String {
        switch self {
        case .walk: return "figure.walk"
        case .run: return "figure.run"
        case .cycle: return "bicycle"
        case .drive: return "car.fill"
        }
    }

    /// Base meters per second before natural variation.
    var baseSpeed: CLLocationSpeed {
        switch self {
        case .walk: return 1.4
        case .run: return 3.3
        case .cycle: return 6.5
        case .drive: return 13.4
        }
    }

    var mkTransportType: MKDirectionsTransportType {
        switch self {
        case .walk, .run: return .walking
        case .cycle, .drive: return .automobile
        }
    }
}

enum SpoofStatus: Equatable {
    case idle
    case connecting
    case active
    case reconnecting
    case dropped(String)

    var label: String {
        switch self {
        case .idle: return "未啟動"
        case .connecting: return "連線中…"
        case .active: return "虛擬定位中"
        case .reconnecting: return "重新連線中…"
        case .dropped: return "已中斷"
        }
    }

    var isDropped: Bool {
        if case .dropped = self { return true }
        return false
    }
}

enum HandshakeState: Equatable {
    case idle
    case testing
    case success(milliseconds: Int, channelIP: String, at: Date)
    case failure(title: String, advice: String)
}

@MainActor
final class SpoofSession: ObservableObject {
    @Published var status: SpoofStatus = .idle
    @Published var pin: CLLocationCoordinate2D?
    @Published var simulated: CLLocationCoordinate2D?
    @Published var travelMode: TravelMode = .walk
    @Published var mapStyleIndex: Int = 0
    @Published var lastError: String?
    @Published var isBusy = false
    @Published var joystickActive = false
    /// 使用者自訂速度（km/h），搖桿與路線共用，持久保存由介面層負責。
    @Published var speedKmh: Double = 18
    /// 通道握手狀態；成功後連線保持暖機，瞬移／路線直接沿用。
    @Published var handshakeState: HandshakeState = .idle
    /// 隧道中斷提示（橫幅顯示）：自動重試中或重試用盡需手動處理時有值。
    @Published private(set) var connectionNotice: String?
    /// 是否正在有限次數自動重新握手（最多 3 次）。
    @Published private(set) var isReconnecting = false
    /// 自動重試用盡、連線已中斷，需用戶手動重新握手。
    @Published private(set) var connectionDropped = false

    var channelWarmed: Bool {
        if case .success = handshakeState { return true }
        return false
    }

    @Published var favorites: [SavedPlace] = []
    @Published var recents: [SavedPlace] = []

    private var resendTimer: Timer?
    private var healthTimer: Timer?
    private var joystickTimer: Timer?
    private var routeTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?
    /// 中斷時最新想套用的座標，重新握手成功後補套用（路線不跳回舊點）。
    private var pendingCoordinate: CLLocationCoordinate2D?
    private var dropNotified = false
    private var backgroundTask = UIBackgroundTaskIdentifier.invalid
    private var joystickVector: CGVector = .zero
    private let locationKeeper = BackgroundKeepAlive()

    private let favoritesKey = "locus.favorites"
    private let recentsKey = "locus.recents"

    init() {
        favorites = SavedPlace.load(key: favoritesKey)
        recents = SavedPlace.load(key: recentsKey)
    }

    var isSpoofing: Bool {
        if case .active = status { return true }
        if case .reconnecting = status { return true }
        return false
    }

    func teleport(to coordinate: CLLocationCoordinate2D, pairing: PairingStore) {
        guard pairing.hasPairingFile else {
            lastError = "尚未配對：請先到「設定」完成本機配對或匯入配對檔。"
            return
        }
        pin = coordinate
        if connectionDropped {
            connectionDropped = false
            connectionNotice = nil
            dropNotified = false
        }
        apply(coordinate, pairing: pairing, markRecent: true)
    }

    /// 📡 測試通道握手：真的用配對憑證經迴圈通道建立 DVT 定位模擬連線驗證。
    func testHandshake(pairing: PairingStore) {
        guard handshakeState != .testing else { return }
        guard pairing.hasPairingFile else {
            handshakeState = .failure(
                title: "尚未配對",
                advice: "請先完成本機配對（iOS 27）或匯入 RPPairing 配對檔，再測試握手。")
            return
        }
        guard LocalDevVPN.isConnected else {
            handshakeState = .failure(
                title: "迴圈隧道未連線",
                advice: "請先開啟迴圈隧道並連線（LocalDevVPN 按 Connect，或 Clash Mi 的 Loopback 已連線），回到 ShiBaGPS 再按一次測試。")
            return
        }
        handshakeState = .testing
        let pairingPath = pairing.pairingPath
        let channelIP = TunnelConfig.targetIP
        Task.detached(priority: .userInitiated) {
            let result = LocationEngine.handshake(pairingPath: pairingPath, deviceIP: channelIP)
            await MainActor.run { [weak self] in
                guard let self else { return }
                switch result {
                case .success(let ms):
                    self.handshakeState = .success(milliseconds: ms, channelIP: channelIP, at: Date())
                    self.lastError = nil
                    if !self.isReconnecting {
                        self.connectionDropped = false
                        self.connectionNotice = nil
                        self.dropNotified = false
                    }
                    self.beginBackground()
                case .failure(let error):
                    self.handshakeState = .failure(
                        title: Self.handshakeFailureTitle(error),
                        advice: Self.handshakeFailureAdvice(error))
                }
            }
        }
    }

    /// 失敗建議：原始診斷（階段＋錯誤碼）＋依序檢查清單。
    private static func handshakeFailureAdvice(_ error: LocationEngineError) -> String {
        var lines: [String] = []
        if let diagnostic = LocationEngine.lastDiagnostic {
            lines.append("診斷：\(diagnostic)")
        }
        lines.append("請依序檢查：")
        lines.append("① 先連 Wi-Fi，或下拉控制中心暫時關閉「行動數據」再按握手（行動網路下直接握手常被擋，照 SOP 成功後再開回）。")
        lines.append("② 確認迴圈隧道已連線（LocalDevVPN／Clash Mi Loopback），Tunnel IP 有顯示。")
        lines.append("③ 重新在本機配對：先「移除配對檔」，再「在本機配對」重新產生憑證。")
        lines.append("④ 確認 iPhone「設定 → 隱私權與安全性 → 開發者模式」已開啟。")
        lines.append("⑤ 若同時用 SideStore：先關閉 SideStore 的 VPN（不要開它的 WireGuard／StosVPN），只留 Clash Mi Loopback 或 LocalDevVPN 這一條迴圈隧道，並關閉 SideStore 背景自動續簽／按需 VPN，再重新握手；仍失敗請移除配對檔重新配對。")
        return lines.joined(separator: "\n")
    }

    private static func handshakeFailureTitle(_ error: LocationEngineError) -> String {
        switch error {
        case .pairingRead: return "配對憑證讀取失敗"
        case .tunnelCreate: return "通道無回應或憑證被拒（Connection Reset）"
        case .remoteServer: return "RemoteXPC 握手失敗"
        case .simulationCreate: return "定位模擬服務開啟失敗"
        case .invalidIP: return "通道 IP 不正確"
        case .locationSet, .locationClear, .notActive: return "握手失敗"
        }
    }

    func stop(pairing: PairingStore) {
        routeTask?.cancel()
        routeTask = nil
        reconnectTask?.cancel()
        reconnectTask = nil
        isReconnecting = false
        connectionDropped = false
        connectionNotice = nil
        pendingCoordinate = nil
        dropNotified = false
        stopJoystick()
        stopResend()
        stopHealth()
        isBusy = true
        let result = LocationEngine.clear()
        isBusy = false
        switch result {
        case .success:
            simulated = nil
            status = .idle
            handshakeState = .idle
            endBackground()
            // Keep location updates running so the map puck / locate button
            // can return to the real GPS fix (not the leftover pin).
            locationKeeper.start()
        case .failure(let error):
            lastError = error.localizedDescription
            status = .dropped(error.localizedDescription)
            postDropNotification(error.localizedDescription)
        }
    }

    /// Best-known real device coordinate (not the teleport pin).
    var realCoordinate: CLLocationCoordinate2D? {
        locationKeeper.lastKnownCoordinate
    }

    /// Start lightweight GPS updates for the map puck / locate button.
    func startLocationUpdates() {
        locationKeeper.start()
    }

    func startJoystick(pairing: PairingStore) {
        guard pairing.hasPairingFile else {
            lastError = "尚未配對：請先到「設定」完成本機配對或匯入配對檔。"
            return
        }
        let start = simulated ?? pin ?? locationKeeper.lastKnownCoordinate
        guard let start else {
            lastError = "請先瞬移到一個位置，再使用搖桿。"
            return
        }
        if simulated == nil {
            apply(start, pairing: pairing, markRecent: false)
        }
        joystickActive = true
        joystickTimer?.invalidate()
        joystickTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.tickJoystick(pairing: pairing)
            }
        }
    }

    func updateJoystick(vector: CGVector) {
        joystickVector = vector
    }

    func stopJoystick() {
        joystickActive = false
        joystickVector = .zero
        joystickTimer?.invalidate()
        joystickTimer = nil
    }

    func followRoute(_ coordinates: [CLLocationCoordinate2D], pairing: PairingStore) {
        guard pairing.hasPairingFile, coordinates.count >= 2 else { return }
        routeTask?.cancel()
        stopJoystick()
        let mode = travelMode
        routeTask = Task { [weak self] in
            guard let self else { return }
            var previous = coordinates[0]
            await MainActor.run {
                self.apply(previous, pairing: pairing, markRecent: true)
            }
            for next in coordinates.dropFirst() {
                if Task.isCancelled { break }
                let distance = CLLocation(latitude: previous.latitude, longitude: previous.longitude)
                    .distance(from: CLLocation(latitude: next.latitude, longitude: next.longitude))
                var speed = mode.baseSpeed * Double.random(in: 0.88...1.12)
                speed = max(0.8, speed)
                let stepMeters: CLLocationDistance = min(12, max(4, speed * 0.5))
                let steps = max(1, Int(ceil(distance / stepMeters)))
                for i in 1...steps {
                    if Task.isCancelled { break }
                    let t = Double(i) / Double(steps)
                    let coord = CLLocationCoordinate2D(
                        latitude: previous.latitude + (next.latitude - previous.latitude) * t,
                        longitude: previous.longitude + (next.longitude - previous.longitude) * t
                    )
                    let delay = stepMeters / speed
                    try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                    await MainActor.run {
                        self.apply(coord, pairing: pairing, markRecent: false)
                    }
                }
                previous = next
            }
        }
    }

    func addFavorite(name: String, coordinate: CLLocationCoordinate2D) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let place = SavedPlace(
            name: trimmed.isEmpty ? Self.coordinateLabel(coordinate) : trimmed,
            latitude: coordinate.latitude,
            longitude: coordinate.longitude
        )
        // Don't let a generic star overwrite a named favorite for the same spot.
        if let existing = favorites.first(where: { $0.id == place.id }),
           Self.isGenericFavoriteName(place.name),
           !Self.isGenericFavoriteName(existing.name) {
            return
        }
        favorites.removeAll { $0.id == place.id }
        favorites.insert(place, at: 0)
        SavedPlace.save(favorites, key: favoritesKey)
    }

    func renameFavorite(_ place: SavedPlace, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let index = favorites.firstIndex(where: { $0.id == place.id }) else { return }
        favorites[index].name = trimmed
        SavedPlace.save(favorites, key: favoritesKey)
    }

    func removeFavorite(_ place: SavedPlace) {
        favorites.removeAll { $0.id == place.id }
        SavedPlace.save(favorites, key: favoritesKey)
    }

    func removeRecent(_ place: SavedPlace) {
        recents.removeAll { $0.id == place.id }
        SavedPlace.save(recents, key: recentsKey)
    }

    /// Best display name for starring the current pin (search title, matching recent, etc.).
    func suggestedFavoriteName(for coordinate: CLLocationCoordinate2D, fallback: String? = nil) -> String {
        if let fallback, !fallback.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return fallback.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let favorite = favorites.first(where: { $0.id == SavedPlace(name: "", latitude: coordinate.latitude, longitude: coordinate.longitude).id }),
           !Self.isGenericFavoriteName(favorite.name) {
            return favorite.name
        }
        if let recent = recents.first(where: {
            abs($0.latitude - coordinate.latitude) < 0.00015 && abs($0.longitude - coordinate.longitude) < 0.00015
        }), !Self.isGenericFavoriteName(recent.name) {
            return recent.name
        }
        return Self.coordinateLabel(coordinate)
    }

    private static func coordinateLabel(_ coordinate: CLLocationCoordinate2D) -> String {
        String(format: "%.5f, %.5f", coordinate.latitude, coordinate.longitude)
    }

    private static func isGenericFavoriteName(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "Favorite" { return true }
        // Coordinate-looking labels from older teleports.
        let parts = trimmed.split(separator: ",")
        if parts.count == 2,
           Double(parts[0].trimmingCharacters(in: .whitespaces)) != nil,
           Double(parts[1].trimmingCharacters(in: .whitespaces)) != nil {
            return true
        }
        return false
    }

    /// 路線引擎專用：套用座標但不寫入最近紀錄。
    @discardableResult
    func applyCoordinate(_ coordinate: CLLocationCoordinate2D, pairing: PairingStore) -> Bool {
        guard pairing.hasPairingFile else {
            lastError = "尚未配對：請先到「設定」完成本機配對或匯入配對檔。"
            return false
        }
        return apply(coordinate, pairing: pairing, markRecent: false)
    }

    /// 一鍵重新握手（中斷橫幅按鈕）：取消自動重試計時，立即握手並補套用最新座標。
    func reconnectNow(pairing: PairingStore) {
        guard pairing.hasPairingFile else {
            lastError = "尚未配對：請先到「設定」完成本機配對或匯入配對檔。"
            return
        }
        reconnectTask?.cancel()
        reconnectTask = nil
        connectionDropped = false
        dropNotified = false
        isReconnecting = true
        status = .reconnecting
        connectionNotice = "正在重新握手…請確認迴圈隧道（Clash Mi Loopback／LocalDevVPN）已連線，且 SideStore 的 VPN／背景自動續簽已關閉。"
        let target = pendingCoordinate ?? simulated ?? pin
        let pairingPath = pairing.pairingPath
        let channelIP = TunnelConfig.targetIP
        Task.detached(priority: .userInitiated) {
            let result = LocationEngine.handshake(pairingPath: pairingPath, deviceIP: channelIP)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isReconnecting = false
                switch result {
                case .success(let ms):
                    self.handshakeState = .success(milliseconds: ms, channelIP: channelIP, at: Date())
                    self.connectionNotice = nil
                    self.lastError = nil
                    if let target {
                        self.pendingCoordinate = nil
                        self.apply(target, pairing: pairing, markRecent: false)
                    } else {
                        self.status = .idle
                    }
                case .failure(let error):
                    self.handshakeState = .failure(
                        title: Self.handshakeFailureTitle(error),
                        advice: Self.handshakeFailureAdvice(error))
                    self.status = .dropped(error.localizedDescription)
                    self.connectionDropped = true
                    self.connectionNotice = Self.droppedNotice(error)
                    self.stopResend()
                    self.stopHealth()
                }
            }
        }
    }

    /// 關閉中斷橫幅（連線狀態不變，仍可到設定頁重新握手）。
    func dismissConnectionNotice() {
        if !isReconnecting { connectionNotice = nil }
    }

    private static func droppedNotice(_ error: LocationEngineError) -> String {
        "隧道連線中斷，自動重新握手 3 次仍失敗，已停止重試避免耗電。常見原因：迴圈隧道被切換／關閉，或 SideStore 背景自動續簽、按需 VPN 把隧道踢掉。請確認只開一條迴圈隧道（Clash Mi Loopback 或 LocalDevVPN，不要另外開 SideStore 的 WireGuard／StosVPN），關閉 SideStore 背景自動續簽後，按「一鍵重新握手」。原始錯誤：\(error.localizedDescription)"
    }

    /// 有限次數自動重新握手：最多 3 次，間隔 2／5／10 秒；用盡就停下提示手動處理。
    private func scheduleReconnect(pairing: PairingStore, error: LocationEngineError) {
        guard reconnectTask == nil, !connectionDropped else { return }
        isReconnecting = true
        status = .reconnecting
        if !dropNotified {
            dropNotified = true
            postDropNotification("隧道連線中斷，正在自動重新握手（最多 3 次）。")
        }
        reconnectTask = Task { [weak self] in
            let delays: [UInt64] = [2, 5, 10]
            var lastError = error
            for (index, delay) in delays.enumerated() {
                guard let self, !Task.isCancelled else { return }
                self.connectionNotice = "隧道連線中斷（可能被 SideStore 背景續簽或 VPN 切換踢掉），\(delay) 秒後自動重新握手（第 \(index + 1)/3 次）…路線已暫停等待。"
                try? await Task.sleep(nanoseconds: delay * 1_000_000_000)
                guard !Task.isCancelled else { return }
                self.connectionNotice = "正在自動重新握手（第 \(index + 1)/3 次）…"
                let pairingPath = pairing.pairingPath
                let channelIP = TunnelConfig.targetIP
                let result = await Task.detached(priority: .userInitiated) {
                    LocationEngine.handshake(pairingPath: pairingPath, deviceIP: channelIP)
                }.value
                guard !Task.isCancelled else { return }
                switch result {
                case .success(let ms):
                    self.handshakeState = .success(milliseconds: ms, channelIP: channelIP, at: Date())
                    self.reconnectTask = nil
                    self.isReconnecting = false
                    self.connectionNotice = nil
                    self.dropNotified = false
                    self.lastError = nil
                    if let target = self.pendingCoordinate ?? self.simulated {
                        self.pendingCoordinate = nil
                        self.apply(target, pairing: pairing, markRecent: false)
                    } else {
                        self.status = .idle
                    }
                    return
                case .failure(let handshakeError):
                    lastError = handshakeError
                }
            }
            guard let self, !Task.isCancelled else { return }
            self.reconnectTask = nil
            self.isReconnecting = false
            self.connectionDropped = true
            self.status = .dropped(lastError.localizedDescription)
            self.handshakeState = .failure(
                title: Self.handshakeFailureTitle(lastError),
                advice: Self.handshakeFailureAdvice(lastError))
            self.connectionNotice = Self.droppedNotice(lastError)
            self.stopResend()
            self.stopHealth()
            self.postDropNotification("自動重新握手 3 次仍失敗，已停止。請檢查隧道後手動重新握手。")
        }
    }

    @discardableResult
    private func apply(_ coordinate: CLLocationCoordinate2D, pairing: PairingStore, markRecent: Bool) -> Bool {
        // 重試中／已中斷：只記最新座標，不再反覆打隧道、不重複跳錯誤視窗。
        if isReconnecting || connectionDropped {
            pendingCoordinate = coordinate
            return false
        }
        if status == .idle || status.isDropped {
            status = .connecting
        }
        isBusy = true
        let result = LocationEngine.set(
            latitude: coordinate.latitude,
            longitude: coordinate.longitude,
            pairingPath: pairing.pairingPath,
            deviceIP: TunnelConfig.targetIP
        )
        isBusy = false
        switch result {
        case .success:
            simulated = coordinate
            pin = coordinate
            status = .active
            lastError = nil
            beginBackground()
            locationKeeper.start()
            startResend(pairing: pairing)
            startHealth(pairing: pairing)
            if markRecent {
                pushRecent(coordinate)
            }
            return true
        case .failure(let error):
            if simulated != nil {
                // 運行中中斷：橫幅提示＋有限次數自動重新握手，不跳重複彈窗。
                pendingCoordinate = coordinate
                scheduleReconnect(pairing: pairing, error: error)
            } else {
                lastError = error.localizedDescription
                status = .idle
            }
            return false
        }
    }

    private func tickJoystick(pairing: PairingStore) {
        guard joystickActive, let current = simulated else { return }
        let magnitude = hypot(joystickVector.dx, joystickVector.dy)
        guard magnitude > 0.08 else { return }
        let nx = joystickVector.dx / magnitude
        let ny = -joystickVector.dy / magnitude
        let speed = (speedKmh / 3.6) * min(1.0, magnitude) * Double.random(in: 0.9...1.1)
        let dt = 0.25
        let meters = speed * dt
        let next = offset(coordinate: current, eastMeters: nx * meters, northMeters: ny * meters)
        apply(next, pairing: pairing, markRecent: false)
    }

    private func startResend(pairing: PairingStore) {
        resendTimer?.invalidate()
        resendTimer = Timer.scheduledTimer(withTimeInterval: 8, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let sim = self.simulated,
                      !self.isReconnecting, !self.connectionDropped else { return }
                let result = LocationEngine.set(
                    latitude: sim.latitude,
                    longitude: sim.longitude,
                    pairingPath: pairing.pairingPath,
                    deviceIP: TunnelConfig.targetIP
                )
                if case .failure(let error) = result {
                    self.pendingCoordinate = sim
                    self.scheduleReconnect(pairing: pairing, error: error)
                }
            }
        }
    }

    private func stopResend() {
        resendTimer?.invalidate()
        resendTimer = nil
    }

    private func startHealth(pairing: PairingStore) {
        healthTimer?.invalidate()
        healthTimer = Timer.scheduledTimer(withTimeInterval: 12, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let sim = self.simulated,
                      !self.isReconnecting, !self.connectionDropped else { return }
                if !LocationEngine.isSessionActive, self.isSpoofing {
                    self.pendingCoordinate = sim
                    self.scheduleReconnect(pairing: pairing, error: .tunnelCreate)
                }
            }
        }
    }

    private func stopHealth() {
        healthTimer?.invalidate()
        healthTimer = nil
    }

    private func pushRecent(_ coordinate: CLLocationCoordinate2D) {
        pushNamedRecent(
            name: Self.coordinateLabel(coordinate),
            coordinate: coordinate
        )
    }

    func pushNamedRecent(name: String, coordinate: CLLocationCoordinate2D) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let place = SavedPlace(
            name: trimmed.isEmpty ? Self.coordinateLabel(coordinate) : trimmed,
            latitude: coordinate.latitude,
            longitude: coordinate.longitude
        )
        recents.removeAll {
            abs($0.latitude - place.latitude) < 0.00015 && abs($0.longitude - place.longitude) < 0.00015
        }
        recents.insert(place, at: 0)
        if recents.count > 20 { recents = Array(recents.prefix(20)) }
        SavedPlace.save(recents, key: recentsKey)
    }

    private func beginBackground() {
        guard backgroundTask == .invalid else { return }
        backgroundTask = UIApplication.shared.beginBackgroundTask { [weak self] in
            self?.endBackground()
        }
    }

    private func endBackground() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }

    private func postDropNotification(_ message: String) {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        let content = UNMutableNotificationContent()
        content.title = "ShiBaGPS 虛擬定位中斷"
        content.body = message
        content.sound = .default
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    private func offset(coordinate: CLLocationCoordinate2D, eastMeters: Double, northMeters: Double) -> CLLocationCoordinate2D {
        let earth = 6378137.0
        let dLat = northMeters / earth * (180 / .pi)
        let dLon = eastMeters / (earth * cos(coordinate.latitude * .pi / 180)) * (180 / .pi)
        return CLLocationCoordinate2D(latitude: coordinate.latitude + dLat, longitude: coordinate.longitude + dLon)
    }
}
