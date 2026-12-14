import Foundation

/// Gofile 訪客上傳（比照安卓 1.20.1 逐檔上傳），依 https://gofile.is/api/ 現行文件：
/// POST https://upload.gofile.is/uploadfile，multipart/form-data，欄位 file（必填）、
/// folderId／token（選填；不帶 token 自動建立 guest 帳號＋公開資料夾，
/// 回應 data 含 guestToken 與 parentFolder，沿用同一帳號/資料夾）。
/// 絕不寫死任何 API token：第一次上傳不帶 token 取得 guestToken 後存本機沿用。
enum GofileUpload {
    static let uploadURL = URL(string: "https://upload.gofile.is/uploadfile")!

    struct UploadResult {
        var downloadPage: String
        var guestToken: String?
        var parentFolder: String?
    }

    struct UploadError: LocalizedError {
        var message: String
        var errorDescription: String? { message }
    }

    struct FileToUpload {
        var fileName: String
        var data: Data
        var mime: String = "application/gpx+xml"
    }

    struct FileFailure: Identifiable {
        var id: String { fileName }
        var fileName: String
        var reason: String
    }

    struct BatchResult {
        var downloadPage: String?
        var succeeded: [String] = []
        var failures: [FileFailure] = []
    }

    /// 逐檔上傳到同一資料夾（不傳 ZIP，收件者進連結自選下載）。
    /// 單檔失敗不中斷整批；回傳 failures 供只重試失敗檔。
    static func uploadBatch(
        files: [FileToUpload],
        onProgress: @escaping (_ done: Int, _ total: Int, _ fileName: String) -> Void
    ) async -> BatchResult {
        var result = BatchResult()
        var token = UserDefaults.standard.string(forKey: "shiba.gofileGuestToken")
        var folder = UserDefaults.standard.string(forKey: "shiba.gofileParentFolder")
        for (index, file) in files.enumerated() {
            onProgress(index + 1, files.count, file.fileName)
            do {
                let r = try await upload(file: file, token: token, folderId: folder)
                if let t = r.guestToken, !t.isEmpty {
                    token = t
                    UserDefaults.standard.set(t, forKey: "shiba.gofileGuestToken")
                }
                if let f = r.parentFolder, !f.isEmpty {
                    folder = f
                    UserDefaults.standard.set(f, forKey: "shiba.gofileParentFolder")
                }
                if result.downloadPage == nil { result.downloadPage = r.downloadPage }
                result.succeeded.append(file.fileName)
            } catch {
                result.failures.append(FileFailure(
                    fileName: file.fileName,
                    reason: (error as? UploadError)?.message ?? error.localizedDescription))
            }
            if index < files.count - 1 {
                try? await Task.sleep(nanoseconds: 400_000_000)
            }
        }
        return result
    }

    static func upload(file: FileToUpload, token: String?, folderId: String?) async throws -> UploadResult {
        let boundary = "----ShiBaGPS" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
        var body = Data()
        func text(_ s: String) { body.append(Data(s.utf8)) }
        func field(_ name: String, _ value: String) {
            text("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n")
        }
        if let token, !token.isEmpty { field("token", token) }
        if let folderId, !folderId.isEmpty { field("folderId", folderId) }
        text("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(file.fileName)\"\r\nContent-Type: \(file.mime)\r\n\r\n")
        body.append(file.data)
        text("\r\n--\(boundary)--\r\n")

        var request = URLRequest(url: uploadURL)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.setValue("ShiBaGPS-iOS", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 60
        request.httpBody = body

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw UploadError(message: "網路連線失敗：\(error.localizedDescription)")
        }
        let httpCode = (response as? HTTPURLResponse)?.statusCode ?? 0
        return try parseResponse(httpCode: httpCode, body: String(decoding: data, as: UTF8.self))
    }

    static func parseResponse(httpCode: Int, body: String) throws -> UploadResult {
        func jsonString(_ key: String) -> String? {
            guard let regex = try? NSRegularExpression(
                pattern: "\"\(key)\"\\s*:\\s*\"([^\"]*)\""),
                  let match = regex.firstMatch(in: body, range: NSRange(body.startIndex..., in: body)),
                  let range = Range(match.range(at: 1), in: body) else { return nil }
            let value = String(body[range]).replacingOccurrences(of: "\\/", with: "/")
            return value.isEmpty ? nil : value
        }
        let status = jsonString("status")
        guard status == "ok" else {
            let reason: String
            switch status {
            case "error-rateLimit": reason = "上傳太頻繁（Gofile 限流），請稍後再試"
            case "error-limits": reason = "已達 Gofile 訪客額度上限"
            case "error-storage": reason = "Gofile 儲存服務忙碌，請稍後再試"
            case .some(let s): reason = "Gofile 回應錯誤：\(s)"
            case nil: reason = httpCode == 429 ? "上傳太頻繁（Gofile 限流），請稍後再試"
                                               : "Gofile 上傳失敗（HTTP \(httpCode)）"
            }
            throw UploadError(message: reason)
        }
        guard let page = jsonString("downloadPage") else {
            throw UploadError(message: "Gofile 回應缺少下載連結，請重試")
        }
        return UploadResult(downloadPage: page,
                            guestToken: jsonString("guestToken"),
                            parentFolder: jsonString("parentFolder"))
    }
}
