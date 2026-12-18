import Foundation

/// 雲端更新檢查：讀 Google Drive 資料夾 embeddedfolderview，
/// 解析 ShiBaGPS-iOS-x.y.z.ipa 最高版本。設定頁手動檢查與開啟自動檢查共用。
enum UpdateChecker {
    static let driveFolderID = "1fc8QCCUuvIBTNVGDx5zzbHnM9m1fUmg-"
    static let driveFolderURL = "https://drive.google.com/drive/folders/1fc8QCCUuvIBTNVGDx5zzbHnM9m1fUmg-"

    static var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.4.0"
    }

    struct Latest {
        var version: String
        var parts: [Int]
        var fileID: String
        var isNewerThanCurrent: Bool {
            let current = UpdateChecker.currentVersion
                .split(separator: ".").compactMap { Int($0) }
            return current.lexicographicallyPrecedes(parts)
        }
        var downloadURL: URL? {
            URL(string: "https://drive.google.com/uc?export=download&id=\(fileID)")
        }
    }

    static func fetchLatest() async throws -> Latest {
        let url = URL(string: "https://drive.google.com/embeddedfolderview?id=\(driveFolderID)")!
        var request = URLRequest(url: url)
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 20
        let (data, _) = try await URLSession.shared.data(for: request)
        guard let html = String(data: data, encoding: .utf8) else {
            throw URLError(.cannotDecodeContentData)
        }
        let pattern = #"id="entry-([^"]+)"[\s\S]*?flip-entry-title">ShiBaGPS-iOS-([0-9]+\.[0-9]+\.[0-9]+)\.ipa<"#
        let regex = try NSRegularExpression(pattern: pattern)
        let range = NSRange(html.startIndex..., in: html)
        var best: Latest?
        for match in regex.matches(in: html, range: range) {
            guard let idRange = Range(match.range(at: 1), in: html),
                  let verRange = Range(match.range(at: 2), in: html) else { continue }
            let text = String(html[verRange])
            let parts = text.split(separator: ".").compactMap { Int($0) }
            guard parts.count == 3 else { continue }
            if let current = best {
                if current.parts.lexicographicallyPrecedes(parts) {
                    best = Latest(version: text, parts: parts, fileID: String(html[idRange]))
                }
            } else {
                best = Latest(version: text, parts: parts, fileID: String(html[idRange]))
            }
        }
        guard let found = best else { throw URLError(.badServerResponse) }
        return found
    }
}
