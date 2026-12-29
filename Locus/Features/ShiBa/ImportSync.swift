import Compression
import CoreLocation
import Foundation
import UIKit

/// 最小 ZIP 讀取（stored + deflate），供 AutoFarm 備份 ZIP 與 docx 純點匯入。
enum MiniZip {
    struct Entry {
        var name: String
        var data: Data
    }

    static func entries(from data: Data) -> [Entry] {
        var result: [Entry] = []
        var offset = 0
        let bytes = [UInt8](data)
        func u16(_ i: Int) -> Int { Int(bytes[i]) | Int(bytes[i + 1]) << 8 }
        func u32(_ i: Int) -> Int {
            Int(bytes[i]) | Int(bytes[i + 1]) << 8 | Int(bytes[i + 2]) << 16 | Int(bytes[i + 3]) << 24
        }
        while offset + 30 <= bytes.count, result.count < 5000 {
            guard u32(offset) == 0x04034b50 else { break }
            let method = u16(offset + 8)
            let compressedSize = u32(offset + 18)
            let uncompressedSize = u32(offset + 22)
            let nameLength = u16(offset + 26)
            let extraLength = u16(offset + 28)
            let nameStart = offset + 30
            guard nameStart + nameLength + extraLength <= bytes.count else { break }
            let name = String(decoding: bytes[nameStart..<(nameStart + nameLength)], as: UTF8.self)
            let dataStart = nameStart + nameLength + extraLength
            guard dataStart + compressedSize <= bytes.count else { break }
            let payload = Data(bytes[dataStart..<(dataStart + compressedSize)])
            var content: Data?
            if method == 0 {
                content = payload
            } else if method == 8, uncompressedSize > 0 {
                content = inflate(payload, expectedSize: uncompressedSize)
            }
            if let content, !name.hasSuffix("/") {
                result.append(Entry(name: name, data: content))
            }
            offset = dataStart + compressedSize
        }
        return result
    }

    private static func inflate(_ data: Data, expectedSize: Int) -> Data? {
        var output = Data(count: expectedSize)
        let written: Int = output.withUnsafeMutableBytes { outBuffer in
            data.withUnsafeBytes { inBuffer in
                guard let outBase = outBuffer.baseAddress?.assumingMemoryBound(to: UInt8.self),
                      let inBase = inBuffer.baseAddress?.assumingMemoryBound(to: UInt8.self)
                else { return 0 }
                return compression_decode_buffer(
                    outBase, expectedSize, inBase, data.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written == expectedSize else { return nil }
        return output
    }
}

struct ImportBundle {
    var routes: [ShibaRoute] = []
    var footprints: [ShibaFootprint] = []
    var summary: String = ""
}

/// 易移 / AutoFarm / .route.json / GPX 文字匯入解析（規則比照安卓）。
enum ExternalImport {
    static func valid(_ lat: Double, _ lon: Double) -> Bool {
        (-90...90).contains(lat) && (-180...180).contains(lon) && !lat.isNaN && !lon.isNaN
    }

    static func parseGPXText(_ text: String) -> [CLLocationCoordinate2D] {
        var coords: [CLLocationCoordinate2D] = []
        for pattern in [#"lat="([^"]+)"[^>]*lon="([^"]+)""#, #"lon="([^"]+)"[^>]*lat="([^"]+)""#] {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            regex.enumerateMatches(in: text, range: range) { match, _, _ in
                guard let match,
                      let r1 = Range(match.range(at: 1), in: text),
                      let r2 = Range(match.range(at: 2), in: text),
                      let a = Double(text[r1]), let b = Double(text[r2]) else { return }
                let lat = pattern.hasPrefix("lat") ? a : b
                let lon = pattern.hasPrefix("lat") ? b : a
                if valid(lat, lon) {
                    coords.append(CLLocationCoordinate2D(latitude: lat, longitude: lon))
                }
            }
            if !coords.isEmpty { break }
        }
        return coords
    }

    /// AutoFarm .route.json：[{"first":緯度,"second":經度},…]
    static func parseRouteJSON(_ data: Data, name: String) -> ShibaRoute? {
        guard let array = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              let first = array.first, first["first"] != nil, first["second"] != nil
        else { return nil }
        var points: [ShibaCoord] = []
        for item in array {
            guard let lat = (item["first"] as? NSNumber)?.doubleValue,
                  let lon = (item["second"] as? NSNumber)?.doubleValue,
                  valid(lat, lon) else { continue }
            points.append(ShibaCoord(latitude: lat, longitude: lon))
        }
        guard points.count >= 2 else { return nil }
        return ShibaRoute(name: name, points: points)
    }

    /// 易移備份 JSON：bookmarks ROUTE→路線（category 變標籤）、其餘→腳印。
    static func parseEasyJSON(_ data: Data) -> ImportBundle? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              root["version"] != nil,
              let bookmarks = root["bookmarks"] as? [[String: Any]],
              let categories = root["categories"] as? [[String: Any]]
        else { return nil }
        var categoryNames: [String: String] = [:]
        for category in categories {
            if let id = category["id"], let name = category["name"] as? String {
                categoryNames["\(id)"] = name
            }
        }
        var bundle = ImportBundle()
        for bookmark in bookmarks {
            let name = (bookmark["name"] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
            var category = (bookmark["category"] as? String) ?? ""
            if category.isEmpty, let cid = bookmark["categoryId"] {
                category = categoryNames["\(cid)"] ?? ""
            }
            let tags = category.isEmpty ? [] : [category]
            let type = ((bookmark["type"] as? String) ?? "").uppercased()
            var points: [ShibaCoord] = []
            for waypoint in (bookmark["waypoints"] as? [[String: Any]]) ?? [] {
                if let lat = (waypoint["lat"] as? NSNumber)?.doubleValue,
                   let lon = (waypoint["lng"] as? NSNumber)?.doubleValue,
                   valid(lat, lon) {
                    points.append(ShibaCoord(latitude: lat, longitude: lon))
                }
            }
            if type == "ROUTE", points.count >= 2 {
                var route = ShibaRoute(name: name.isEmpty ? "未命名路線" : name, points: points)
                route.tags = tags
                route.pinned = (bookmark["isStarred"] as? Bool) ?? false
                bundle.routes.append(route)
            } else {
                var coord: CLLocationCoordinate2D?
                if let lat = (bookmark["lat"] as? NSNumber)?.doubleValue,
                   let lon = (bookmark["lng"] as? NSNumber)?.doubleValue, valid(lat, lon) {
                    coord = CLLocationCoordinate2D(latitude: lat, longitude: lon)
                } else if let first = points.first {
                    coord = first.coordinate
                }
                if let coord {
                    bundle.footprints.append(ShibaFootprint(
                        name: name.isEmpty ? "未命名腳印" : name,
                        latitude: coord.latitude, longitude: coord.longitude, tags: tags))
                }
            }
        }
        for waypoint in (root["waypoints"] as? [[String: Any]]) ?? [] {
            guard let lat = (waypoint["lat"] as? NSNumber)?.doubleValue,
                  let lon = (waypoint["lng"] as? NSNumber)?.doubleValue, valid(lat, lon)
            else { continue }
            let name = (waypoint["label"] as? String) ?? (waypoint["name"] as? String) ?? "未命名腳印"
            bundle.footprints.append(ShibaFootprint(name: name, latitude: lat, longitude: lon))
        }
        return bundle
    }

    /// AutoFarm 備份 ZIP：GPX/.route.json 路線（同名 GPX 優先）、bookmarks_backup.json 腳印，
    /// 其餘含帳號欄位的設定檔一律忽略不讀。
    static func parseAutoFarmZip(_ data: Data) -> ImportBundle? {
        let entries = MiniZip.entries(from: data)
        guard !entries.isEmpty else { return nil }
        var bundle = ImportBundle()
        var seenNames: Set<String> = []
        // GPX 先收，同名 .route.json 跳過。
        for entry in entries where entry.name.lowercased().hasSuffix(".gpx") {
            let base = (entry.name as NSString).lastPathComponent
            let name = (base as NSString).deletingPathExtension
            guard !seenNames.contains(name) else { continue }
            let coords = parseGPXText(String(decoding: entry.data, as: UTF8.self))
            guard coords.count >= 2 else { continue }
            seenNames.insert(name)
            bundle.routes.append(ShibaRoute(name: name, points: coords.map { ShibaCoord($0) }))
        }
        for entry in entries where entry.name.lowercased().hasSuffix(".route.json") {
            let base = (entry.name as NSString).lastPathComponent
            let name = base.replacingOccurrences(of: ".route.json", with: "")
            guard !seenNames.contains(name),
                  let route = parseRouteJSON(entry.data, name: name) else { continue }
            seenNames.insert(name)
            bundle.routes.append(route)
        }
        for entry in entries where (entry.name as NSString).lastPathComponent == "bookmarks_backup.json" {
            guard let dict = try? JSONSerialization.jsonObject(with: entry.data) as? [String: Any]
            else { continue }
            for (name, value) in dict {
                guard let text = value as? String,
                      let coord = CoordinateParser.parseOne(text) else { continue }
                bundle.footprints.append(ShibaFootprint(
                    name: name.isEmpty ? "未命名腳印" : name,
                    latitude: coord.latitude, longitude: coord.longitude))
            }
        }
        guard !bundle.routes.isEmpty || !bundle.footprints.isEmpty else { return nil }
        return bundle
    }

    /// 依內容分派：ZIP→AutoFarm、易移 JSON、.route.json、其餘 GPX。
    static func parse(data: Data, fileName: String) -> ImportBundle? {
        if data.count >= 4, data[0] == 0x50, data[1] == 0x4B, data[2] == 0x03, data[3] == 0x04 {
            return parseAutoFarmZip(data)
        }
        let base = (fileName as NSString).lastPathComponent
        if let easy = parseEasyJSON(data) { return easy }
        let routeName = base
            .replacingOccurrences(of: ".route.json", with: "")
            .replacingOccurrences(of: ".json", with: "")
            .replacingOccurrences(of: ".gpx", with: "")
        if let route = parseRouteJSON(data, name: routeName) {
            return ImportBundle(routes: [route])
        }
        let coords = parseGPXText(String(decoding: data, as: UTF8.self))
        guard !coords.isEmpty else { return nil }
        return ImportBundle(routes: [
            ShibaRoute(name: (base as NSString).deletingPathExtension,
                       points: coords.map { ShibaCoord($0) })
        ])
    }
}

/// 雲端自動匯入（刷盆 GPX／純點座標），比照安卓：無新不提醒、已匯入不重匯。
@MainActor
enum CloudImport {
    static let potFolderID = "1NCXDOsYn6Q0g57l2irvQ75RtSfLzys5h"
    static let pointFolderID = "1tvPSb20KknBD5__jeVMoZQ063loKhn1Q"
    private static var checkedThisLaunch = false

    private struct DriveFile { var id: String; var name: String }

    private static func listFolder(_ folderID: String) async -> [DriveFile] {
        guard let url = URL(string: "https://drive.google.com/embeddedfolderview?id=\(folderID)#list")
        else { return [] }
        var request = URLRequest(url: url)
        request.setValue(
            "Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Mobile Safari/537.36",
            forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 30
        guard let (data, _) = try? await URLSession.shared.data(for: request) else { return [] }
        let html = String(decoding: data, as: UTF8.self)
        var files: [DriveFile] = []
        var seen: Set<String> = []
        let pattern = #"file/d/([A-Za-z0-9_-]{10,})[^>]*>.*?flip-entry-title"[^>]*>([^<]+)</div>"#
        if let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) {
            let range = NSRange(html.startIndex..<html.endIndex, in: html)
            regex.enumerateMatches(in: html, range: range) { match, _, _ in
                guard let match,
                      let idRange = Range(match.range(at: 1), in: html),
                      let nameRange = Range(match.range(at: 2), in: html) else { return }
                let id = String(html[idRange])
                guard !seen.contains(id) else { return }
                seen.insert(id)
                var name = String(html[nameRange])
                for (entity, char) in [("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"),
                                       ("&quot;", "\""), ("&#39;", "'")] {
                    name = name.replacingOccurrences(of: entity, with: char)
                }
                files.append(DriveFile(id: id, name: name))
            }
        }
        return files
    }

    private static func download(_ fileID: String) async -> Data? {
        guard let url = URL(string:
            "https://drive.usercontent.google.com/download?id=\(fileID)&export=download&confirm=t")
        else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 60
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }

    /// 啟動後檢查一次；有新匯入回傳名稱清單，無新/失敗回傳空（靜默）。
    static func checkOnce(library: LibraryStore) async -> [String] {
        guard !checkedThisLaunch else { return [] }
        checkedThisLaunch = true
        var importedNames: [String] = []
        let defaults = UserDefaults.standard

        // 刷盆路線 GPX → 路徑庫標籤「掛盆路線」
        var importedRoutes = Set(defaults.stringArray(forKey: "shiba.cloudRouteImportedIDs") ?? [])
        for file in await listFolder(potFolderID)
        where file.name.lowercased().hasSuffix(".gpx") && !importedRoutes.contains(file.id) {
            guard let data = await download(file.id) else { continue }
            let coords = ExternalImport.parseGPXText(String(decoding: data, as: UTF8.self))
            guard !coords.isEmpty else { continue }
            let name = (file.name as NSString).deletingPathExtension
            var route = ShibaRoute(name: name, points: coords.map { ShibaCoord($0) })
            route.tags = ["掛盆路線"]
            library.mergeImportedRoutes([route])
            importedRoutes.insert(file.id)
            importedNames.append(name)
        }
        defaults.set(Array(importedRoutes), forKey: "shiba.cloudRouteImportedIDs")

        // 純點座標 docx/txt/gpx → 腳印標籤「純點座標」
        var importedPoints = Set(defaults.stringArray(forKey: "shiba.cloudPointImportedIDs") ?? [])
        for file in await listFolder(pointFolderID)
        where !importedPoints.contains(file.id) {
            let lower = file.name.lowercased()
            guard lower.hasSuffix(".docx") || lower.hasSuffix(".txt") || lower.hasSuffix(".gpx")
            else { continue }
            guard let data = await download(file.id) else { continue }
            var footprints: [ShibaFootprint] = []
            if lower.hasSuffix(".gpx") {
                let name = (file.name as NSString).deletingPathExtension
                for coord in ExternalImport.parseGPXText(String(decoding: data, as: UTF8.self)) {
                    footprints.append(ShibaFootprint(
                        name: name, latitude: coord.latitude, longitude: coord.longitude,
                        tags: ["純點座標"]))
                }
            } else {
                let text = lower.hasSuffix(".docx")
                    ? docxText(data) : String(decoding: data, as: UTF8.self)
                footprints = parsePointLines(text)
            }
            guard !footprints.isEmpty else { continue }
            library.mergeImportedFootprints(footprints)
            importedPoints.insert(file.id)
            importedNames.append(contentsOf: footprints.prefix(20).map(\.name))
        }
        defaults.set(Array(importedPoints), forKey: "shiba.cloudPointImportedIDs")
        return importedNames
    }

    private static func docxText(_ data: Data) -> String {
        guard let entry = MiniZip.entries(from: data)
            .first(where: { $0.name == "word/document.xml" }) else { return "" }
        var xml = String(decoding: entry.data, as: UTF8.self)
        xml = xml.replacingOccurrences(of: "</w:p>", with: "\n")
        var text = ""
        if let regex = try? NSRegularExpression(pattern: "<w:t[^>]*>([^<]*)</w:t>|\n") {
            let range = NSRange(xml.startIndex..<xml.endIndex, in: xml)
            regex.enumerateMatches(in: xml, range: range) { match, _, _ in
                guard let match else { return }
                if match.range(at: 1).location != NSNotFound,
                   let r = Range(match.range(at: 1), in: xml) {
                    text += xml[r]
                } else {
                    text += "\n"
                }
            }
        }
        return text
    }

    private static func parsePointLines(_ text: String) -> [ShibaFootprint] {
        var result: [ShibaFootprint] = []
        var pendingName: String?
        let pattern = #"(-?\d{1,3}\.\d+)\s*,\s*(-?\d{1,3}\.\d+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        for line in text.split(whereSeparator: \.isNewline) {
            let lineText = String(line)
            let range = NSRange(lineText.startIndex..<lineText.endIndex, in: lineText)
            guard let match = regex.firstMatch(in: lineText, range: range),
                  let latRange = Range(match.range(at: 1), in: lineText),
                  let lonRange = Range(match.range(at: 2), in: lineText),
                  let lat = Double(lineText[latRange]),
                  let lon = Double(lineText[lonRange]),
                  ExternalImport.valid(lat, lon) else {
                let trimmed = lineText.trimmingCharacters(in: .whitespaces)
                if !trimmed.isEmpty { pendingName = trimmed }
                continue
            }
            let matchStart = Range(match.range, in: lineText)?.lowerBound ?? lineText.startIndex
            let before = String(lineText[..<matchStart])
                .trimmingCharacters(in: CharacterSet(charactersIn: " \t:：-"))
            let name = !before.isEmpty ? before : (pendingName ?? "純點")
            pendingName = nil
            result.append(ShibaFootprint(name: name, latitude: lat, longitude: lon,
                                         tags: ["純點座標"]))
        }
        return result
    }
}

/// 一鍵診斷上傳（比照安卓後台試算表；不含任何密碼/雜湊）。
enum DiagnosticUpload {
    private static let endpoint =
        "https://script.google.com/macros/s/AKfycbzdbyhTYu2HwDAM53A9QwRPpRPqylbMN2WYI0o20m0kM0-dmuLObRKJGP1zH1ddZ78K/exec"

    static func upload(appVersion: String, userName: String,
                       conclusion: String, report: String) async -> Bool {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        formatter.timeZone = TimeZone(identifier: "Asia/Taipei")
        let name = userName.isEmpty ? "未登入" : userName
        let body: [String: String] = [
            "appVersion": appVersion,
            "device": deviceModel(),
            "android": "iOS \(UIDevice.current.systemVersion)",
            "userName": name,
            "conclusion": "[\(name)] \(conclusion)",
            "report": "用戶名稱：\(name)\n台灣時間：\(formatter.string(from: Date()))\n\(report)",
        ]
        guard let url = URL(string: endpoint),
              let data = try? JSONSerialization.data(withJSONObject: body) else { return false }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = data
        request.timeoutInterval = 20
        guard let (responseData, _) = try? await URLSession.shared.data(for: request) else {
            return false
        }
        let text = String(decoding: responseData, as: UTF8.self)
        return text.contains("\"ok\":true") || text.contains("\"ok\": true")
    }

    static func deviceModel() -> String {
        var systemInfo = utsname()
        uname(&systemInfo)
        let mirror = Mirror(reflecting: systemInfo.machine)
        let identifier = mirror.children.reduce(into: "") { result, element in
            if let value = element.value as? Int8, value != 0 {
                result.append(Character(UnicodeScalar(UInt8(value))))
            }
        }
        return "Apple \(identifier)"
    }
}
