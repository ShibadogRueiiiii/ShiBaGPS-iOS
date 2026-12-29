import ActivityKit
import CoreLocation
import Foundation

enum ShibaRunMode: String, CaseIterable, Identifiable {
    case cruise, flower, fruit, pot
    var id: String { rawValue }
    var title: String {
        switch self {
        case .cruise: return "巡航"
        case .flower: return "繞圈種花"
        case .fruit: return "跳點收果"
        case .pot: return "掛盆"
        }
    }
    var icon: String {
        switch self {
        case .cruise: return "arrow.triangle.2.circlepath"
        case .flower: return "camera.macro"
        case .fruit: return "apple.logo"
        case .pot: return "leaf.fill"
        }
    }
}

enum ShibaLoopStyle: String, CaseIterable, Identifiable {
    case returnToStart, pingPong
    var id: String { rawValue }
    var title: String {
        switch self {
        case .returnToStart: return "回到起點"
        case .pingPong: return "折返"
        }
    }
}

struct ShibaRunParams {
    var mode: ShibaRunMode = .cruise
    var speedKmh: Double = 18
    var laps: Int = 1            // 巡航圈數，0 = 無限
    var loopStyle: ShibaLoopStyle = .returnToStart
    var flowerRadius: Double = 28
    var flowerStartWait: Double = 1
    var flowerEndWait: Double = 3
    var potFirstWait: Double = 300
    var potWait: Double = 300
    var potRadius: Double = 10   // 掛盆互動範圍（公尺），0 = 原地停留
}

/// 路線進度記憶（暫停/停止自動保存，下次執行同一條路線詢問繼續或重新開始）。
struct SavedRouteProgress: Codable {
    var name: String
    var modeRaw: String
    var pointIndex: Int      // 1-based 目前點位
    var lap: Int
    var forward: Bool
    var pointsCount: Int
    var fingerprint: String
    var savedAt: Date
    var speedKmh: Double
    var laps: Int
    var loopStyleRaw: String
    var flowerRadius: Double
    var flowerStartWait: Double
    var flowerEndWait: Double
    var potFirstWait: Double
    var potWait: Double
    var potRadius: Double

    var params: ShibaRunParams {
        var p = ShibaRunParams()
        p.mode = ShibaRunMode(rawValue: modeRaw) ?? .cruise
        p.speedKmh = speedKmh
        p.laps = laps
        p.loopStyle = ShibaLoopStyle(rawValue: loopStyleRaw) ?? .returnToStart
        p.flowerRadius = flowerRadius
        p.flowerStartWait = flowerStartWait
        p.flowerEndWait = flowerEndWait
        p.potFirstWait = potFirstWait
        p.potWait = potWait
        p.potRadius = potRadius
        return p
    }
}

enum RouteProgressStore {
    private static let key = "shiba.routeProgress.v1"

    static func fingerprint(name: String, points: [CLLocationCoordinate2D]) -> String {
        let lat = points.reduce(0.0) { $0 + $1.latitude }
        let lon = points.reduce(0.0) { $0 + $1.longitude }
        return "\(name)|\(points.count)|\(String(format: "%.5f", lat))|\(String(format: "%.5f", lon))"
    }

    private static func loadAll() -> [String: SavedRouteProgress] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let dict = try? JSONDecoder().decode([String: SavedRouteProgress].self, from: data)
        else { return [:] }
        return dict
    }

    private static func saveAll(_ dict: [String: SavedRouteProgress]) {
        if let data = try? JSONEncoder().encode(dict) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    static func save(_ progress: SavedRouteProgress) {
        var dict = loadAll()
        dict[progress.fingerprint] = progress
        saveAll(dict)
    }

    /// 取出有效進度；路線點位變更/失效時安全忽略並清除。
    static func validProgress(name: String, points: [CLLocationCoordinate2D]) -> SavedRouteProgress? {
        let fp = fingerprint(name: name, points: points)
        guard let progress = loadAll()[fp] else { return nil }
        guard progress.pointsCount == points.count,
              progress.pointIndex >= 1, progress.pointIndex <= points.count,
              ShibaRunMode(rawValue: progress.modeRaw) != nil
        else {
            clear(fingerprint: fp)
            return nil
        }
        return progress
    }

    static func clear(fingerprint: String) {
        var dict = loadAll()
        dict.removeValue(forKey: fingerprint)
        saveAll(dict)
    }
}

/// 路線執行引擎：巡航／繞圈種花／跳點收果／掛盆，支援暫停、繼續、停止與進度顯示。
@MainActor
final class RouteRunner: ObservableObject {
    @Published private(set) var isRunning = false
    @Published private(set) var isPaused = false
    @Published private(set) var routeName = ""
    @Published private(set) var mode: ShibaRunMode = .cruise
    @Published private(set) var currentPoint = 0
    @Published private(set) var totalPoints = 0
    @Published private(set) var currentLap = 1
    @Published private(set) var totalLaps = 1   // 0 = 無限
    @Published private(set) var statusText = ""
    @Published private(set) var estimatedFinish: Date?
    /// Live Activity 不可用（未授權／簽名或擴充問題）時的降級提示，路線照常運行。
    @Published private(set) var liveActivityNotice: String?

    private var task: Task<Void, Never>?
    /// 目前執行路線的全部座標點（供首頁地圖畫連線與編號圖釘），停止/完成後清除。
    @Published private(set) var runPoints: [CLLocationCoordinate2D] = []
    private var runParams = ShibaRunParams()
    /// 「跳到下一個點位」請求：移動/停留原語看到後立即結束目前點，模式迴圈進下一點時清除。
    private var skipPending = false
    private var currentForward = true
    private var activity: Activity<RouteActivityAttributes>?
    private weak var session: SpoofSession?
    private var pairing: PairingStore?
    private var speedMps: Double = 5

    var progressText: String {
        let lapText = totalLaps == 0 ? "\(currentLap)/∞ 圈" : "\(currentLap)/\(totalLaps) 圈"
        return "\(routeName)（\(currentPoint)/\(totalPoints)・\(lapText)）"
    }

    func start(name: String, points: [CLLocationCoordinate2D], params: ShibaRunParams,
               session: SpoofSession, pairing: PairingStore,
               resume: SavedRouteProgress? = nil) {
        guard points.count >= 1 else { return }
        stop()
        self.session = session
        self.pairing = pairing
        routeName = name
        mode = params.mode
        totalPoints = points.count
        currentPoint = resume?.pointIndex ?? 0
        currentLap = resume?.lap ?? 1
        currentForward = resume?.forward ?? true
        totalLaps = params.mode == .cruise ? params.laps : 1
        speedMps = max(0.14, params.speedKmh / 3.6)
        runPoints = points
        runParams = params
        skipPending = false
        isRunning = true
        isPaused = false
        statusText = "執行中"
        session.speedKmh = params.speedKmh
        estimatedFinish = estimateFinish(points: points, params: params)
        startLiveActivity()

        task = Task { [weak self] in
            guard let self else { return }
            let startIndex = resume?.pointIndex ?? 1
            switch params.mode {
            case .cruise:
                await self.runCruise(points: points, params: params,
                                     startIndex: startIndex,
                                     startLap: resume?.lap ?? 1,
                                     startForward: resume?.forward ?? true)
            case .flower: await self.runFlower(centers: points, params: params, startIndex: startIndex)
            case .fruit: await self.runFruit(points: points, params: params, startIndex: startIndex)
            case .pot: await self.runPot(points: points, params: params, startIndex: startIndex)
            }
            if !Task.isCancelled {
                self.statusText = "已完成，停留在最後座標"
                RouteProgressStore.clear(
                    fingerprint: RouteProgressStore.fingerprint(name: name, points: points))
                self.updateLiveActivity()
            }
            self.isRunning = false
            self.isPaused = false
            self.runPoints = []
            if !Task.isCancelled {
                await self.endLiveActivity()
            }
        }
    }

    func pause() {
        guard isRunning else { return }
        isPaused = true
        saveProgress()
        statusText = "已暫停"
        updateLiveActivity()
    }

    func resume() {
        guard isRunning else { return }
        isPaused = false
        statusText = "執行中"
        updateLiveActivity()
    }

    /// 暫停/停止自動保存進度（不同路線各自記憶，持久保存）。
    private func saveProgress() {
        guard !runPoints.isEmpty, currentPoint >= 1 else { return }
        let params = runParams
        RouteProgressStore.save(SavedRouteProgress(
            name: routeName,
            modeRaw: params.mode.rawValue,
            pointIndex: currentPoint,
            lap: currentLap,
            forward: currentForward,
            pointsCount: runPoints.count,
            fingerprint: RouteProgressStore.fingerprint(name: routeName, points: runPoints),
            savedAt: Date(),
            speedKmh: params.speedKmh,
            laps: params.laps,
            loopStyleRaw: params.loopStyle.rawValue,
            flowerRadius: params.flowerRadius,
            flowerStartWait: params.flowerStartWait,
            flowerEndWait: params.flowerEndWait,
            potFirstWait: params.potFirstWait,
            potWait: params.potWait,
            potRadius: params.potRadius))
    }

    /// 快轉：立即跳過目前正在前往／停留的點，前往下一個路徑點。
    /// 最後一個點按了依模式邏輯進下一圈或結束；暫停中按了跳點後維持暫停。
    func skipToNextPoint() {
        guard isRunning, !skipPending else { return }
        skipPending = true
        statusText = isPaused ? "已暫停（跳到下一個點位）" : "跳到下一個點位"
        refreshEstimatedFinish()
        updateLiveActivity()
    }

    /// 進到新點位時清除跳點請求並依剩餘點位重算預估完成時間。
    private func beginPoint() {
        skipPending = false
        statusText = isPaused ? "已暫停" : "執行中"
        refreshEstimatedFinish()
        updateLiveActivity()
    }

    private func refreshEstimatedFinish() {
        guard !runPoints.isEmpty else { return }
        let params = runParams
        let remainingPoints = max(0, totalPoints - currentPoint)
        var seconds: Double = 0
        switch params.mode {
        case .cruise:
            guard params.laps > 0 else { estimatedFinish = nil; return }
            var lapDistance: Double = 0
            if runPoints.count > 1 {
                for i in 1..<runPoints.count {
                    lapDistance += distanceMeters(runPoints[i - 1], runPoints[i])
                }
            }
            let lapSeconds = lapDistance / speedMps
            let fraction = totalPoints > 0 ? Double(remainingPoints) / Double(totalPoints) : 0
            seconds = lapSeconds * (fraction + Double(max(0, params.laps - currentLap)))
        case .flower:
            let circle = 2 * Double.pi * params.flowerRadius
            seconds = Double(remainingPoints)
                * (circle / speedMps + params.flowerStartWait + params.flowerEndWait)
        case .fruit:
            seconds = Double(remainingPoints) * (20 / speedMps + 1 + 3)
        case .pot:
            seconds = Double(remainingPoints) * params.potWait
        }
        estimatedFinish = Date().addingTimeInterval(seconds)
    }

    /// 停止執行，定位停留在目前座標（不還原真實位置）。
    func stop() {
        let wasRunning = isRunning
        if wasRunning { saveProgress() }
        task?.cancel()
        task = nil
        if wasRunning { statusText = "已停止，停留在目前座標" }
        isRunning = false
        isPaused = false
        skipPending = false
        runPoints = []
        if wasRunning {
            Task { await endLiveActivity() }
        }
    }

    // MARK: - Live Activity（動態島／鎖屏）

    private func activityState() -> RouteActivityAttributes.ContentState {
        RouteActivityAttributes.ContentState(
            modeTitle: mode.title,
            currentPoint: currentPoint,
            totalPoints: totalPoints,
            currentLap: currentLap,
            totalLaps: totalLaps,
            isPaused: isPaused,
            statusText: statusText,
            estimatedFinish: estimatedFinish)
    }

    private func startLiveActivity() {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            liveActivityNotice = "動態島／即時動態未開啟或不可用，路線照常運行（可到系統「設定 → ShiBaGPS → 即時動態」開啟）。"
            return
        }
        let attributes = RouteActivityAttributes(routeName: routeName)
        do {
            activity = try Activity.request(
                attributes: attributes,
                content: ActivityContent(state: activityState(), staleDate: nil),
                pushType: nil)
            liveActivityNotice = nil
        } catch {
            // 簽名／entitlement／擴充缺失時降級：只提示，不閃退、路線照常。
            activity = nil
            liveActivityNotice = "動態島不可用（可能簽名、entitlement 或擴充問題），路線照常運行，不受影響。"
        }
    }

    /// 隧道中斷時暫停等待有限次數自動重新握手；重試用盡則停止路線並提示手動處理。
    private func waitForConnection() async -> Bool {
        guard let session else { return true }
        var waited = false
        while session.isReconnecting, !Task.isCancelled, !skipPending {
            waited = true
            statusText = "隧道中斷，自動重新握手中…"
            updateLiveActivity()
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        if Task.isCancelled { return false }
        if skipPending { return true }
        if session.connectionDropped {
            stop()
            statusText = "隧道中斷且自動重試失敗，路線已停止。請檢查隧道後按「一鍵重新握手」，再重新執行路線。"
            return false
        }
        if waited, isRunning, !isPaused {
            statusText = "執行中"
            updateLiveActivity()
        }
        return true
    }

    private func updateLiveActivity() {
        guard let activity else { return }
        let content = ActivityContent(state: activityState(), staleDate: nil)
        Task { await activity.update(content) }
    }

    private func endLiveActivity() async {
        guard let activity else { return }
        self.activity = nil
        let content = ActivityContent(state: activityState(), staleDate: nil)
        await activity.end(content, dismissalPolicy: .after(Date().addingTimeInterval(60)))
    }

    /// 預計完成時間：依模式估算移動距離/速度＋停留時間（無限圈數回傳 nil）。
    private func estimateFinish(points: [CLLocationCoordinate2D], params: ShibaRunParams) -> Date? {
        let speed = max(0.14, params.speedKmh / 3.6)
        var seconds: Double = 0
        switch params.mode {
        case .cruise:
            guard params.laps > 0 else { return nil }
            var lapDistance: Double = 0
            for i in 1..<points.count {
                lapDistance += distanceMeters(points[i - 1], points[i])
            }
            var total = lapDistance * Double(params.laps)
            if params.laps > 1, params.loopStyle == .returnToStart,
               let first = points.first, let last = points.last {
                total += distanceMeters(last, first) * Double(params.laps - 1)
            }
            seconds = total / speed
        case .flower:
            let circle = 2 * Double.pi * params.flowerRadius
            seconds = Double(points.count)
                * (circle / speed + params.flowerStartWait + params.flowerEndWait)
        case .fruit:
            seconds = Double(points.count) * (20 / speed + 1 + 3)
        case .pot:
            guard !points.isEmpty else { return nil }
            seconds = params.potFirstWait + params.potWait * Double(points.count - 1)
        }
        return Date().addingTimeInterval(seconds)
    }

    // MARK: - 各模式

    private func runCruise(points: [CLLocationCoordinate2D], params: ShibaRunParams,
                           startIndex: Int = 1, startLap: Int = 1, startForward: Bool = true) async {
        var lap = startLap
        var forward = startForward
        var resumeOffset: Int? = startIndex > 1 || startLap > 1 || !startForward
            ? (startForward ? startIndex - 1 : points.count - startIndex) : nil
        while !Task.isCancelled {
            currentLap = lap
            currentForward = forward
            updateLiveActivity()
            let sequence = forward ? points : Array(points.reversed())
            let offset = resumeOffset ?? 0
            resumeOffset = nil
            for (index, point) in sequence.enumerated().dropFirst(offset) {
                if Task.isCancelled { return }
                currentPoint = forward ? index + 1 : points.count - index
                beginPoint()
                if index == offset {
                    teleport(point)
                } else {
                    await walk(to: point)
                }
            }
            if params.laps > 0, lap >= params.laps { return }
            lap += 1
            switch params.loopStyle {
            case .returnToStart:
                if let first = points.first { await walk(to: first) }
                forward = true
            case .pingPong:
                forward.toggle()
            }
        }
    }

    private func runFlower(centers: [CLLocationCoordinate2D], params: ShibaRunParams, startIndex: Int = 1) async {
        for (index, center) in centers.enumerated().dropFirst(max(0, startIndex - 1)) {
            if Task.isCancelled { return }
            currentPoint = index + 1
            beginPoint()
            // 12 點鐘方向為起點，逆時針繞完整一圈回到起點。
            let steps = 36
            var circle: [CLLocationCoordinate2D] = []
            for i in 0...steps {
                let angle = Double(i) / Double(steps) * 2 * .pi
                let east = -sin(angle) * params.flowerRadius
                let north = cos(angle) * params.flowerRadius
                circle.append(offsetCoordinate(center, eastMeters: east, northMeters: north))
            }
            teleport(circle[0])
            await wait(seconds: params.flowerStartWait)
            for point in circle.dropFirst() {
                if Task.isCancelled || skipPending { break }
                await walk(to: point)
            }
            await wait(seconds: params.flowerEndWait)
        }
    }

    private func runFruit(points: [CLLocationCoordinate2D], params: ShibaRunParams, startIndex: Int = 1) async {
        for (index, point) in points.enumerated().dropFirst(max(0, startIndex - 1)) {
            if Task.isCancelled { return }
            currentPoint = index + 1
            beginPoint()
            let west = offsetCoordinate(point, eastMeters: -10, northMeters: 0)
            let east = offsetCoordinate(point, eastMeters: 10, northMeters: 0)
            teleport(west)
            await wait(seconds: 1)
            await walk(to: east)
            await wait(seconds: 3)
        }
    }

    private func runPot(points: [CLLocationCoordinate2D], params: ShibaRunParams, startIndex: Int = 1) async {
        for (index, point) in points.enumerated().dropFirst(max(0, startIndex - 1)) {
            if Task.isCancelled { return }
            currentPoint = index + 1
            beginPoint()
            let stay = index == 0 ? params.potFirstWait : params.potWait
            if params.potRadius > 0 {
                // 互動範圍：瞬移到圓的 12 點鐘方向，停留期間以座標為中心繞圈。
                teleport(offsetCoordinate(point, eastMeters: 0, northMeters: params.potRadius))
                await circleWait(center: point, radius: params.potRadius, seconds: stay)
            } else {
                teleport(point)
                await wait(seconds: stay)
            }
        }
    }

    /// 掛盆互動範圍繞圈：逆時針平滑圓形，角速度依用戶速度（speedMps）。
    private func circleWait(center: CLLocationCoordinate2D, radius: Double, seconds: Double) async {
        guard let session, let pairing else {
            await wait(seconds: seconds)
            return
        }
        var elapsed: Double = 0
        var angle: Double = 0   // 0 = 12 點鐘方向
        while elapsed < seconds, !Task.isCancelled, !skipPending {
            await waitWhilePaused()
            if Task.isCancelled { return }
            if await !waitForConnection() { return }
            let slice = min(0.5, seconds - elapsed)
            try? await Task.sleep(nanoseconds: UInt64(slice * 1_000_000_000))
            elapsed += slice
            angle += (speedMps / max(1, radius)) * slice
            let east = -sin(angle) * radius
            let north = cos(angle) * radius
            session.applyCoordinate(
                offsetCoordinate(center, eastMeters: east, northMeters: north),
                pairing: pairing)
        }
    }

    // MARK: - 移動原語

    private func teleport(_ coordinate: CLLocationCoordinate2D) {
        guard let session, let pairing else { return }
        session.applyCoordinate(coordinate, pairing: pairing)
    }

    private func walk(to target: CLLocationCoordinate2D) async {
        guard let session, let pairing else { return }
        var current = session.simulated ?? target
        if session.simulated == nil {
            teleport(target)
            return
        }
        while !Task.isCancelled, !skipPending {
            await waitWhilePaused()
            if Task.isCancelled || skipPending { return }
            if await !waitForConnection() { return }
            if skipPending { return }
            let remaining = distanceMeters(current, target)
            if remaining < 0.5 {
                session.applyCoordinate(target, pairing: pairing)
                return
            }
            let step = min(remaining, speedMps * 0.5)
            let fraction = step / remaining
            current = CLLocationCoordinate2D(
                latitude: current.latitude + (target.latitude - current.latitude) * fraction,
                longitude: current.longitude + (target.longitude - current.longitude) * fraction
            )
            session.applyCoordinate(current, pairing: pairing)
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
    }

    private func wait(seconds: Double) async {
        var remaining = seconds
        while remaining > 0, !Task.isCancelled, !skipPending {
            await waitWhilePaused()
            if await !waitForConnection() { return }
            let slice = min(0.25, remaining)
            try? await Task.sleep(nanoseconds: UInt64(slice * 1_000_000_000))
            remaining -= slice
        }
    }

    private func waitWhilePaused() async {
        while isPaused, !Task.isCancelled, !skipPending {
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
    }
}
