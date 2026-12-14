import CoreLocation
import SwiftUI
import UIKit

/// 路徑庫分享彈窗（比照安卓 1.20.x）：只分享收果路線，9 程式版本可勾選（記住）、
/// 已選打包 ZIP、一鍵全部打包、Gofile 逐檔上傳取得連結。
struct ShareRouteSheet: View {
    var route: ShibaRoute

    @Environment(\.dismiss) private var dismiss
    @AppStorage("shiba.shareVersions") private var selectedRaw: String = ""

    @State private var shareItems: [Any] = []
    @State private var showShareSheet = false
    @State private var uploading = false
    @State private var uploadProgress = ""
    @State private var gofileLink: String?
    @State private var failures: [GofileUpload.FileFailure] = []
    @State private var alertText: String?

    private var selected: Set<RouteExport.Version> {
        Set(selectedRaw.split(separator: ",").compactMap {
            RouteExport.Version(rawValue: String($0))
        })
    }

    private func toggle(_ version: RouteExport.Version) {
        var set = selected
        if set.contains(version) { set.remove(version) } else { set.insert(version) }
        selectedRaw = RouteExport.Version.allCases.filter { set.contains($0) }
            .map(\.rawValue).joined(separator: ",")
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(route.name)
                            .font(.title3.bold())
                            .foregroundStyle(ShibaTheme.navy)
                        Text("分享收果路線（原始座標依序＋幾何中心終點），勾選要產生的程式版本，勾選會記住。")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)

                        HStack(spacing: 8) {
                            ShibaChip(title: "全選", selected: selected.count == RouteExport.Version.allCases.count) {
                                selectedRaw = RouteExport.Version.allCases.map(\.rawValue).joined(separator: ",")
                            }
                            ShibaChip(title: "清除", selected: selected.isEmpty) {
                                selectedRaw = ""
                            }
                            Spacer()
                            Text("已選 \(selected.count) 個")
                                .font(.caption).foregroundStyle(.secondary)
                        }

                        ForEach(RouteExport.Version.allCases) { version in
                            Button {
                                toggle(version)
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: selected.contains(version)
                                          ? "checkmark.square.fill" : "square")
                                        .font(.title3)
                                        .foregroundStyle(selected.contains(version)
                                                         ? ShibaTheme.blue : .secondary)
                                    Text(version.displayName)
                                        .font(.body.weight(.semibold))
                                        .foregroundStyle(ShibaTheme.navy)
                                    Spacer()
                                    Text(version.formatLabel)
                                        .font(.caption.bold())
                                        .foregroundStyle(ShibaTheme.blue)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(Capsule().fill(ShibaTheme.blueSoft))
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 11)
                                .shibaCard(radius: 12)
                                .contentShape(RoundedRectangle(cornerRadius: 12))
                            }
                            .buttonStyle(.plain)
                        }

                        if let gofileLink {
                            VStack(alignment: .leading, spacing: 8) {
                                Label("Gofile 連結（檔案分開上傳，進連結自選下載）",
                                      systemImage: "link.circle.fill")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(ShibaTheme.green)
                                Text(gofileLink)
                                    .font(.subheadline.monospaced())
                                    .foregroundStyle(ShibaTheme.blue)
                                    .textSelection(.enabled)
                                HStack(spacing: 8) {
                                    ShibaChip(title: "複製連結", selected: false) {
                                        UIPasteboard.general.string = gofileLink
                                        alertText = "連結已複製。"
                                    }
                                    ShibaChip(title: "分享連結", selected: false) {
                                        shareItems = [gofileLink]
                                        showShareSheet = true
                                    }
                                }
                            }
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .shibaCard()
                        }

                        if !failures.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                Label("部分檔案上傳失敗", systemImage: "exclamationmark.triangle.fill")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(ShibaTheme.orange)
                                ForEach(failures) { failure in
                                    Text("・\(failure.fileName)：\(failure.reason)")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                ShibaPrimaryButton(title: "只重試失敗的 \(failures.count) 個檔案",
                                                   systemImage: "arrow.clockwise",
                                                   color: ShibaTheme.orange,
                                                   enabled: !uploading) {
                                    retryFailures()
                                }
                            }
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .shibaCard()
                        }
                    }
                    .padding(16)
                }

                VStack(spacing: 10) {
                    if uploading {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text(uploadProgress).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    ShibaPrimaryButton(title: "分享已選版本（ZIP）", systemImage: "square.and.arrow.up",
                                       enabled: !selected.isEmpty && !uploading) {
                        shareZip(versions: RouteExport.Version.allCases.filter { selected.contains($0) },
                                 zipName: RouteExport.selectedZipFileName(routeName: route.name))
                    }
                    ShibaPrimaryButton(title: "一鍵全部打包（9 個版本 ZIP）", systemImage: "archivebox.fill",
                                       enabled: !uploading) {
                        shareZip(versions: RouteExport.Version.allCases,
                                 zipName: RouteExport.zipFileName(routeName: route.name))
                    }
                    ShibaPrimaryButton(title: selected.isEmpty
                                       ? "☁️ 上傳到 Gofile 取得連結（全部 9 個）"
                                       : "☁️ 上傳到 Gofile 取得連結（已選 \(selected.count) 個）",
                                       systemImage: "cloud.fill",
                                       color: ShibaTheme.green,
                                       enabled: !uploading) {
                        uploadToGofile()
                    }
                }
                .padding(16)
                .background(ShibaTheme.background)
            }
            .background(ShibaTheme.background.ignoresSafeArea())
            .navigationTitle("分享路線")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
        .presentationDetents([.large])
        .sheet(isPresented: $showShareSheet) {
            ActivityShareSheet(items: shareItems)
        }
        .alert("ShiBaGPS", isPresented: Binding(
            get: { alertText != nil },
            set: { if !$0 { alertText = nil } }
        )) {
            Button("好", role: .cancel) { alertText = nil }
        } message: {
            Text(alertText ?? "")
        }
    }

    private func shareZip(versions: [RouteExport.Version], zipName: String) {
        let files = RouteExport.exportFiles(routeName: route.name,
                                            points: route.coordinates, versions: versions)
        let data = ZipWriter.zipData(files: files.map { (name: $0.fileName, data: $0.data) })
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(zipName)
        do {
            try data.write(to: url, options: .atomic)
            shareItems = [url]
            showShareSheet = true
        } catch {
            alertText = "打包失敗：\(error.localizedDescription)"
        }
    }

    private func uploadToGofile() {
        let versions = selected.isEmpty
            ? RouteExport.Version.allCases
            : RouteExport.Version.allCases.filter { selected.contains($0) }
        let files = RouteExport.exportFiles(routeName: route.name,
                                            points: route.coordinates, versions: versions)
            .map { GofileUpload.FileToUpload(fileName: $0.fileName, data: $0.data) }
        runUpload(files: files)
    }

    private func retryFailures() {
        let names = Set(failures.map(\.fileName))
        let files = RouteExport.exportFiles(routeName: route.name,
                                            points: route.coordinates,
                                            versions: RouteExport.Version.allCases)
            .filter { names.contains($0.fileName) }
            .map { GofileUpload.FileToUpload(fileName: $0.fileName, data: $0.data) }
        runUpload(files: files)
    }

    private func runUpload(files: [GofileUpload.FileToUpload]) {
        uploading = true
        failures = []
        uploadProgress = "準備上傳…"
        Task {
            let result = await GofileUpload.uploadBatch(files: files) { done, total, name in
                Task { @MainActor in
                    uploadProgress = "上傳中 \(done)/\(total)：\(name)"
                }
            }
            await MainActor.run {
                uploading = false
                uploadProgress = ""
                if let link = result.downloadPage { gofileLink = link }
                failures = result.failures
                if result.failures.isEmpty, result.downloadPage != nil {
                    alertText = "上傳完成，共 \(result.succeeded.count) 個檔案，連結在下方。"
                } else if result.downloadPage == nil {
                    alertText = "上傳失敗，請檢查網路後重試。"
                }
            }
        }
    }
}

/// iOS 系統分享表單。
struct ActivityShareSheet: UIViewControllerRepresentable {
    var items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
