import ActivityKit
import Foundation

/// 路線 Live Activity 共用屬性（主 App 與 Widget Extension 共用此檔）。
struct RouteActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var modeTitle: String
        var currentPoint: Int
        var totalPoints: Int
        var currentLap: Int
        var totalLaps: Int          // 0 = 無限
        var isPaused: Bool
        var statusText: String
        var estimatedFinish: Date?  // 預計完成時間（無限圈數為 nil）

        var lapText: String {
            totalLaps == 0 ? "\(currentLap)/∞ 圈" : "\(currentLap)/\(totalLaps) 圈"
        }
        var progressFraction: Double {
            guard totalPoints > 0 else { return 0 }
            return min(1, Double(currentPoint) / Double(totalPoints))
        }
    }

    var routeName: String
}
