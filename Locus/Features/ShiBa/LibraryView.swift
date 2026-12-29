import CoreLocation
import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @EnvironmentObject private var session: SpoofSession
    @EnvironmentObject private var pairing: PairingStore
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var runner: RouteRunner
    @EnvironmentObject private var auth: AuthManager
    @EnvironmentObject private var field: FieldRegistryClient

    @AppStorage("shiba.sortMode") private var sortModeRaw: String = ShibaSortMode.pinnedFirst.rawValue

    @State private var subTab = "routes" // footprints / routes
    @State private var searchText = ""
    @State private var selectedTag: String? = nil
    @State private var multiSelect = false
    @State private var selectedIDs: Set<UUID> = []

    @State private var showImporter = false
    @State private var showFolderImporter = false
    @State private var pendingDuplicate: ImportBundle?
    @State private var showPasteSheet = false
    @State private var showAddFootprint = false
    @State private var showNewTag = false
    @State private var newTagName = ""
    @State private var tagToRename: String?
    @State private var renameTagText = ""
    @State private var executeRoute: ShibaRoute?
    @State private var editRoute: ShibaRoute?
    @State private var editFootprint: ShibaFootprint?
    @State private var tagRoute: ShibaRoute?
    @State private var shareRoute: ShibaRoute?
    @State private var showBatchTag = false
    @State private var alertText: String?

    private var sortMode: ShibaSortMode { ShibaSortMode(rawValue: sortModeRaw) ?? .pinnedFirst }
    private var isRoutes: Bool { subTab == "routes" }
    private var isHistory: Bool { subTab == "history" }

    private var filteredRoutes: [ShibaRoute] {
        var list = library.routes
        if let selectedTag {
            list = list.filter { $0.tags.contains(selectedTag) }
        }
        if !searchText.isEmpty {
            list = list.filter { $0.name.localizedCaseInsensitiveContains(searchText) }
        }
        return library.sortedRoutes(list, mode: sortMode)
    }

    private var filteredFootprints: [ShibaFootprint] {
        var list = library.footprints
        if !searchText.isEmpty {
            list = list.filter { $0.name.localizedCaseInsensitiveContains(searchText) }
        }
        return library.sortedFootprints(list, mode: sortMode)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 10) {
                header
                if auth.isLoggedIn, !field.freshRecords.isEmpty {
                    freshFieldBanner
                }
                subTabBar
                if isRoutes { tagBar }
                toolbarRow
                contentList
                if multiSelect { multiSelectBar }
            }
            .padding(.horizontal, 14)
            .padding(.top, 8)
            .background(ShibaTheme.background.ignoresSafeArea())
            .navigationBarHidden(true)
        }
        .fileImporter(isPresented: $showImporter,
                      allowedContentTypes: [.xml, .data, .plainText, .json, .zip],
                      allowsMultipleSelection: false) { result in
            handleImport(result)
        }
        .fileImporter(isPresented: $showFolderImporter,
                      allowedContentTypes: [.folder],
                      allowsMultipleSelection: false) { result in
            handleFolderImport(result)
        }
        .confirmationDialog("重複匯入提醒", isPresented: Binding(
            get: { pendingDuplicate != nil },
            set: { if !$0 { pendingDuplicate = nil } }
        ), titleVisibility: .visible) {
            Button("仍要匯入") {
                if let bundle = pendingDuplicate { applyImport(bundle, force: true) }
                pendingDuplicate = nil
            }
            Button("取消", role: .cancel) { pendingDuplicate = nil }
        } message: {
            Text("這條路線已存在（名稱與點位相同），仍要再匯入一份嗎？")
        }
        .sheet(isPresented: $showPasteSheet) { pasteSheet }
        .sheet(isPresented: $showAddFootprint) { addFootprintSheet }
        .sheet(item: $executeRoute) { route in
            ExecuteRouteSheet(routeName: route.name, points: route.coordinates) {
                library.markRouteUsed(route.id)
            }
        }
        .sheet(item: $editRoute) { route in
            EditRouteSheet(route: route)
        }
        .sheet(item: $editFootprint) { footprint in
            EditFootprintSheet(footprint: footprint)
        }
        .sheet(item: $tagRoute) { route in
            TagAssignSheet(route: route)
        }
        .sheet(item: $shareRoute) { route in
            ShareRouteSheet(route: route)
        }
        .sheet(isPresented: $showBatchTag) {
            BatchTagSheet(routeIDs: selectedIDs) {
                selectedIDs.removeAll()
                multiSelect = false
            }
        }
        .alert("新增標籤分類", isPresented: $showNewTag) {
            TextField("分類名稱", text: $newTagName)
            Button("新增") {
                library.addTag(newTagName)
                newTagName = ""
            }
            Button("取消", role: .cancel) { newTagName = "" }
        }
        .alert("重新命名分類", isPresented: Binding(
            get: { tagToRename != nil },
            set: { if !$0 { tagToRename = nil } }
        )) {
            TextField("分類名稱", text: $renameTagText)
            Button("儲存") {
                if let old = tagToRename {
                    library.renameTag(old, to: renameTagText)
                    if selectedTag == old { selectedTag = renameTagText }
                }
                tagToRename = nil
            }
            Button("刪除分類", role: .destructive) {
                if let old = tagToRename {
                    library.deleteTag(old)
                    if selectedTag == old { selectedTag = nil }
                }
                tagToRename = nil
            }
            Button("取消", role: .cancel) { tagToRename = nil }
        } message: {
            Text("長按標籤可改名或刪除分類。")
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

    private var freshFieldBanner: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("🌸 新花區（已全開 1 小時內）").font(.headline).foregroundStyle(ShibaTheme.navy)
            ForEach(field.freshRecords) { record in
                HStack(spacing: 8) {
                    Text("\(record.route)｜\(record.flower)")
                        .font(.subheadline).lineLimit(1)
                    Spacer()
                    if let expires = record.expires {
                        let remaining = max(0, Int(expires.timeIntervalSinceNow / 60))
                        Text("剩 \(remaining / 60):\(String(format: "%02d", remaining % 60))")
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    Button("▶ 執行") {
                        if let route = library.routes.first(where: {
                            FieldRegistryClient.identify(
                                name: $0.name, points: $0.coordinates,
                                isSuper: auth.isSuper)?.route == record.route
                        }) {
                            executeRoute = route
                        } else {
                            alertText = "路徑庫裡找不到「\(record.route)」，請先匯入這條路線。"
                        }
                    }
                    .font(.subheadline.weight(.bold))
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .shibaCard()
        .task { await field.pollIfNeeded() }
    }

    // MARK: - 頁首

    private var header: some View {
        HStack(spacing: 8) {
            Text("路徑庫")
                .font(.title2.bold())
                .foregroundStyle(ShibaTheme.navy)
            Spacer()
            if isRoutes {
                headerButton("匯入路線", icon: "square.and.arrow.down") { showImporter = true }
                headerButton("匯入資料夾", icon: "folder") { showFolderImporter = true }
                headerButton("貼上座標", icon: "doc.on.clipboard") { showPasteSheet = true }
            } else if isHistory {
                headerButton("清空紀錄", icon: "trash") {
                    library.teleportHistory = []
                    for route in library.routes where route.lastUsedAt != nil {
                        var updated = route
                        updated.lastUsedAt = nil
                        library.updateRoute(updated)
                    }
                }
            } else {
                headerButton("新增腳印", icon: "plus.circle") { showAddFootprint = true }
            }
        }
    }

    private func headerButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                Text(title).font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(ShibaTheme.blue))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var subTabBar: some View {
        HStack(spacing: 0) {
            subTabButton(title: "👣 腳印", value: "footprints")
            subTabButton(title: "🛣 路線", value: "routes")
            subTabButton(title: "🕘 紀錄", value: "history")
        }
        .padding(4)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(ShibaTheme.card))
    }

    private func subTabButton(title: String, value: String) -> some View {
        Button {
            subTab = value
            multiSelect = false
            selectedIDs.removeAll()
        } label: {
            Text(title)
                .font(.subheadline.weight(subTab == value ? .bold : .regular))
                .foregroundStyle(subTab == value ? .white : ShibaTheme.navy)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(subTab == value ? ShibaTheme.blue : Color.clear))
                .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var tagBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ShibaChip(title: "全部", selected: selectedTag == nil) { selectedTag = nil }
                ForEach(library.tags, id: \.self) { tag in
                    ShibaChip(title: "#\(tag)", selected: selectedTag == tag) {
                        selectedTag = selectedTag == tag ? nil : tag
                    }
                    .onLongPressGesture {
                        renameTagText = tag
                        tagToRename = tag
                    }
                }
                Button {
                    showNewTag = true
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "plus")
                        Text("新增分類").font(.subheadline)
                    }
                    .foregroundStyle(ShibaTheme.blue)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(Capsule().stroke(ShibaTheme.blue.opacity(0.5), lineWidth: 1))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(.vertical, 2)
        }
    }

    private var toolbarRow: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("搜尋名稱", text: $searchText)
                    .autocorrectionDisabled()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 12).fill(ShibaTheme.card))

            Menu {
                ForEach(ShibaSortMode.allCases) { mode in
                    Button {
                        sortModeRaw = mode.rawValue
                    } label: {
                        if sortMode == mode {
                            Label(mode.title, systemImage: "checkmark")
                        } else {
                            Text(mode.title)
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.up.arrow.down")
                    Text("排序").font(.subheadline.weight(.semibold))
                }
                .foregroundStyle(ShibaTheme.navy)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(RoundedRectangle(cornerRadius: 12).fill(ShibaTheme.card))
                .contentShape(RoundedRectangle(cornerRadius: 12))
            }

            Button {
                multiSelect.toggle()
                selectedIDs.removeAll()
            } label: {
                Text(multiSelect ? "取消" : "多選")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(multiSelect ? .white : ShibaTheme.navy)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(RoundedRectangle(cornerRadius: 12)
                        .fill(multiSelect ? ShibaTheme.blue : ShibaTheme.card))
                    .contentShape(RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - 清單

    @ViewBuilder
    private var contentList: some View {
        if isHistory {
            historyList
        } else if isRoutes {
            if filteredRoutes.isEmpty {
                emptyState(icon: "road.lanes",
                           title: "還沒有路線",
                           detail: "按上方「匯入路線」讀取 GPX，或「貼上座標」建立路線；也可以在首頁畫好點位後保存。")
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(filteredRoutes) { route in
                            routeCard(route)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        } else {
            if filteredFootprints.isEmpty {
                emptyState(icon: "pawprint",
                           title: "還沒有腳印",
                           detail: "在首頁輸入座標後按「存入腳印」，或按上方「新增腳印」。")
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(filteredFootprints) { footprint in
                            footprintCard(footprint)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
    }

    private func emptyState(icon: String, title: String, detail: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 40)).foregroundStyle(ShibaTheme.blue.opacity(0.6))
            Text(title).font(.headline).foregroundStyle(ShibaTheme.navy)
            Text(detail).font(.subheadline).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }

    private func selectCircle(id: UUID) -> some View {
        Button {
            if selectedIDs.contains(id) { selectedIDs.remove(id) } else { selectedIDs.insert(id) }
        } label: {
            Image(systemName: selectedIDs.contains(id) ? "checkmark.circle.fill" : "circle")
                .font(.title3)
                .foregroundStyle(selectedIDs.contains(id) ? ShibaTheme.blue : .secondary)
        }
        .buttonStyle(.plain)
    }

    private func routeCard(_ route: ShibaRoute) -> some View {
        HStack(alignment: .top, spacing: 10) {
            if multiSelect { selectCircle(id: route.id) }
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    if route.pinned {
                        Image(systemName: "pin.fill").font(.caption).foregroundStyle(ShibaTheme.orange)
                    }
                    Text(route.name)
                        .font(.headline)
                        .foregroundStyle(ShibaTheme.navy)
                        .lineLimit(2)
                }
                Text("\(route.points.count) 個點位")
                    .font(.caption).foregroundStyle(.secondary)
                if !route.tags.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(route.tags, id: \.self) { tag in
                            Text("#\(tag)")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(ShibaTheme.blue)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(ShibaTheme.blueSoft))
                        }
                    }
                }
                HStack(spacing: 8) {
                    Button {
                        executeRoute = route
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "play.fill")
                            Text("執行").font(.subheadline.weight(.bold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(ShibaTheme.blue))
                        .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    cardIcon(route.pinned ? "pin.slash" : "pin") {
                        var updated = route
                        updated.pinned.toggle()
                        library.updateRoute(updated)
                    }
                    cardIcon("tag") { tagRoute = route }
                    cardIcon("wand.and.stars") {
                        var updated = route
                        updated.points = LibraryStore.optimizedPoints(route.points)
                        library.updateRoute(updated)
                        alertText = "已最佳化路線「\(route.name)」：第一點固定，點位順序改為閉合迴圈總長最短。"
                    }
                    cardIcon("square.and.arrow.up") { shareRoute = route }
                    cardIcon("pencil") { editRoute = route }
                    cardIcon("trash", tint: ShibaTheme.red) {
                        library.deleteRoutes(ids: [route.id])
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .shibaCard()
        .onTapGesture {
            if multiSelect {
                if selectedIDs.contains(route.id) { selectedIDs.remove(route.id) } else { selectedIDs.insert(route.id) }
            }
        }
    }

    private func footprintCard(_ footprint: ShibaFootprint) -> some View {
        HStack(alignment: .top, spacing: 10) {
            if multiSelect { selectCircle(id: footprint.id) }
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    if footprint.pinned {
                        Image(systemName: "pin.fill").font(.caption).foregroundStyle(ShibaTheme.orange)
                    }
                    Text(footprint.name)
                        .font(.headline)
                        .foregroundStyle(ShibaTheme.navy)
                        .lineLimit(2)
                }
                Text(formatCoordinate(footprint.latitude, footprint.longitude))
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    Button {
                        runner.stop()
                        session.teleport(to: footprint.coordinate, pairing: pairing)
                        library.markFootprintUsed(footprint.id)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "paperplane.fill")
                            Text("瞬移").font(.subheadline.weight(.bold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(ShibaTheme.blue))
                        .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    cardIcon(footprint.pinned ? "pin.slash" : "pin") {
                        var updated = footprint
                        updated.pinned.toggle()
                        library.updateFootprint(updated)
                    }
                    ShareLink(item: formatCoordinate(footprint.latitude, footprint.longitude)) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(ShibaTheme.navy)
                            .frame(width: 36, height: 36)
                            .background(Circle().fill(ShibaTheme.background))
                            .contentShape(Circle())
                    }
                    cardIcon("pencil") { editFootprint = footprint }
                    cardIcon("trash", tint: ShibaTheme.red) {
                        library.deleteFootprints(ids: [footprint.id])
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .shibaCard()
        .onTapGesture {
            if multiSelect {
                if selectedIDs.contains(footprint.id) { selectedIDs.remove(footprint.id) } else { selectedIDs.insert(footprint.id) }
            }
        }
    }

    private func cardIcon(_ icon: String, tint: Color = ShibaTheme.navy, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 36, height: 36)
                .background(Circle().fill(ShibaTheme.background))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
    }

    private var multiSelectBar: some View {
        HStack(spacing: 10) {
            Text("已選 \(selectedIDs.count) 項")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(ShibaTheme.navy)
            Spacer()
            if isRoutes {
                Button("加入標籤") { showBatchTag = true }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(ShibaTheme.blue)
                    .disabled(selectedIDs.isEmpty)
            }
            Button("批次刪除", role: .destructive) {
                if isRoutes {
                    library.deleteRoutes(ids: selectedIDs)
                } else {
                    library.deleteFootprints(ids: selectedIDs)
                }
                selectedIDs.removeAll()
                multiSelect = false
            }
            .font(.subheadline.weight(.semibold))
            .disabled(selectedIDs.isEmpty)
        }
        .padding(12)
        .shibaCard()
    }

    // MARK: - 匯入與貼上

    private var historyList: some View {
        let recentRoutes = library.routes
            .filter { $0.lastUsedAt != nil }
            .sorted { ($0.lastUsedAt ?? .distantPast) > ($1.lastUsedAt ?? .distantPast) }
            .prefix(100)
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                Text("👣 最近瞬移（上限 100）").font(.headline).foregroundStyle(ShibaTheme.navy)
                if library.teleportHistory.isEmpty {
                    Text("還沒有瞬移紀錄。").font(.subheadline).foregroundStyle(.secondary)
                }
                ForEach(library.teleportHistory.prefix(100)) { entry in
                    footprintCard(entry)
                }
                Text("🛣 最近執行路線（上限 100）").font(.headline).foregroundStyle(ShibaTheme.navy)
                if recentRoutes.isEmpty {
                    Text("還沒有執行紀錄。").font(.subheadline).foregroundStyle(.secondary)
                }
                ForEach(Array(recentRoutes)) { route in
                    routeCard(route)
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func applyImport(_ bundle: ImportBundle, force: Bool = false) {
        var routes = bundle.routes
        if force {
            for route in routes { library.addRoute(name: route.name, points: route.points) }
            alertText = "已匯入 \(routes.count) 條路線。"
            return
        }
        let addedRoutes = library.mergeImportedRoutes(routes)
        let addedFootprints = library.mergeImportedFootprints(bundle.footprints)
        alertText = "匯入完成：新增 \(addedRoutes) 條路線、\(addedFootprints) 個腳印（重複的自動略過並補標籤）。"
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url),
                  let bundle = ExternalImport.parse(data: data, fileName: url.lastPathComponent)
            else {
                alertText = "匯入失敗：無法解析這個檔案（支援 GPX、易移備份、AutoFarm .route.json／備份 ZIP）。"
                return
            }
            if bundle.routes.count == 1, bundle.footprints.isEmpty,
               let route = bundle.routes.first,
               library.isDuplicateRoute(name: route.name, points: route.points) {
                pendingDuplicate = bundle
                return
            }
            applyImport(bundle)
        case .failure(let error):
            alertText = "匯入失敗：\(error.localizedDescription)"
        }
    }

    /// 資料夾遞迴匯入 GPX：資料夾名即標籤、路線名=檔名（去副檔名）。
    private func handleFolderImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let root = urls.first else { return }
            let accessing = root.startAccessingSecurityScopedResource()
            defer { if accessing { root.stopAccessingSecurityScopedResource() } }
            var imported: [ShibaRoute] = []
            let enumerator = FileManager.default.enumerator(
                at: root, includingPropertiesForKeys: [.isRegularFileKey])
            while let fileURL = enumerator?.nextObject() as? URL {
                guard fileURL.pathExtension.lowercased() == "gpx",
                      let data = try? Data(contentsOf: fileURL) else { continue }
                let coords = ExternalImport.parseGPXText(String(decoding: data, as: UTF8.self))
                guard !coords.isEmpty else { continue }
                var route = ShibaRoute(
                    name: fileURL.deletingPathExtension().lastPathComponent,
                    points: coords.map { ShibaCoord($0) })
                let folderName = fileURL.deletingLastPathComponent().lastPathComponent
                if folderName != root.lastPathComponent {
                    route.tags = [folderName]
                } else {
                    route.tags = [root.lastPathComponent]
                }
                imported.append(route)
            }
            guard !imported.isEmpty else {
                alertText = "資料夾裡沒有可匯入的 GPX 路線。"
                return
            }
            let added = library.mergeImportedRoutes(imported)
            alertText = "資料夾匯入完成：共 \(imported.count) 條 GPX，新增 \(added) 條（資料夾名已加為標籤）。"
        case .failure(let error):
            alertText = "匯入失敗：\(error.localizedDescription)"
        }
    }

    private func gpxFileURL(for route: ShibaRoute) -> URL {
        let safeName = route.name.replacingOccurrences(of: "/", with: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(safeName).gpx")
        let text = GPXCodec.export(route.coordinates, name: route.name)
        try? text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private var pasteSheet: some View {
        PasteRouteSheet { name, coords in
            library.addRoute(name: name, points: coords.map { ShibaCoord($0) })
        }
    }

    private var addFootprintSheet: some View {
        AddFootprintSheet { name, coord in
            library.addFootprint(name: name, coordinate: coord)
        }
    }
}

// MARK: - 子彈窗

struct PasteRouteSheet: View {
    var onSave: (String, [CLLocationCoordinate2D]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var text = ""
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                TextField("路線名稱", text: $name)
                    .padding(.horizontal, 12).padding(.vertical, 11)
                    .background(RoundedRectangle(cornerRadius: 12).fill(ShibaTheme.card))
                Text("一行一組座標，格式：緯度, 經度")
                    .font(.caption).foregroundStyle(.secondary)
                TextEditor(text: $text)
                    .frame(minHeight: 180)
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 12).fill(ShibaTheme.card))
                if let errorText {
                    Text(errorText).font(.subheadline).foregroundStyle(ShibaTheme.red)
                }
                ShibaPrimaryButton(title: "保存路線", systemImage: "square.and.arrow.down.fill") {
                    let coords = CoordinateParser.parseLines(text)
                    guard coords.count >= 2 else {
                        errorText = "至少需要 2 組有效座標。"
                        return
                    }
                    let finalName = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    onSave(finalName.isEmpty ? "貼上路線（\(coords.count) 點）" : finalName, coords)
                    dismiss()
                }
                Spacer()
            }
            .padding(16)
            .background(ShibaTheme.background.ignoresSafeArea())
            .navigationTitle("貼上座標")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("貼上") {
                        if let clip = UIPasteboard.general.string { text = clip }
                    }
                }
            }
        }
        .presentationDetents([.large])
    }
}

struct AddFootprintSheet: View {
    var onSave: (String, CLLocationCoordinate2D) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var coordinateText = ""
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                TextField("腳印名稱", text: $name)
                    .padding(.horizontal, 12).padding(.vertical, 11)
                    .background(RoundedRectangle(cornerRadius: 12).fill(ShibaTheme.card))
                TextField("座標（緯度, 經度）", text: $coordinateText)
                    .keyboardType(.numbersAndPunctuation)
                    .autocorrectionDisabled()
                    .padding(.horizontal, 12).padding(.vertical, 11)
                    .background(RoundedRectangle(cornerRadius: 12).fill(ShibaTheme.card))
                if let errorText {
                    Text(errorText).font(.subheadline).foregroundStyle(ShibaTheme.red)
                }
                ShibaPrimaryButton(title: "保存腳印", systemImage: "pawprint.fill") {
                    guard let coord = CoordinateParser.parseOne(coordinateText) else {
                        errorText = "座標格式不正確，請輸入「緯度, 經度」。"
                        return
                    }
                    let finalName = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    onSave(finalName.isEmpty ? formatCoordinate(coord.latitude, coord.longitude) : finalName, coord)
                    dismiss()
                }
                Spacer()
            }
            .padding(16)
            .background(ShibaTheme.background.ignoresSafeArea())
            .navigationTitle("新增腳印")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
        .presentationDetents([.height(340)])
    }
}

struct EditRouteSheet: View {
    var route: ShibaRoute
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var points: [ShibaCoord] = []
    @State private var newCoordinateText = ""

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                TextField("路線名稱", text: $name)
                    .padding(.horizontal, 12).padding(.vertical, 11)
                    .background(RoundedRectangle(cornerRadius: 12).fill(ShibaTheme.card))
                List {
                    ForEach(Array(points.enumerated()), id: \.element.id) { index, point in
                        HStack(spacing: 10) {
                            Text("\(index + 1)")
                                .font(.caption.bold()).foregroundStyle(.white)
                                .frame(width: 24, height: 24)
                                .background(Circle().fill(ShibaTheme.blue))
                            Text(formatCoordinate(point.latitude, point.longitude))
                                .font(.subheadline.monospacedDigit())
                            Spacer()
                            Image(systemName: "line.3.horizontal").foregroundStyle(.secondary)
                        }
                    }
                    .onMove { source, destination in
                        points.move(fromOffsets: source, toOffset: destination)
                    }
                    .onDelete { offsets in
                        points.remove(atOffsets: offsets)
                    }
                }
                .environment(\.editMode, .constant(.active))
                .clipShape(RoundedRectangle(cornerRadius: 14))
                HStack(spacing: 8) {
                    TextField("新增點位座標（緯度, 經度）", text: $newCoordinateText)
                        .keyboardType(.numbersAndPunctuation)
                        .autocorrectionDisabled()
                        .padding(.horizontal, 12).padding(.vertical, 10)
                        .background(RoundedRectangle(cornerRadius: 12).fill(ShibaTheme.card))
                    Button("加入") {
                        if let coord = CoordinateParser.parseOne(newCoordinateText) {
                            points.append(ShibaCoord(coord))
                            newCoordinateText = ""
                        }
                    }
                    .font(.headline).foregroundStyle(ShibaTheme.blue)
                }
                ShibaPrimaryButton(title: "儲存變更", systemImage: "checkmark.circle.fill",
                                   enabled: points.count >= 2 && !name.trimmingCharacters(in: .whitespaces).isEmpty) {
                    var updated = route
                    updated.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    updated.points = points
                    library.updateRoute(updated)
                    dismiss()
                }
            }
            .padding(16)
            .background(ShibaTheme.background.ignoresSafeArea())
            .navigationTitle("編輯路線座標")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            .onAppear {
                name = route.name
                points = route.points
            }
        }
        .presentationDetents([.large])
    }
}

struct EditFootprintSheet: View {
    var footprint: ShibaFootprint
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var coordinateText = ""
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                TextField("腳印名稱", text: $name)
                    .padding(.horizontal, 12).padding(.vertical, 11)
                    .background(RoundedRectangle(cornerRadius: 12).fill(ShibaTheme.card))
                TextField("座標（緯度, 經度）", text: $coordinateText)
                    .keyboardType(.numbersAndPunctuation)
                    .autocorrectionDisabled()
                    .padding(.horizontal, 12).padding(.vertical, 11)
                    .background(RoundedRectangle(cornerRadius: 12).fill(ShibaTheme.card))
                if let errorText {
                    Text(errorText).font(.subheadline).foregroundStyle(ShibaTheme.red)
                }
                ShibaPrimaryButton(title: "儲存變更", systemImage: "checkmark.circle.fill") {
                    guard let coord = CoordinateParser.parseOne(coordinateText) else {
                        errorText = "座標格式不正確。"
                        return
                    }
                    var updated = footprint
                    updated.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    updated.latitude = coord.latitude
                    updated.longitude = coord.longitude
                    library.updateFootprint(updated)
                    dismiss()
                }
                Spacer()
            }
            .padding(16)
            .background(ShibaTheme.background.ignoresSafeArea())
            .navigationTitle("編輯腳印")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            .onAppear {
                name = footprint.name
                coordinateText = formatCoordinate(footprint.latitude, footprint.longitude)
            }
        }
        .presentationDetents([.height(340)])
    }
}

struct TagAssignSheet: View {
    var route: ShibaRoute
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<String> = []
    @State private var newTag = ""

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                if library.tags.isEmpty {
                    Text("還沒有標籤分類，先在下方新增。")
                        .font(.subheadline).foregroundStyle(.secondary)
                } else {
                    FlowChips(tags: library.tags, selected: selected) { tag in
                        if selected.contains(tag) { selected.remove(tag) } else { selected.insert(tag) }
                    }
                }
                HStack(spacing: 8) {
                    TextField("新增分類名稱", text: $newTag)
                        .padding(.horizontal, 12).padding(.vertical, 10)
                        .background(RoundedRectangle(cornerRadius: 12).fill(ShibaTheme.card))
                    Button("新增") {
                        let trimmed = newTag.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty {
                            library.addTag(trimmed)
                            selected.insert(trimmed)
                            newTag = ""
                        }
                    }
                    .font(.headline).foregroundStyle(ShibaTheme.blue)
                }
                ShibaPrimaryButton(title: "套用標籤", systemImage: "tag.fill") {
                    var updated = route
                    updated.tags = library.tags.filter { selected.contains($0) }
                    library.updateRoute(updated)
                    dismiss()
                }
                Spacer()
            }
            .padding(16)
            .background(ShibaTheme.background.ignoresSafeArea())
            .navigationTitle("標籤分類")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            .onAppear { selected = Set(route.tags) }
        }
        .presentationDetents([.medium])
    }
}

struct BatchTagSheet: View {
    var routeIDs: Set<UUID>
    var onDone: () -> Void
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<String> = []

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                Text("將標籤加入已選的 \(routeIDs.count) 條路線（原有標籤保留）。")
                    .font(.subheadline).foregroundStyle(.secondary)
                if library.tags.isEmpty {
                    Text("還沒有標籤分類，請先在路徑庫上方新增分類。")
                        .font(.subheadline).foregroundStyle(.secondary)
                } else {
                    FlowChips(tags: library.tags, selected: selected) { tag in
                        if selected.contains(tag) { selected.remove(tag) } else { selected.insert(tag) }
                    }
                }
                ShibaPrimaryButton(title: "加入標籤", systemImage: "tag.fill",
                                   enabled: !selected.isEmpty) {
                    for route in library.routes where routeIDs.contains(route.id) {
                        var updated = route
                        for tag in selected where !updated.tags.contains(tag) {
                            updated.tags.append(tag)
                        }
                        library.updateRoute(updated)
                    }
                    onDone()
                    dismiss()
                }
                Spacer()
            }
            .padding(16)
            .background(ShibaTheme.background.ignoresSafeArea())
            .navigationTitle("批次加入標籤")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
    }
}

struct FlowChips: View {
    var tags: [String]
    var selected: Set<String>
    var onTap: (String) -> Void

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 90), alignment: .leading)], alignment: .leading, spacing: 8) {
            ForEach(tags, id: \.self) { tag in
                ShibaChip(title: "#\(tag)", selected: selected.contains(tag)) {
                    onTap(tag)
                }
            }
        }
    }
}
