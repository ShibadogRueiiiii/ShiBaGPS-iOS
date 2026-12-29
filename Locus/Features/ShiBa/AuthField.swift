import CoreLocation
import CryptoKit
import Foundation
import SwiftUI

/// 登入系統（與安卓共用同一試算表後端；公開指南不寫登入解鎖內容）。
@MainActor
final class AuthManager: ObservableObject {
    @Published private(set) var isLoggedIn: Bool
    @Published private(set) var account: String
    @Published private(set) var identity: String

    private static let endpoint =
        "https://script.google.com/macros/s/AKfycbxmiYwO5JVGNwZN2PlfJsbM3TY9Up5M7tOU1grrLvNjsqawsRPntRk_4tbcWZj6ALxo/exec"
    private static let sheetID = "1UsvQKYXMiBeXe_kvbTzi_CzpZv5Jsd8bNRbRZ-kpAKU"
    static let superAccount = "shibadog0199"
    private static let builtinSuperHash = "d6a9617a4a74895f7d467733e8c031543f1ad4ed15f2b8b974c67509f61f2eac"

    var isSuper: Bool { isLoggedIn && account == Self.superAccount }
    var displayName: String {
        if !isLoggedIn { return "未登入" }
        if isSuper { return "柴魚片狗罐頭" }
        return identity.isEmpty ? account : identity
    }

    init() {
        let defaults = UserDefaults.standard
        isLoggedIn = defaults.bool(forKey: "shiba.hiddenLoggedIn")
        account = defaults.string(forKey: "shiba.hiddenAccount") ?? ""
        identity = defaults.string(forKey: "shiba.hiddenIdentity") ?? ""
        defaults.set(displayName, forKey: "shiba.diagnosticUserName")
    }

    static func hash(account: String, password: String) -> String {
        let text = "shibagps-hidden-v1:\(account.trimmingCharacters(in: .whitespaces)):\(password.trimmingCharacters(in: .whitespaces))"
        return SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private func persist() {
        let defaults = UserDefaults.standard
        defaults.set(isLoggedIn, forKey: "shiba.hiddenLoggedIn")
        defaults.set(account, forKey: "shiba.hiddenAccount")
        defaults.set(identity, forKey: "shiba.hiddenIdentity")
        defaults.set(displayName, forKey: "shiba.diagnosticUserName")
    }

    private func post(_ params: [String: String]) async -> [String: Any]? {
        guard let url = URL(string: Self.endpoint) else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded; charset=UTF-8",
                         forHTTPHeaderField: "Content-Type")
        request.setValue("ShiBaGPS iOS", forHTTPHeaderField: "User-Agent")
        request.httpBody = params.map { key, value in
            "\(key)=\(value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? value)"
        }.joined(separator: "&").data(using: .utf8)
        request.timeoutInterval = 30
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        return json
    }

    /// 公開 CSV 備援：找身分名稱與核准狀態。
    private func csvRow(account: String) async -> [String]? {
        guard let url = URL(string:
            "https://docs.google.com/spreadsheets/d/\(Self.sheetID)/export?format=csv"),
              let (data, _) = try? await URLSession.shared.data(from: url)
        else { return nil }
        let text = String(decoding: data, as: UTF8.self)
        for line in text.split(whereSeparator: \.isNewline).dropFirst() {
            let cols = Self.parseCSVLine(String(line))
            if cols.count >= 4, cols[1].trimmingCharacters(in: .whitespaces) == account {
                return cols
            }
        }
        return nil
    }

    private static func parseCSVLine(_ line: String) -> [String] {
        var cols: [String] = []
        var current = ""
        var inQuotes = false
        var iterator = line.makeIterator()
        while let char = iterator.next() {
            if char == "\"" {
                inQuotes.toggle()
            } else if char == ",", !inQuotes {
                cols.append(current)
                current = ""
            } else {
                current.append(char)
            }
        }
        cols.append(current)
        return cols
    }

    func login(account rawAccount: String, password: String) async -> String? {
        let account = rawAccount.trimmingCharacters(in: .whitespaces)
        guard !account.isEmpty, !password.isEmpty else { return "請輸入帳號與密碼" }
        let hash = Self.hash(account: account, password: password)
        if account == Self.superAccount {
            let expected = UserDefaults.standard.string(forKey: "shiba.superPasswordHash")
                ?? Self.builtinSuperHash
            guard hash == expected else { return "密碼錯誤" }
            isLoggedIn = true
            self.account = account
            identity = "柴魚片狗罐頭"
            persist()
            return nil
        }
        var approved = false
        if let json = await post(["action": "login", "account": account, "hash": hash]),
           (json["ok"] as? Bool) == true {
            approved = true
        }
        let row = await csvRow(account: account)
        if !approved, let row {
            let status = row[3]
            if row[2].lowercased() == hash.lowercased(),
               status.contains("核准") || status.contains("通過") || status == "approved" {
                approved = true
            }
        }
        guard approved else { return "登入失敗：帳號不存在、密碼錯誤或尚未核准" }
        isLoggedIn = true
        self.account = account
        identity = row?.first ?? ""
        persist()
        return nil
    }

    func register(identity: String, account: String, password: String) async -> String? {
        let account = account.trimmingCharacters(in: .whitespaces)
        guard !identity.trimmingCharacters(in: .whitespaces).isEmpty,
              !account.isEmpty, !password.isEmpty else { return "請填完整身分、帳號與密碼" }
        let json = await post([
            "action": "register",
            "identity": identity.trimmingCharacters(in: .whitespaces),
            "account": account,
            "hash": Self.hash(account: account, password: password),
        ])
        if (json?["ok"] as? Bool) == true { return nil }
        return (json?["error"] as? String) ?? "申請送出失敗，請稍後再試"
    }

    func changePassword(oldPassword: String, newPassword: String) async -> String? {
        guard isLoggedIn, !newPassword.isEmpty else { return "請輸入新密碼" }
        if isSuper {
            let expected = UserDefaults.standard.string(forKey: "shiba.superPasswordHash")
                ?? Self.builtinSuperHash
            guard Self.hash(account: account, password: oldPassword) == expected else {
                return "舊密碼錯誤"
            }
            UserDefaults.standard.set(
                Self.hash(account: account, password: newPassword),
                forKey: "shiba.superPasswordHash")
            return nil
        }
        let json = await post([
            "action": "changePassword",
            "account": account,
            "hash": Self.hash(account: account, password: oldPassword),
            "newHash": Self.hash(account: account, password: newPassword),
        ])
        if (json?["ok"] as? Bool) == true { return nil }
        return (json?["error"] as? String) ?? "變更密碼失敗"
    }

    func logout() {
        isLoggedIn = false
        account = ""
        identity = ""
        persist()
    }
}

/// 田地登記連動（只登入用戶；規則照安卓現行）。
@MainActor
final class FieldRegistryClient: ObservableObject {
    struct Record: Identifiable {
        var id: String { "\(category)|\(route)" }
        var category: String
        var route: String
        var state: String   // busy / done / free
        var user: String
        var flower: String
        var durationHours: Int
        var expires: Date?
        var firstExpires: Date?
    }

    @Published private(set) var records: [Record] = []
    private var lastPoll: Date?

    private static let endpoint =
        "https://script.google.com/macros/s/AKfycbyE8MmOmgRmLPnhDxazGz37Dj1Goa8eXj10CN7RHAtt8jxmr6_lN70mlcSkZBuxjv4zoQ/exec"
    static let superOnlyCategory = "india-thane"

    /// 辨識路線是否為田地路徑：同名優先，異名座標 9 成相同（10 公尺容差）。
    static func identify(name: String, points: [CLLocationCoordinate2D],
                         isSuper: Bool) -> FieldData.Entry? {
        let entries = FieldData.entries.filter { isSuper || $0.category != superOnlyCategory }
        func normalize(_ text: String) -> String {
            // 用戶路線名常省略「朵/苗」（例：印度 新花田1 12收 vs 內建
            // 印度 新花田1 12朵收），正規化一併去掉才認得同名。
            text.lowercased()
                .filter { !$0.isWhitespace && $0 != "_" && $0 != "-" }
                .replacingOccurrences(of: "朵", with: "")
                .replacingOccurrences(of: "苗", with: "")
        }
        if let exact = entries.first(where: { normalize($0.route) == normalize(name) }) {
            return exact
        }
        guard points.count >= 3 else { return nil }
        var best: (entry: FieldData.Entry, ratio: Double, diff: Int)?
        for entry in entries {
            guard let packed = FieldData.packedPoints["\(entry.category)|\(entry.route)"]
            else { continue }
            let fieldPoints: [CLLocationCoordinate2D] = packed.split(separator: ";").compactMap {
                let parts = $0.split(separator: ",")
                guard parts.count == 2, let lat = Double(parts[0]), let lon = Double(parts[1])
                else { return nil }
                return CLLocationCoordinate2D(latitude: lat, longitude: lon)
            }
            guard fieldPoints.count >= 3 else { continue }
            var matched = 0
            for point in points
            where fieldPoints.contains(where: { distanceMeters(point, $0) <= 10 }) {
                matched += 1
            }
            let ratio = Double(matched) / Double(points.count)
            guard ratio >= 0.90 else { continue }
            let diff = abs(fieldPoints.count - points.count)
            if best == nil || ratio > best!.ratio || (ratio == best!.ratio && diff < best!.diff) {
                best = (entry, ratio, diff)
            }
        }
        return best?.entry
    }

    func record(for entry: FieldData.Entry) -> Record? {
        records.first { $0.category == entry.category && $0.route == entry.route }
    }

    /// 新花區：done 且完成後 1 小時內。
    var freshRecords: [Record] {
        records.filter { record in
            guard record.state == "done", let expires = record.expires,
                  record.durationHours > 0 else { return false }
            let remaining = expires.timeIntervalSinceNow / 3600
            return remaining > Double(record.durationHours - 1)
                && remaining <= Double(record.durationHours) + 1.0 / 60
        }
    }

    func pollIfNeeded(force: Bool = false) async {
        if !force, let lastPoll, Date().timeIntervalSince(lastPoll) < 60 { return }
        lastPoll = Date()
        guard let url = URL(string: "\(Self.endpoint)?action=list"),
              let (data, _) = try? await URLSession.shared.data(from: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = json["records"] as? [[String: Any]]
        else { return }
        var merged: [String: Record] = [:]
        for item in list {
            guard let record = Self.parseRecord(item) else { continue }
            let key = record.id
            if let existing = merged[key] {
                let rank = ["done": 3, "busy": 2, "free": 1]
                if (rank[record.state] ?? 0) <= (rank[existing.state] ?? 0) { continue }
            }
            merged[key] = record
        }
        records = Array(merged.values)
    }

    private static func parseRecord(_ item: [String: Any]) -> Record? {
        func text(_ key: String) -> String {
            if let value = item[key] as? String { return value }
            if let value = item[key] as? NSNumber { return value.stringValue }
            return ""
        }
        let category = text("category")
        var route = text("route")
        if route.hasPrefix("\(category)/") {
            route = String(route.dropFirst(category.count + 1))
        }
        guard !route.isEmpty else { return nil }
        let timeText = text("time")
        var hours = Int(text("durationHours")) ?? 0
        if hours == 0,
           let match = timeText.range(of: #"倒數(\d+)小時"#, options: .regularExpression) {
            hours = Int(timeText[match].filter(\.isNumber)) ?? 0
        }
        var expires: Date?
        if let iso = ISO8601DateFormatter().date(from: text("expires")) {
            expires = iso
        } else if let match = timeText.range(
            of: #"到期 (\d{4}/\d{2}/\d{2} \d{2}:\d{2}:\d{2})"#, options: .regularExpression) {
            expires = parseTaipei(String(timeText[match]).replacingOccurrences(of: "到期 ", with: ""))
        }
        var firstExpires: Date?
        if let match = timeText.range(
            of: #"首棵到期 (\d{4}/\d{2}/\d{2} \d{2}:\d{2}:\d{2})"#, options: .regularExpression) {
            firstExpires = parseTaipei(
                String(timeText[match]).replacingOccurrences(of: "首棵到期 ", with: ""))
        }
        return Record(category: category, route: route, state: text("state"),
                      user: text("user"), flower: text("flower"),
                      durationHours: hours, expires: expires, firstExpires: firstExpires)
    }

    private static func parseTaipei(_ text: String) -> Date? {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy/MM/dd HH:mm:ss"
        formatter.timeZone = TimeZone(identifier: "Asia/Taipei")
        return formatter.date(from: text)
    }

    private static func countdownTimeText(hours: Int, expires: Date, firstExpires: Date?) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy/MM/dd HH:mm:ss"
        formatter.timeZone = TimeZone(identifier: "Asia/Taipei")
        let start = expires.addingTimeInterval(-Double(hours) * 3600)
        var text = "\(formatter.string(from: start))（倒數\(hours)小時，到期 \(formatter.string(from: expires))）"
        if let firstExpires {
            text += "（首棵到期 \(formatter.string(from: firstExpires))）"
        }
        return text
    }

    /// 寫入（條件式，防覆蓋他人登記）。回傳 nil 成功，否則錯誤訊息。
    func write(action: String, entry: FieldData.Entry, owner: String, flower: String,
               status: String, expectedOwner: String, expectedStatus: String,
               isSuper: Bool, hours: Int? = nil, expires: Date? = nil,
               firstExpires: Date? = nil) async -> String? {
        var params: [String: String] = [
            "action": action,
            "path": entry.route,
            "owner": owner,
            "flower": flower,
            "status": status,
            "expectedOwner": expectedOwner,
            "expectedStatus": expectedStatus,
            "super": isSuper ? "1" : "0",
            "category": entry.category,
            "route": entry.route,
            "user": status == "free" ? "" : owner,
            "state": status,
        ]
        if let hours { params["durationHours"] = "\(hours)" }
        if let expires {
            params["expires"] = ISO8601DateFormatter().string(from: expires)
            params["time"] = Self.countdownTimeText(
                hours: hours ?? 23, expires: expires, firstExpires: firstExpires)
        } else if status == "free" {
            params["time"] = ""
        }
        guard let url = URL(string: Self.endpoint) else { return "同步失敗" }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded; charset=UTF-8",
                         forHTTPHeaderField: "Content-Type")
        request.httpBody = params.map { key, value in
            "\(key)=\(value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? value)"
        }.joined(separator: "&").data(using: .utf8)
        request.timeoutInterval = 20
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return "同步失敗，請檢查網路" }
        if (json["ok"] as? Bool) == true {
            await pollIfNeeded(force: true)
            return nil
        }
        return (json["message"] as? String) ?? (json["error"] as? String)
            ?? "已被他人登記／狀態已變更"
    }
}
