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

/// 步數寫入 Live Activity（動態島／鎖屏顯示已寫入／剩餘步數）。
struct StepsActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var written: Int
        var target: Int        // 0 = 無目標
        var remaining: Int {
            target > 0 ? max(0, target - written) : 0
        }
        var progressFraction: Double {
            guard target > 0 else { return 0 }
            return min(1, Double(written) / Double(target))
        }
    }

    var title: String
}
