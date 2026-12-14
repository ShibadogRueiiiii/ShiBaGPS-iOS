import CoreLocation
import Foundation

/// 離線座標 → 時區/地區判斷（移植安卓 TzLookup 1.13.0），執行路線前提醒用戶
/// 路線地區與台灣時區不同。簡化經緯度邊界框，邊界附近標籤可能近似；
/// 未知地區以經度估算 UTC 偏移。不依賴網路。
enum TzLookup {
    struct Info {
        var label: String
        var timeZone: TimeZone
        var isTaiwan: Bool { timeZone.identifier == "Asia/Taipei" }

        /// 當地目前時間 HH:mm
        var localTimeText: String {
            let formatter = DateFormatter()
            formatter.dateFormat = "HH:mm"
            formatter.timeZone = timeZone
            return formatter.string(from: Date())
        }
    }

    private struct Box {
        var label: String
        var zoneId: String
        var latMin: Double
        var latMax: Double
        var lngMin: Double
        var lngMax: Double
    }

    private static let boxes: [Box] = [
        Box(label: "台灣", zoneId: "Asia/Taipei", latMin: 21.8, latMax: 25.4, lngMin: 119.3, lngMax: 122.1),
        Box(label: "香港", zoneId: "Asia/Hong_Kong", latMin: 22.1, latMax: 22.6, lngMin: 113.8, lngMax: 114.5),
        Box(label: "韓國", zoneId: "Asia/Seoul", latMin: 33.0, latMax: 39.7, lngMin: 124.5, lngMax: 130.6),
        Box(label: "日本", zoneId: "Asia/Tokyo", latMin: 30.0, latMax: 45.6, lngMin: 128.9, lngMax: 146.5),
        Box(label: "菲律賓", zoneId: "Asia/Manila", latMin: 4.5, latMax: 21.5, lngMin: 116.0, lngMax: 127.0),
        Box(label: "越南", zoneId: "Asia/Ho_Chi_Minh", latMin: 8.0, latMax: 24.0, lngMin: 102.0, lngMax: 110.0),
        Box(label: "泰國", zoneId: "Asia/Bangkok", latMin: 5.5, latMax: 20.5, lngMin: 97.5, lngMax: 105.7),
        Box(label: "馬來西亞", zoneId: "Asia/Kuala_Lumpur", latMin: 0.8, latMax: 7.5, lngMin: 99.5, lngMax: 104.5),
        Box(label: "印尼", zoneId: "Asia/Jakarta", latMin: -11.0, latMax: 6.0, lngMin: 95.0, lngMax: 141.0),
        Box(label: "印度", zoneId: "Asia/Kolkata", latMin: 6.0, latMax: 37.0, lngMin: 68.0, lngMax: 97.5),
        Box(label: "阿聯酋", zoneId: "Asia/Dubai", latMin: 22.0, latMax: 26.5, lngMin: 51.0, lngMax: 56.5),
        Box(label: "中國", zoneId: "Asia/Shanghai", latMin: 18.0, latMax: 54.0, lngMin: 73.0, lngMax: 135.0),
        Box(label: "紐西蘭", zoneId: "Pacific/Auckland", latMin: -47.5, latMax: -33.9, lngMin: 166.0, lngMax: 178.6),
        Box(label: "澳洲（西澳）", zoneId: "Australia/Perth", latMin: -35.2, latMax: -13.5, lngMin: 112.0, lngMax: 129.0),
        Box(label: "澳洲（中部）", zoneId: "Australia/Adelaide", latMin: -39.0, latMax: -10.4, lngMin: 129.0, lngMax: 141.0),
        Box(label: "澳洲（東岸）", zoneId: "Australia/Sydney", latMin: -39.2, latMax: -10.4, lngMin: 141.0, lngMax: 154.0),
        Box(label: "英國", zoneId: "Europe/London", latMin: 49.8, latMax: 60.9, lngMin: -8.7, lngMax: 1.8),
        Box(label: "西班牙", zoneId: "Europe/Madrid", latMin: 35.9, latMax: 44.0, lngMin: -9.6, lngMax: 3.4),
        Box(label: "義大利", zoneId: "Europe/Rome", latMin: 35.5, latMax: 47.2, lngMin: 6.6, lngMax: 18.6),
        Box(label: "希臘", zoneId: "Europe/Athens", latMin: 34.8, latMax: 41.8, lngMin: 19.3, lngMax: 28.3),
        Box(label: "土耳其", zoneId: "Europe/Istanbul", latMin: 35.8, latMax: 42.2, lngMin: 25.6, lngMax: 45.0),
        Box(label: "法國", zoneId: "Europe/Paris", latMin: 41.0, latMax: 51.2, lngMin: -5.2, lngMax: 8.3),
        Box(label: "德國／中歐", zoneId: "Europe/Berlin", latMin: 45.8, latMax: 55.1, lngMin: 5.8, lngMax: 15.1),
        Box(label: "北歐", zoneId: "Europe/Stockholm", latMin: 54.5, latMax: 71.0, lngMin: 4.5, lngMax: 31.5),
        Box(label: "東歐", zoneId: "Europe/Warsaw", latMin: 44.0, latMax: 60.0, lngMin: 15.0, lngMax: 28.0),
        Box(label: "俄羅斯", zoneId: "Europe/Moscow", latMin: 41.0, latMax: 70.0, lngMin: 28.0, lngMax: 60.0),
        Box(label: "歐洲", zoneId: "Europe/Paris", latMin: 35.0, latMax: 71.0, lngMin: -10.0, lngMax: 40.0),
        Box(label: "埃及", zoneId: "Africa/Cairo", latMin: 22.0, latMax: 31.7, lngMin: 24.7, lngMax: 36.9),
        Box(label: "南非", zoneId: "Africa/Johannesburg", latMin: -35.0, latMax: -22.0, lngMin: 16.0, lngMax: 33.0),
        Box(label: "美國（夏威夷）", zoneId: "Pacific/Honolulu", latMin: 18.8, latMax: 22.3, lngMin: -161.0, lngMax: -154.7),
        Box(label: "美國（阿拉斯加）", zoneId: "America/Anchorage", latMin: 51.0, latMax: 71.5, lngMin: -170.0, lngMax: -129.0),
        Box(label: "加拿大（西岸）", zoneId: "America/Vancouver", latMin: 49.0, latMax: 60.0, lngMin: -141.0, lngMax: -117.0),
        Box(label: "加拿大（中部）", zoneId: "America/Winnipeg", latMin: 49.0, latMax: 60.0, lngMin: -117.0, lngMax: -89.0),
        Box(label: "加拿大（東岸）", zoneId: "America/Toronto", latMin: 41.7, latMax: 52.0, lngMin: -89.0, lngMax: -64.0),
        Box(label: "美國西岸", zoneId: "America/Los_Angeles", latMin: 32.5, latMax: 49.0, lngMin: -125.0, lngMax: -116.9),
        Box(label: "美國山區", zoneId: "America/Denver", latMin: 31.0, latMax: 49.0, lngMin: -116.9, lngMax: -104.0),
        Box(label: "美國中部", zoneId: "America/Chicago", latMin: 25.8, latMax: 49.0, lngMin: -104.0, lngMax: -87.0),
        Box(label: "美國東岸", zoneId: "America/New_York", latMin: 24.4, latMax: 47.5, lngMin: -87.0, lngMax: -66.9),
        Box(label: "墨西哥", zoneId: "America/Mexico_City", latMin: 14.0, latMax: 32.7, lngMin: -118.0, lngMax: -86.7),
        Box(label: "巴西", zoneId: "America/Sao_Paulo", latMin: -34.0, latMax: 5.3, lngMin: -74.0, lngMax: -34.8),
        Box(label: "智利", zoneId: "America/Santiago", latMin: -56.0, latMax: -17.0, lngMin: -76.0, lngMax: -69.0),
        Box(label: "阿根廷", zoneId: "America/Argentina/Buenos_Aires", latMin: -55.0, latMax: -21.7, lngMin: -73.6, lngMax: -53.6),
    ]

    static func lookup(_ coordinate: CLLocationCoordinate2D) -> Info {
        let lat = coordinate.latitude
        let lng = coordinate.longitude
        if let box = boxes.first(where: {
            lat >= $0.latMin && lat <= $0.latMax && lng >= $0.lngMin && lng <= $0.lngMax
        }), let zone = TimeZone(identifier: box.zoneId) {
            return Info(label: box.label, timeZone: zone)
        }
        let hours = min(14, max(-12, Int((lng / 15.0).rounded())))
        let sign = hours >= 0 ? "+" : "-"
        let zone = TimeZone(secondsFromGMT: hours * 3600) ?? TimeZone(identifier: "Asia/Taipei")!
        return Info(label: "該地區（UTC\(sign)\(abs(hours))）", timeZone: zone)
    }
}
