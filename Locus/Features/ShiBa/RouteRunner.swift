import CoreLocation
import Foundation

enum ShibaRunMode: String, CaseIterable, Identifiable {
    case cruise, flower, fruit, pot
    var id: String { rawValue }
    var title: String {
        switch self {
        case .cruise: return "巡航"
        case .flower: return "繞圈種花"
        case .fruit: return "採果"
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
}

/// 路線執行引擎：巡航／繞圈種花／採果／掛盆，支援暫停、繼續、停止與進度顯示。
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

    private var task: Task<Void, Never>?
    private weak var session: SpoofSession?
    private var pairing: PairingStore?
    private var speedMps: Double = 5

    var progressText: String {
        let lapText = totalLaps == 0 ? "\(currentLap)/∞ 圈" : "\(currentLap)/\(totalLaps) 圈"
        return "\(routeName)（\(currentPoint)/\(totalPoints)・\(lapText)）"
    }

    func start(name: String, points: [CLLocationCoordinate2D], params: ShibaRunParams,
               session: SpoofSession, pairing: PairingStore) {
        guard points.count >= 1 else { return }
        stop()
        self.session = session
        self.pairing = pairing
        routeName = name
        mode = params.mode
        totalPoints = points.count
        currentPoint = 0
        currentLap = 1
        totalLaps = params.mode == .cruise ? params.laps : 1
        speedMps = max(0.14, params.speedKmh / 3.6)
        isRunning = true
        isPaused = false
        statusText = "執行中"
        session.speedKmh = params.speedKmh

        task = Task { [weak self] in
            guard let self else { return }
            switch params.mode {
            case .cruise: await self.runCruise(points: points, params: params)
            case .flower: await self.runFlower(centers: points, params: params)
            case .fruit: await self.runFruit(points: points, params: params)
            case .pot: await self.runPot(points: points, params: params)
            }
            if !Task.isCancelled {
                self.statusText = "已完成，停留在最後座標"
            }
            self.isRunning = false
            self.isPaused = false
        }
    }

    func pause() {
        guard isRunning else { return }
        isPaused = true
        statusText = "已暫停"
    }

    func resume() {
        guard isRunning else { return }
        isPaused = false
        statusText = "執行中"
    }

    /// 停止執行，定位停留在目前座標（不還原真實位置）。
    func stop() {
        task?.cancel()
        task = nil
        if isRunning { statusText = "已停止，停留在目前座標" }
        isRunning = false
        isPaused = false
    }

    // MARK: - 各模式

    private func runCruise(points: [CLLocationCoordinate2D], params: ShibaRunParams) async {
        var lap = 1
        var forward = true
        while !Task.isCancelled {
            currentLap = lap
            let sequence = forward ? points : Array(points.reversed())
            for (index, point) in sequence.enumerated() {
                if Task.isCancelled { return }
                currentPoint = forward ? index + 1 : points.count - index
                if index == 0 {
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

    private func runFlower(centers: [CLLocationCoordinate2D], params: ShibaRunParams) async {
        for (index, center) in centers.enumerated() {
            if Task.isCancelled { return }
            currentPoint = index + 1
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
                if Task.isCancelled { return }
                await walk(to: point)
            }
            await wait(seconds: params.flowerEndWait)
        }
    }

    private func runFruit(points: [CLLocationCoordinate2D], params: ShibaRunParams) async {
        for (index, point) in points.enumerated() {
            if Task.isCancelled { return }
            currentPoint = index + 1
            let west = offsetCoordinate(point, eastMeters: -10, northMeters: 0)
            let east = offsetCoordinate(point, eastMeters: 10, northMeters: 0)
            teleport(west)
            await wait(seconds: 1)
            await walk(to: east)
            await wait(seconds: 3)
        }
    }

    private func runPot(points: [CLLocationCoordinate2D], params: ShibaRunParams) async {
        for (index, point) in points.enumerated() {
            if Task.isCancelled { return }
            currentPoint = index + 1
            teleport(point)
            await wait(seconds: index == 0 ? params.potFirstWait : params.potWait)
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
        while !Task.isCancelled {
            await waitWhilePaused()
            if Task.isCancelled { return }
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
        while remaining > 0, !Task.isCancelled {
            await waitWhilePaused()
            let slice = min(0.25, remaining)
            try? await Task.sleep(nanoseconds: UInt64(slice * 1_000_000_000))
            remaining -= slice
        }
    }

    private func waitWhilePaused() async {
        while isPaused, !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
    }
}
