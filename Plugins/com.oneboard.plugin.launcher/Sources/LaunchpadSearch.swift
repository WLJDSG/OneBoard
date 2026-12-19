import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum LaunchpadCategory: CaseIterable {
    case all, directories, files, documents, images, videos, audio, archives
    var title: String {
        switch self {
        case .all: L10n.tr("全部")
        case .videos: L10n.tr("视频")
        case .audio: L10n.tr("音频")
        case .archives: L10n.tr("压缩包")
        case .files: L10n.tr("文件")
        case .images: L10n.tr("图片")
        case .documents: L10n.tr("文稿")
        case .directories: L10n.tr("文件夹")
        }
    }
    func includes(_ entry: SpotlightFileEntry) -> Bool {
        if self == .all { return true }
        if entry.isDirectory { return self == .directories }
        if self == .files { return true }
        let ext = entry.url.pathExtension.lowercased()
        let type = UTType(filenameExtension: ext)
        switch self {
        case .videos: return type?.conforms(to: .movie) == true || ["mkv","webm","avi","mov","mp4","m4v"].contains(ext)
        case .audio: return type?.conforms(to: .audio) == true || ["flac","ogg","opus","mp3","wav","m4a"].contains(ext)
        case .archives: return type?.conforms(to: .archive) == true || ["zip","rar","7z","tar","gz","bz2","xz"].contains(ext)
        case .images: return type?.conforms(to: .image) == true
        case .documents: return type?.conforms(to: .text) == true ||
            ["pdf","doc","docx","xls","xlsx","ppt","pptx","pages","key","numbers","odt","rtf"].contains(ext)
        default: return false
        }
    }
}

enum LaunchpadHit: Identifiable {
    case item(LaunchpadItem), action(CommandPaletteItem, String), file(SpotlightFileEntry)
    var id: String {
        switch self {
        case .item(let i): i.id
        case .action(_, let id): id
        case .file(let e): "file:" + e.id
        }
    }
}

extension LaunchpadViewModel {
    var visiblePrimary: [LaunchpadHit] {
        expandedMatches ? matches : Array(matches.prefix(listMode ? 4 : columns))
    }
    var visibleFiles: [LaunchpadHit] {
        return fileHits.filter { if case .file(let e) = $0 { return category.includes(e) }; return false }
    }
    var displayedHits: [LaunchpadHit] { visiblePrimary + visibleFiles }

    func stopSearch() {
        if expandedMatches { expandedMatches = false }
        fileTask?.cancel()
        fileTask = nil
        fileService?.cancel()
        if findingFiles { findingFiles = false }
        if !fileHits.isEmpty { fileHits = [] }
        if !matches.isEmpty { matches = [] }
    }

    func syncSelectionForSearchQuery() {
        stopSearch()
        if !selectedIDs.isEmpty { selectedIDs = [] }
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { category = .all; selectedItemID = nil; return }
        if providers == nil { providers = CommandPaletteProviders(appIndex: appIndex, store: store) }
        let close: @MainActor () -> Void = { [weak self] in self?.onDismiss?() }
        var actions = providers?.buildOneBoardActionItems(query: q, usage: [:], dismissPalette: close, openLaunchpad: {}) ?? []
        actions += CommandPaletteProviders.systemSettingsItems(query: q, dismissPalette: close)
        var ranked: [(Double, LaunchpadHit)] = actions.filter { $0.id != "action:launchpad" }.map { ($0.score, .action($0, $0.id)) }
        for app in appIndex.apps where !layoutState.hiddenBundleIDs.contains(app.bundleID) {
            var entries = [app.searchEntry, app.englishSearchEntry]
            if let name = layoutState.aliases?[app.bundleID] { entries.append(SearchIndexEntry(text: name)) }
            let score = FuzzyPinyinMatcher.matchScore(query: q, against: entries)
            if score > 0 { ranked.append((score, .item(.app(bundleID: app.bundleID)))) }
        }
        matches = ranked.sorted { $0.0 > $1.0 }.prefix(60).map(\.1)
        selectedItemID = visiblePrimary.first?.id
        let parsed = SpotlightFileSearchService.parseFileQuery(q)
        guard LauncherDefaultsKeys.isFeatureEnabled(LauncherDefaultsKeys.fileSearchEnabled), parsed.shouldSearch else {
            return
        }
        findingFiles = true
        fileTask = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 150_000_000) } catch { return }
            let scopes = await CommandPaletteViewModel.fileSearchScopes()
            guard !Task.isCancelled, let self else { return }
            if self.fileService == nil { self.fileService = SpotlightFileSearchService() }
            self.fileService?.search(parsed: parsed, scopes: scopes, limit: 48) { [weak self] files in
                guard let self, self.findingFiles, self.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines) == q else { return }
                self.fileHits = files.map(LaunchpadHit.file)
                self.findingFiles = false
                if self.selectedItemID == nil { self.selectedItemID = self.displayedHits.first?.id }
            }
        }
    }

    func activate(_ hit: LaunchpadHit) {
        switch hit {
        case .item(.app(let id)): launchApp(bundleID: id)
        case .item(.folder(let f)): openFolder(f)
        case .action(let action, _): action.execute()
        case .file(let entry): onDismiss?(); NSWorkspace.shared.open(entry.url)
        }
    }

    func activateNumber(_ number: Int) -> Bool {
        guard numbered, (1...9).contains(number), activeFolder == nil, dialog == nil else { return false }
        let source = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? browsableItems.map(LaunchpadHit.item) : visiblePrimary
        guard source.indices.contains(number - 1) else { return false }
        activate(source[number - 1])
        return true
    }
}

struct LaunchpadNumber: View {
    let number: Int
    var editing = false
    var body: some View {
        Text((editing ? "⌘ " : "") + String(number)).font(.system(size: 12, weight: .medium).monospacedDigit())
            .foregroundStyle(.white).frame(width: editing ? 38 : 22, height: 22)
            .background(.black.opacity(0.52), in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(.white.opacity(0.32)))
            .allowsHitTesting(false)
    }
}

private struct LaunchpadListHighlight: ViewModifier {
    let enabled: Bool
    let selected: Bool
    @State private var hovering = false

    @ViewBuilder func body(content: Content) -> some View {
        if enabled {
            content.contentShape(Rectangle())
                .background(.white.opacity(selected || hovering ? 0.15 : 0), in: RoundedRectangle(cornerRadius: 11))
                .onHover { hovering = $0 }
        } else {
            content
        }
    }
}

struct LaunchpadResults: View {
    @ObservedObject var model: LaunchpadViewModel
    let searching: Bool
    let geometry: LaunchpadGridGeometry
    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: model.listMode ? 14 : 0), count: model.listMode ? 2 : geometry.columns)
    }

    private var leadingInset: CGFloat { model.listMode ? 10 : geometry.firstIconInset }

    private var filters: some View {
        HStack(spacing: 4) {
            Text(L10n.tr("本机文件")).font(.system(size: 14, weight: .semibold))
            Rectangle().fill(.white.opacity(0.28)).frame(width: 1, height: 14).padding(.horizontal, 10)
            ForEach(LaunchpadCategory.allCases, id: \.self) { filter in
                let active = filter == model.category
                Button {
                    model.category = filter
                    if !model.visiblePrimary.contains(where: { $0.id == model.selectedItemID }) {
                        model.selectedItemID = model.displayedHits.first?.id
                    }
                } label: {
                    Text(filter.title).font(.system(size: 13, weight: active ? .semibold : .regular))
                        .foregroundStyle(.white.opacity(active ? 1 : 0.78))
                        .padding(.horizontal, 11).frame(height: 28)
                        .background(.white.opacity(active ? 0.17 : 0), in: Capsule())
                        .contentShape(Capsule())
                }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
            }
            if model.findingFiles { ProgressView().controlSize(.small) }
        }.fixedSize().padding(.vertical, 6)
    }

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if !searching {
                        let columns = model.directoryColumns
                        HStack(alignment: .top, spacing: 48) {
                            ForEach(columns.indices, id: \.self) { c in
                                LazyVStack(alignment: .leading, spacing: 2) {
                                    ForEach(columns[c]) { entry in
                                        if let heading = entry.heading {
                                            HStack(spacing: 12) {
                                                Text(heading).font(.system(size: 15, weight: .semibold))
                                                Rectangle().fill(.white.opacity(0.19)).frame(height: 1)
                                            }.foregroundStyle(.white.opacity(0.7)).padding(.horizontal, 11)
                                                .padding(.top, 12).padding(.bottom, 3)
                                        }
                                        row(.item(entry.item), number: model.numbered && entry.number <= 9 ? entry.number : nil)
                                            .id(entry.id)
                                    }
                                }.frame(maxWidth: .infinity)
                            }
                        }
                    } else {
                        if !model.matches.isEmpty {
                            section(model.visiblePrimary, numbered: true)
                            if model.matches.count > model.visiblePrimary.count {
                                Button(L10n.tr("显示全部")) { model.expandedMatches = true }
                                    .buttonStyle(.plain).padding(.leading, leadingInset)
                            }
                        }
                        if model.findingFiles || !model.fileHits.isEmpty {
                            ScrollView(.horizontal) { filters }
                                .hideAppKitScrollIndicators()
                                .frame(height: 40)
                                .padding(.leading, leadingInset)
                            if !model.findingFiles { section(model.visibleFiles, numbered: false) }
                        } else if model.matches.isEmpty {
                            Text(L10n.tr("没有匹配结果")).foregroundStyle(.secondary).padding(.leading, leadingInset)
                        }
                    }
                }
                .frame(width: model.listMode ? min(1060, geometry.gridWidth) : geometry.gridWidth, alignment: .leading)
                .padding(.top, geometry.topPadding)
                .padding(.bottom, 12)
                .frame(maxWidth: .infinity, minHeight: geometry.containerSize.height, alignment: .top)
                .background {
                    Color.clear.contentShape(Rectangle()).onTapGesture { model.onDismiss?() }
                }
            }.hideAppKitScrollIndicators()
            .onChange(of: model.selectedItemID) { _, id in if let id { reader.scrollTo(id) } }
            .onChange(of: model.currentPage) { _, _ in if let id = model.currentPageItems.first?.id { reader.scrollTo(id, anchor: .top) } }
        }.foregroundStyle(.white)
    }

    @ViewBuilder private func section(_ hits: [LaunchpadHit], numbered: Bool) -> some View {
        if hits.isEmpty {
            Text(L10n.tr("没有匹配结果")).foregroundStyle(.secondary)
                .frame(minHeight: 56).padding(.leading, leadingInset)
        } else {
            LazyVGrid(columns: columns, spacing: model.listMode ? 8 : geometry.rowSpacing) {
                ForEach(Array(hits.enumerated()), id: \.element.id) { i, hit in
                    row(hit, number: numbered && model.numbered && i < 9 ? i + 1 : nil).id(hit.id)
                }
            }
        }
    }

    private func row(_ hit: LaunchpadHit, number: Int?) -> some View {
        let layout = model.listMode ? AnyLayout(HStackLayout(spacing: 14)) : AnyLayout(VStackLayout(spacing: 8))
        let size: CGFloat = model.listMode ? 38 : geometry.iconSize
        return Button { model.activate(hit) } label: {
            layout {
                image(hit).frame(width: size, height: size)
                    .background(.white.opacity(!model.listMode && model.selectedItemID == hit.id ? 0.14 : 0), in: RoundedRectangle(cornerRadius: size * 0.23))
                    .overlay(alignment: .topTrailing) {
                        if !model.listMode, let number { LaunchpadNumber(number: number, editing: model.editingSearch).offset(x: 7, y: -5) }
                    }
                Text(title(hit)).font(.system(size: model.listMode ? 16 : 12.5, weight: .medium)).lineLimit(1).truncationMode(.middle)
                if model.listMode {
                    Spacer()
                    if let number { LaunchpadNumber(number: number, editing: model.editingSearch).opacity(0.8) }
                }
            }.padding(.horizontal, model.listMode ? 10 : 0).padding(.vertical, model.listMode ? 3 : 0)
                .frame(maxWidth: model.listMode ? .infinity : nil, minHeight: model.listMode ? 44 : nil)
                .modifier(LaunchpadListHighlight(enabled: model.listMode, selected: model.selectedItemID == hit.id))
        }.buttonStyle(.plain)
        .contextMenu {
            switch hit {
            case .item(.app(let id)): LaunchpadAppMenu(model: model, id: id)
            case .item(.folder(let f)): LaunchpadFolderMenu(model: model, folder: f)
            case .file(let e):
                Button(L10n.tr("在 Finder 中显示")) { model.onDismiss?(); NSWorkspace.shared.activateFileViewerSelecting([e.url]) }
            case .action: EmptyView()
            }
        }
        .frame(maxWidth: .infinity, minHeight: model.listMode ? 44 : geometry.tileHeight)
    }

    private func title(_ hit: LaunchpadHit) -> String {
        switch hit {
        case .item(.app(let id)): model.displayName(id)
        case .item(.folder(let f)): f.name
        case .action(let a, _): a.title
        case .file(let f): f.displayName
        }
    }

    @ViewBuilder private func image(_ hit: LaunchpadHit) -> some View {
        switch hit {
        case .item(.app(let id)):
            if let icon = model.appIcon(for: id) { Image(nsImage: icon).resizable() }
        case .item(.folder): Image(systemName: "folder.fill").resizable().scaledToFit().foregroundStyle(.cyan)
        case .action(let action, _):
            if case .symbol(let name, _) = action.icon {
                let side = (model.listMode ? 32 : geometry.iconSize) * 0.81
                let wifi = action.id == "system-settings:com.apple.wifi-settings-extension"
                let colors: [Color] = wifi
                    ? [Color(red: 0.22, green: 0.78, blue: 1), Color(red: 0.02, green: 0.36, blue: 0.97)]
                    : action.id.hasPrefix("system-settings:") ? [.gray, Color(white: 0.28)] : [.blue, .indigo]
                Image(systemName: wifi ? "wifi" : name).font(.system(size: side * 0.48, weight: .semibold))
                    .foregroundStyle(.white).frame(width: side, height: side)
                    .background(LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom), in: RoundedRectangle(cornerRadius: side * 0.23))
                    .overlay(RoundedRectangle(cornerRadius: side * 0.23).strokeBorder(.white.opacity(0.23)))
                    .shadow(color: .black.opacity(0.18), radius: 2, y: 2)
            }
        case .file(let file):
            let type: UTType = file.isDirectory ? .folder : UTType(filenameExtension: file.url.pathExtension) ?? .data
            Image(nsImage: NSWorkspace.shared.icon(for: type)).resizable().scaledToFit().help(file.relativePath)
        }
    }
}

extension LaunchpadViewModel {
    struct DirectoryRow: Identifiable {
        let item: LaunchpadItem
        let number: Int
        let heading: String?
        var id: String { item.id }
    }

    // 按列阅读。视图、数字键和方向键共用这一顺序。
    var directoryColumns: [[DirectoryRow]] {
        let items = layoutState.pages.flatMap { $0 }
        let alphabetical = layoutState.sortMode == .name
        let groups = Dictionary(grouping: items) { item -> String in
            guard alphabetical else { return "" }
            let key: String
            switch item {
            case .app(let id):
                if let alias = layoutState.aliases?[id] { key = SearchIndexEntry(text: alias).pinyinFull }
                else { key = appEntry(for: id)?.searchEntry.pinyinFull ?? id }
            case .folder(let folder): key = SearchIndexEntry(text: folder.name).pinyinFull
            }
            guard let first = key.uppercased().first, first.isASCII, first.isLetter else { return "#" }
            return String(first)
        }
        var result = Array(repeating: [DirectoryRow](), count: 3)
        var column = 0
        var index = 0
        let height = max(1, (items.count + 2) / 3)
        let reverse = layoutState.sortDescending == true
        for heading in groups.keys.sorted(by: { reverse ? $0 > $1 : $0 < $1 }) {
            let entries = groups[heading] ?? []
            if column < 2, !result[column].isEmpty, entries.count <= height,
               result[column].count + entries.count > height + 1, index + entries.count < items.count {
                column += 1
            }
            for (offset, item) in entries.enumerated() {
                if column < 2 && result[column].count >= height { column += 1 }
                let show = alphabetical && (offset == 0 || result[column].isEmpty)
                result[column].append(DirectoryRow(item: item, number: index + 1, heading: show ? heading : nil))
                index += 1
            }
        }
        return result
    }

    var browsableItems: [LaunchpadItem] {
        listMode ? directoryColumns.flatMap { $0.map(\.item) } : currentPageItems
    }

    func moveInDirectory(_ direction: LaunchpadNavigationDirection) {
        let columns = directoryColumns.filter { !$0.isEmpty }
        for (c, column) in columns.enumerated() {
            guard let r = column.firstIndex(where: { $0.id == selectedItemID }) else { continue }
            let target: Int
            switch direction {
            case .up: target = max(0, r - 1)
            case .down: target = min(column.count - 1, r + 1)
            case .left, .right:
                let other = columns[min(columns.count - 1, max(0, c + (direction == .left ? -1 : 1)))]
                selectedItemID = other[min(other.count - 1, r)].id
                return
            }
            selectedItemID = column[target].id
            return
        }
        selectedItemID = columns.first?.first?.id
    }
}
