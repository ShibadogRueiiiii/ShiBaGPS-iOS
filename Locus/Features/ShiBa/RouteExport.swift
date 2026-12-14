import CoreLocation
import Foundation

/// 路徑庫分享匯出（比照安卓 1.20.x）：9 個虛擬定位程式的「收果版」路徑檔。
/// 格式對照：
///  - Easy GPS Mock：GPX rte/rtept
///  - JoyStick / iAnyGo / PoGoskill：GPX trk/trkpt
///  - 藍色地圖：GPX trk/trkpt，每點含 <ele>10.0</ele>
///  - Flashman / 魅影 / FakeGPS：GPX wpt，點名 P1..Pn
///  - Lockito：Lockito v2 GPX trk/trkpt，含 lockito:accuracy / lockito:altitude
/// 收果點位：原始座標依序連線，最後加幾何中心終點（單點不加、重心同末點不重複）。
enum RouteExport {
    enum Version: String, CaseIterable, Identifiable {
        case easyGpsMock = "easy_gps_mock"
        case joystick
        case flashman
        case ianygo
        case blueMap = "blue_map"
        case pogoskill
        case meiying
        case fakeGps = "fake_gps"
        case lockito

        var id: String { rawValue }
        var displayName: String {
            switch self {
            case .easyGpsMock: return "Easy GPS Mock"
            case .joystick: return "JoyStick"
            case .flashman: return "Flashman"
            case .ianygo: return "iAnyGo"
            case .blueMap: return "藍色地圖"
            case .pogoskill: return "PoGoskill"
            case .meiying: return "魅影"
            case .fakeGps: return "FakeGPS"
            case .lockito: return "Lockito"
            }
        }
        var fileTag: String {
            switch self {
            case .easyGpsMock: return "EasyGPSMock"
            case .joystick: return "JoyStick"
            case .flashman: return "Flashman"
            case .ianygo: return "iAnyGo"
            case .blueMap: return "藍色地圖"
            case .pogoskill: return "PoGoskill"
            case .meiying: return "魅影"
            case .fakeGps: return "FakeGPS"
            case .lockito: return "Lockito"
            }
        }
        var formatLabel: String {
            switch self {
            case .easyGpsMock: return "GPX"
            case .joystick, .ianygo, .pogoskill: return "TRKPT"
            case .flashman, .meiying, .fakeGps: return "WPT"
            case .blueMap: return "TRKPT+ELE"
            case .lockito: return "Lockito v2"
            }
        }
    }

    struct ExportFile {
        var fileName: String
        var content: String
        var data: Data { Data(content.utf8) }
    }

    static func centroid(_ points: [CLLocationCoordinate2D]) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(
            latitude: points.map(\.latitude).reduce(0, +) / Double(points.count),
            longitude: points.map(\.longitude).reduce(0, +) / Double(points.count))
    }

    static func harvestPoints(_ points: [CLLocationCoordinate2D]) -> [CLLocationCoordinate2D] {
        guard points.count >= 2, let last = points.last else { return points }
        let c = centroid(points)
        if abs(c.latitude - last.latitude) < 1e-9, abs(c.longitude - last.longitude) < 1e-9 {
            return points
        }
        return points + [c]
    }

    static func sanitizeFileName(_ name: String) -> String {
        let illegal = CharacterSet(charactersIn: "\\/:*?\"<>|")
            .union(.controlCharacters)
        var cleaned = name.unicodeScalars.map { illegal.contains($0) ? "_" : String($0) }.joined()
        cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        while cleaned.hasPrefix(".") || cleaned.hasSuffix(".") {
            cleaned = cleaned.trimmingCharacters(in: CharacterSet(charactersIn: "."))
                .trimmingCharacters(in: .whitespaces)
        }
        if cleaned.count > 60 { cleaned = String(cleaned.prefix(60)).trimmingCharacters(in: .whitespaces) }
        return cleaned.isEmpty ? "路線" : cleaned
    }

    static func fileName(routeName: String, version: Version) -> String {
        "\(sanitizeFileName(routeName))_\(version.fileTag)_收果版.gpx"
    }

    static func zipFileName(routeName: String) -> String {
        "\(sanitizeFileName(routeName))_全部版本_收果版.zip"
    }

    static func selectedZipFileName(routeName: String) -> String {
        "\(sanitizeFileName(routeName))_已選版本_收果版.zip"
    }

    static func exportFiles(routeName: String, points: [CLLocationCoordinate2D],
                            versions: [Version]) -> [ExportFile] {
        versions.map { ExportFile(fileName: fileName(routeName: routeName, version: $0),
                                 content: buildGpx(routeName: routeName, points: points, version: $0)) }
    }

    private static func f(_ v: Double) -> String { String(format: "%.7f", v) }

    private static func esc(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    static func buildGpx(routeName: String, points: [CLLocationCoordinate2D], version: Version) -> String {
        let pts = harvestPoints(points)
        let name = esc("\(sanitizeFileName(routeName))_\(version.fileTag)_收果版")
        var sb = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
        switch version {
        case .easyGpsMock:
            sb += "<gpx version=\"1.1\" creator=\"ShiBaGPS\" xmlns=\"http://www.topografix.com/GPX/1/1\">\n"
            sb += "  <rte>\n    <name>\(name)</name>\n"
            for (i, p) in pts.enumerated() {
                sb += "    <rtept lat=\"\(f(p.latitude))\" lon=\"\(f(p.longitude))\"><name>P\(i + 1)</name></rtept>\n"
            }
            sb += "  </rte>\n</gpx>\n"
        case .flashman, .meiying, .fakeGps:
            sb += "<gpx version=\"1.1\" creator=\"ShiBaGPS\" xmlns=\"http://www.topografix.com/GPX/1/1\">\n"
            sb += "  <metadata><name>\(name)</name></metadata>\n"
            for (i, p) in pts.enumerated() {
                sb += "  <wpt lat=\"\(f(p.latitude))\" lon=\"\(f(p.longitude))\"><name>P\(i + 1)</name></wpt>\n"
            }
            sb += "</gpx>\n"
        case .lockito:
            sb += "<gpx version=\"1.1\" creator=\"ShiBaGPS\" xmlns=\"http://www.topografix.com/GPX/1/1\" xmlns:lockito=\"http://lockito-app.com/gpx/1/0\">\n"
            sb += "  <trk>\n    <name>\(name)</name>\n    <trkseg>\n"
            for p in pts {
                sb += "      <trkpt lat=\"\(f(p.latitude))\" lon=\"\(f(p.longitude))\"><extensions><lockito:accuracy>5.0</lockito:accuracy><lockito:altitude>10.0</lockito:altitude></extensions></trkpt>\n"
            }
            sb += "    </trkseg>\n  </trk>\n</gpx>\n"
        default:
            sb += "<gpx version=\"1.1\" creator=\"ShiBaGPS\" xmlns=\"http://www.topografix.com/GPX/1/1\">\n"
            sb += "  <trk>\n    <name>\(name)</name>\n    <trkseg>\n"
            for p in pts {
                if version == .blueMap {
                    sb += "      <trkpt lat=\"\(f(p.latitude))\" lon=\"\(f(p.longitude))\"><ele>10.0</ele></trkpt>\n"
                } else {
                    sb += "      <trkpt lat=\"\(f(p.latitude))\" lon=\"\(f(p.longitude))\"></trkpt>\n"
                }
            }
            sb += "    </trkseg>\n  </trk>\n</gpx>\n"
        }
        return sb
    }
}

/// 最小 ZIP 寫入（stored 無壓縮、UTF-8 檔名），GPX 文字檔夠用，免第三方函式庫。
enum ZipWriter {
    static func zipData(files: [(name: String, data: Data)]) -> Data {
        var out = Data()
        var central = Data()
        for file in files {
            let nameData = Data(file.name.utf8)
            let crc = crc32(file.data)
            let offset = UInt32(out.count)
            // Local file header
            out.appendLE(UInt32(0x04034b50))
            out.appendLE(UInt16(20))          // version needed
            out.appendLE(UInt16(0x0800))      // UTF-8 filename flag
            out.appendLE(UInt16(0))           // stored
            out.appendLE(UInt16(0))           // mod time
            out.appendLE(UInt16(0x21))        // mod date 1980-01-01
            out.appendLE(crc)
            out.appendLE(UInt32(file.data.count))
            out.appendLE(UInt32(file.data.count))
            out.appendLE(UInt16(nameData.count))
            out.appendLE(UInt16(0))           // extra len
            out.append(nameData)
            out.append(file.data)
            // Central directory entry
            central.appendLE(UInt32(0x02014b50))
            central.appendLE(UInt16(20))
            central.appendLE(UInt16(20))
            central.appendLE(UInt16(0x0800))
            central.appendLE(UInt16(0))
            central.appendLE(UInt16(0))
            central.appendLE(UInt16(0x21))
            central.appendLE(crc)
            central.appendLE(UInt32(file.data.count))
            central.appendLE(UInt32(file.data.count))
            central.appendLE(UInt16(nameData.count))
            central.appendLE(UInt16(0))        // extra
            central.appendLE(UInt16(0))        // comment
            central.appendLE(UInt16(0))        // disk
            central.appendLE(UInt16(0))        // internal attrs
            central.appendLE(UInt32(0))        // external attrs
            central.appendLE(offset)
            central.append(nameData)
        }
        let centralOffset = UInt32(out.count)
        out.append(central)
        out.appendLE(UInt32(0x06054b50))
        out.appendLE(UInt16(0))
        out.appendLE(UInt16(0))
        out.appendLE(UInt16(files.count))
        out.appendLE(UInt16(files.count))
        out.appendLE(UInt32(central.count))
        out.appendLE(centralOffset)
        out.appendLE(UInt16(0))
        return out
    }

    private static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 {
                crc = (crc >> 1) ^ (0xEDB8_8320 & (0 &- (crc & 1)))
            }
        }
        return crc ^ 0xFFFF_FFFF
    }
}

private extension Data {
    mutating func appendLE(_ value: UInt16) {
        append(UInt8(value & 0xFF))
        append(UInt8((value >> 8) & 0xFF))
    }
    mutating func appendLE(_ value: UInt32) {
        append(UInt8(value & 0xFF))
        append(UInt8((value >> 8) & 0xFF))
        append(UInt8((value >> 16) & 0xFF))
        append(UInt8((value >> 24) & 0xFF))
    }
}
