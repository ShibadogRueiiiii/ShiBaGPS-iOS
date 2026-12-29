import CoreLocation
import Foundation

struct ShibaCoord: Codable, Hashable, Identifiable {
    var id = UUID()
    var latitude: Double
    var longitude: Double

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    init(_ coordinate: CLLocationCoordinate2D) {
        latitude = coordinate.latitude
        longitude = coordinate.longitude
    }

    init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }
}

struct ShibaRoute: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var points: [ShibaCoord]
    var tags: [String] = []
    var pinned: Bool = false
    var createdAt: Date = Date()
    var lastUsedAt: Date? = nil

    var coordinates: [CLLocationCoordinate2D] { points.map(\.coordinate) }
}

struct ShibaFootprint: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var latitude: Double
    var longitude: Double
    var tags: [String] = []
    var pinned: Bool = false
    var createdAt: Date = Date()
    var lastUsedAt: Date? = nil

    enum CodingKeys: String, CodingKey {
        case id, name, latitude, longitude, tags, pinned, createdAt, lastUsedAt
    }

    init(id: UUID = UUID(), name: String, latitude: Double, longitude: Double,
         tags: [String] = [], pinned: Bool = false,
         createdAt: Date = Date(), lastUsedAt: Date? = nil) {
        self.id = id; self.name = name; self.latitude = latitude; self.longitude = longitude
        self.tags = tags; self.pinned = pinned; self.createdAt = createdAt; self.lastUsedAt = lastUsedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decode(String.self, forKey: .name)
        latitude = try c.decode(Double.self, forKey: .latitude)
        longitude = try c.decode(Double.self, forKey: .longitude)
        tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
        pinned = try c.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        lastUsedAt = try c.decodeIfPresent(Date.self, forKey: .lastUsedAt)
    }

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

struct ShibaBackup: Codable {
    var app: String = "ShiBaGPS"
    var version: Int = 1
    var exportedAt: Date = Date()
    var routes: [ShibaRoute] = []
    var footprints: [ShibaFootprint] = []
    var tags: [String] = []
    var settings: [String: String] = [:]
}

enum ShibaSortMode: String, CaseIterable, Identifiable {
    case newest, oldest, nameAZ, nameZA, pinnedFirst, recentUsed
    var id: String { rawValue }
    var title: String {
        switch self {
        case .newest: return "時間：新 → 舊"
        case .oldest: return "時間：舊 → 新"
        case .nameAZ: return "名稱：A → Z"
        case .nameZA: return "名稱：Z → A"
        case .pinnedFirst: return "置頂優先"
        case .recentUsed: return "近期使用"
        }
    }
}

/// 路徑庫資料（路線／腳印／標籤／首頁草稿），以 JSON 存於 App 沙盒。
@MainActor
final class LibraryStore: ObservableObject {
    @Published var routes: [ShibaRoute] = [] { didSet { save() } }
    @Published var footprints: [ShibaFootprint] = [] { didSet { save() } }
    @Published var tags: [String] = [] { didSet { save() } }
    @Published var draftPoints: [ShibaCoord] = [] { didSet { save() } }
    /// 🕘 紀錄：最近瞬移點（上限 100）。
    @Published var teleportHistory: [ShibaFootprint] = [] { didSet { save() } }

    private struct Stored: Codable {
        var routes: [ShibaRoute] = []
        var footprints: [ShibaFootprint] = []
        var tags: [String] = []
        var draftPoints: [ShibaCoord] = []
        var teleportHistory: [ShibaFootprint] = []

        enum CodingKeys: String, CodingKey {
            case routes, footprints, tags, draftPoints, teleportHistory
        }

        init(routes: [ShibaRoute] = [], footprints: [ShibaFootprint] = [],
             tags: [String] = [], draftPoints: [ShibaCoord] = [],
             teleportHistory: [ShibaFootprint] = []) {
            self.routes = routes; self.footprints = footprints; self.tags = tags
            self.draftPoints = draftPoints; self.teleportHistory = teleportHistory
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            routes = try c.decodeIfPresent([ShibaRoute].self, forKey: .routes) ?? []
            footprints = try c.decodeIfPresent([ShibaFootprint].self, forKey: .footprints) ?? []
            tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
            draftPoints = try c.decodeIfPresent([ShibaCoord].self, forKey: .draftPoints) ?? []
            teleportHistory = try c.decodeIfPresent([ShibaFootprint].self, forKey: .teleportHistory) ?? []
        }
    }

    private var fileURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("shibagps-library.json")
    }

    private var loading = false

    init() {
        loading = true
        if let data = try? Data(contentsOf: fileURL),
           let stored = try? JSONDecoder().decode(Stored.self, from: data) {
            routes = stored.routes
            footprints = stored.footprints
            tags = stored.tags
            draftPoints = stored.draftPoints
            teleportHistory = stored.teleportHistory
        }
        loading = false
    }

    private func save() {
        guard !loading else { return }
        let stored = Stored(routes: routes, footprints: footprints, tags: tags,
                            draftPoints: draftPoints, teleportHistory: teleportHistory)
        if let data = try? JSONEncoder().encode(stored) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    // MARK: - 路線

    func addRoute(name: String, points: [ShibaCoord]) {
        routes.insert(ShibaRoute(name: name, points: points), at: 0)
    }

    func updateRoute(_ route: ShibaRoute) {
        guard let i = routes.firstIndex(where: { $0.id == route.id }) else { return }
        routes[i] = route
    }

    func deleteRoutes(ids: Set<UUID>) {
        routes.removeAll { ids.contains($0.id) }
    }

    func markRouteUsed(_ id: UUID) {
        guard let i = routes.firstIndex(where: { $0.id == id }) else { return }
        routes[i].lastUsedAt = Date()
    }

    func sortedRoutes(_ list: [ShibaRoute], mode: ShibaSortMode) -> [ShibaRoute] {
        switch mode {
        case .newest: return list.sorted { $0.createdAt > $1.createdAt }
        case .oldest: return list.sorted { $0.createdAt < $1.createdAt }
        case .nameAZ: return list.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .nameZA: return list.sorted { $0.name.localizedStandardCompare($1.name) == .orderedDescending }
        case .pinnedFirst:
            return list.sorted {
                if $0.pinned != $1.pinned { return $0.pinned }
                return $0.createdAt > $1.createdAt
            }
        case .recentUsed:
            return list.sorted {
                ($0.lastUsedAt ?? .distantPast) > ($1.lastUsedAt ?? .distantPast)
            }
        }
    }

    // MARK: - 腳印

    func addFootprint(name: String, coordinate: CLLocationCoordinate2D) {
        footprints.insert(
            ShibaFootprint(name: name, latitude: coordinate.latitude, longitude: coordinate.longitude),
            at: 0
        )
    }

    func updateFootprint(_ footprint: ShibaFootprint) {
        guard let i = footprints.firstIndex(where: { $0.id == footprint.id }) else { return }
        footprints[i] = footprint
    }

    func deleteFootprints(ids: Set<UUID>) {
        footprints.removeAll { ids.contains($0.id) }
    }

    func markFootprintUsed(_ id: UUID) {
        guard let i = footprints.firstIndex(where: { $0.id == id }) else { return }
        footprints[i].lastUsedAt = Date()
    }

    func sortedFootprints(_ list: [ShibaFootprint], mode: ShibaSortMode) -> [ShibaFootprint] {
        switch mode {
        case .newest: return list.sorted { $0.createdAt > $1.createdAt }
        case .oldest: return list.sorted { $0.createdAt < $1.createdAt }
        case .nameAZ: return list.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .nameZA: return list.sorted { $0.name.localizedStandardCompare($1.name) == .orderedDescending }
        case .pinnedFirst:
            return list.sorted {
                if $0.pinned != $1.pinned { return $0.pinned }
                return $0.createdAt > $1.createdAt
            }
        case .recentUsed:
            return list.sorted {
                ($0.lastUsedAt ?? .distantPast) > ($1.lastUsedAt ?? .distantPast)
            }
        }
    }

    // MARK: - 標籤

    func addTag(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !tags.contains(trimmed) else { return }
        tags.append(trimmed)
    }

    func renameTag(_ old: String, to new: String) {
        let trimmed = new.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let i = tags.firstIndex(of: old) else { return }
        tags[i] = trimmed
        routes = routes.map { route in
            var route = route
            route.tags = route.tags.map { $0 == old ? trimmed : $0 }
            return route
        }
    }

    func deleteTag(_ name: String) {
        tags.removeAll { $0 == name }
        routes = routes.map { route in
            var route = route
            route.tags.removeAll { $0 == name }
            return route
        }
    }

    // MARK: - 匯入合併／紀錄／最佳化

    /// 路線點位序列簽名（重複匯入判斷）。
    static func routeSignature(_ points: [ShibaCoord]) -> String {
        points.map { String(format: "%.6f,%.6f", $0.latitude, $0.longitude) }.joined(separator: ";")
    }

    func isDuplicateRoute(name: String, points: [ShibaCoord]) -> Bool {
        let sig = Self.routeSignature(points)
        return routes.contains { $0.name == name && Self.routeSignature($0.points) == sig }
    }

    /// 匯入合併：相同點位序列略過但補標籤；回傳實際新增數。
    @discardableResult
    func mergeImportedRoutes(_ imported: [ShibaRoute]) -> Int {
        var added = 0
        for route in imported {
            let sig = Self.routeSignature(route.points)
            if let i = routes.firstIndex(where: { Self.routeSignature($0.points) == sig }) {
                for tag in route.tags where !routes[i].tags.contains(tag) {
                    routes[i].tags.append(tag)
                    addTag(tag)
                }
            } else {
                routes.append(route)
                for tag in route.tags { addTag(tag) }
                added += 1
            }
        }
        return added
    }

    @discardableResult
    func mergeImportedFootprints(_ imported: [ShibaFootprint]) -> Int {
        var added = 0
        for fp in imported {
            let key = "\(fp.name)|\(fp.latitude)|\(fp.longitude)"
            if footprints.contains(where: { "\($0.name)|\($0.latitude)|\($0.longitude)" == key }) {
                continue
            }
            footprints.append(fp)
            for tag in fp.tags { addTag(tag) }
            added += 1
        }
        return added
    }

    func recordTeleport(name: String, coordinate: CLLocationCoordinate2D) {
        var entry = ShibaFootprint(name: name, latitude: coordinate.latitude,
                                   longitude: coordinate.longitude)
        entry.lastUsedAt = Date()
        teleportHistory.removeAll {
            abs($0.latitude - coordinate.latitude) < 0.000001
                && abs($0.longitude - coordinate.longitude) < 0.000001
        }
        teleportHistory.insert(entry, at: 0)
        if teleportHistory.count > 100 {
            teleportHistory = Array(teleportHistory.prefix(100))
        }
    }

    /// 最佳化路線：第一點固定，貪婪最近鄰閉合迴圈總長最短化。
    static func optimizedPoints(_ points: [ShibaCoord]) -> [ShibaCoord] {
        guard points.count > 3 else { return points }
        var remaining = Array(points.dropFirst())
        var result = [points[0]]
        while !remaining.isEmpty {
            let last = result[result.count - 1].coordinate
            var bestIndex = 0
            var bestDistance = Double.greatestFiniteMagnitude
            for (i, candidate) in remaining.enumerated() {
                let d = distanceMeters(last, candidate.coordinate)
                if d < bestDistance { bestDistance = d; bestIndex = i }
            }
            result.append(remaining.remove(at: bestIndex))
        }
        return result
    }

    // MARK: - 備份

    static let backupSettingKeys = [
        "shiba.speedKmh", "shiba.cadence", "shiba.dailyCap", "shiba.stepTarget",
        "shiba.sortMode", "shiba.flowerRadius", "shiba.flowerStartWait", "shiba.flowerEndWait",
        "shiba.potFirstWait", "shiba.potWait", "shiba.potRadius", "shiba.cruiseLaps", "shiba.loopStyle",
        "shiba.cannonDistance", "shiba.cannonBearing",
    ]

    func makeBackupData() -> Data? {
        var settings: [String: String] = [:]
        for key in Self.backupSettingKeys {
            if let value = UserDefaults.standard.object(forKey: key) {
                settings[key] = "\(value)"
            }
        }
        let backup = ShibaBackup(routes: routes, footprints: footprints, tags: tags, settings: settings)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try? encoder.encode(backup)
    }

    func restore(from data: Data, merge: Bool) throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let backup = try decoder.decode(ShibaBackup.self, from: data)
        if merge {
            let routeIDs = Set(routes.map(\.id))
            routes += backup.routes.filter { !routeIDs.contains($0.id) }
            let footprintIDs = Set(footprints.map(\.id))
            footprints += backup.footprints.filter { !footprintIDs.contains($0.id) }
            for tag in backup.tags where !tags.contains(tag) { tags.append(tag) }
        } else {
            routes = backup.routes
            footprints = backup.footprints
            tags = backup.tags
        }
        for (key, value) in backup.settings where Self.backupSettingKeys.contains(key) {
            if let number = Double(value) {
                UserDefaults.standard.set(number, forKey: key)
            } else {
                UserDefaults.standard.set(value, forKey: key)
            }
        }
    }
}

enum CoordinateParser {
    /// 解析一行一組座標（支援逗號／空格／括號／分號分隔）。
    static func parseLines(_ text: String) -> [CLLocationCoordinate2D] {
        var result: [CLLocationCoordinate2D] = []
        for line in text.split(whereSeparator: \.isNewline) {
            if let coord = parseOne(String(line)) {
                result.append(coord)
            }
        }
        return result
    }

    static func parseOne(_ text: String) -> CLLocationCoordinate2D? {
        let pattern = #"-?\d{1,3}(?:\.\d+)?"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        let numbers = matches.compactMap { Double(ns.substring(with: $0.range)) }
        guard numbers.count >= 2 else { return nil }
        let lat = numbers[0], lon = numbers[1]
        guard (-90...90).contains(lat), (-180...180).contains(lon) else { return nil }
        return CLLocationCoordinate2D(latitude: lat, longitude: lon)
    }
}

func offsetCoordinate(_ coordinate: CLLocationCoordinate2D, eastMeters: Double, northMeters: Double) -> CLLocationCoordinate2D {
    let earth = 6378137.0
    let dLat = northMeters / earth * (180 / .pi)
    let dLon = eastMeters / (earth * cos(coordinate.latitude * .pi / 180)) * (180 / .pi)
    return CLLocationCoordinate2D(latitude: coordinate.latitude + dLat, longitude: coordinate.longitude + dLon)
}

func distanceMeters(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
    CLLocation(latitude: a.latitude, longitude: a.longitude)
        .distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
}

/// 測地線：由起點、方位角（度，0=北、順時針）與距離（公尺）算落點（柴狗炮台用）。
func destinationCoordinate(from start: CLLocationCoordinate2D, bearingDegrees: Double, distanceMeters: Double) -> CLLocationCoordinate2D {
    let earth = 6371008.8
    let delta = distanceMeters / earth
    let theta = bearingDegrees * .pi / 180
    let phi1 = start.latitude * .pi / 180
    let lambda1 = start.longitude * .pi / 180
    let phi2 = asin(sin(phi1) * cos(delta) + cos(phi1) * sin(delta) * cos(theta))
    let lambda2 = lambda1 + atan2(sin(theta) * sin(delta) * cos(phi1),
                                  cos(delta) - sin(phi1) * sin(phi2))
    var lon = lambda2 * 180 / .pi
    lon = (lon + 540).truncatingRemainder(dividingBy: 360) - 180
    return CLLocationCoordinate2D(latitude: phi2 * 180 / .pi, longitude: lon)
}

/// 兩點初始方位角（度，0=北、順時針，0..<360）。
func bearingDegrees(from a: CLLocationCoordinate2D, to b: CLLocationCoordinate2D) -> Double {
    let phi1 = a.latitude * .pi / 180
    let phi2 = b.latitude * .pi / 180
    let dLambda = (b.longitude - a.longitude) * .pi / 180
    let y = sin(dLambda) * cos(phi2)
    let x = cos(phi1) * sin(phi2) - sin(phi1) * cos(phi2) * cos(dLambda)
    let deg = atan2(y, x) * 180 / .pi
    return (deg + 360).truncatingRemainder(dividingBy: 360)
}

func compassName(_ bearing: Double) -> String {
    let names = ["北", "東北", "東", "東南", "南", "西南", "西", "西北"]
    let index = Int(((bearing + 22.5).truncatingRemainder(dividingBy: 360)) / 45)
    return names[min(7, max(0, index))]
}
