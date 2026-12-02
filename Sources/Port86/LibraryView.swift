import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum LibraryViewMode: String, CaseIterable, Identifiable {
    case grid
    case list
    var id: String { rawValue }
}

private struct URLWrapper: Identifiable {
    let id = UUID()
    let url: URL?
}

struct LibraryView: View {
    @ObservedObject var service: BackendService
    @ObservedObject var store: LibraryStore
    @EnvironmentObject var l10n: L10n

    @State private var searchText = ""
    @State private var filter: LibraryFilter = .all
    @State private var viewMode: LibraryViewMode = .grid
    @State private var showLiveLog = false
    @State private var isDropTargeted = false

    @State private var installerPresentation: URLWrapper?
    @State private var folderPresentation: URLWrapper?
    @State private var editingItem: LibraryItem?
    @State private var showBatchScan = false

    private let gridColumns = [
        GridItem(.adaptive(minimum: 270, maximum: 360), spacing: 12)
    ]

    private var filteredItems: [LibraryItem] {
        store.items.filter { item in
            switch filter {
            case .all: break
            case .app: if item.category != .app { return false }
            case .game: if item.category != .game { return false }
            }
            let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if q.isEmpty { return true }
            return item.title.lowercased().contains(q)
                || item.exePath.lowercased().contains(q)
                || item.winePrefix.lowercased().contains(q)
                || item.selectedBottle.lowercased().contains(q)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            topToolbar
            Divider()
            filterBar
            Divider()

            ZStack {
                mainCanvas
                if isDropTargeted {
                    dropOverlay
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
            .onDrop(of: [.fileURL], isTargeted: $isDropTargeted, perform: handleDrop(providers:))

            if showLiveLog {
                Divider()
                liveLogDrawer
                    .frame(height: 175)
            }
        }
        .onAppear {
            consumePendingURLs()
        }
        .onChange(of: service.pendingIncomingURLs) { _, _ in
            consumePendingURLs()
        }
        .sheet(item: $installerPresentation) { wrap in
            InstallExecutableSheet(service: service, store: store, initialURL: wrap.url)
        }
        .sheet(item: $folderPresentation) { wrap in
            ImportFolderSheet(service: service, store: store, initialFolder: wrap.url)
        }
        .sheet(item: $editingItem) { item in
            EditLibraryItemSheet(service: service, store: store, item: item)
        }
        .sheet(isPresented: $showBatchScan) {
            BatchScanSheet(service: service, store: store)
        }
    }

    private func consumePendingURLs() {
        guard let url = service.pendingIncomingURLs.first else { return }
        service.pendingIncomingURLs.removeFirst()
        routeIncomingURL(url)
    }

    private func routeIncomingURL(_ url: URL) {
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
            folderPresentation = URLWrapper(url: url)
            return
        }
        let ext = url.pathExtension.lowercased()
        if ext == "exe" || ext == "msi" {
            installerPresentation = URLWrapper(url: url)
        }
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        var accepted = false
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                accepted = true
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    var resolvedURL: URL?
                    if let u = item as? URL {
                        resolvedURL = u
                    } else if let data = item as? Data {
                        resolvedURL = URL(dataRepresentation: data, relativeTo: nil)
                    } else if let nsurl = item as? NSURL {
                        resolvedURL = nsurl as URL
                    }
                    if let resolvedURL {
                        DispatchQueue.main.async {
                            routeIncomingURL(resolvedURL)
                        }
                    }
                }
                break
            }
        }
        return accepted
    }

    private var topToolbar: some View {
        HStack(spacing: 8) {
            Button {
                installerPresentation = URLWrapper(url: nil)
            } label: {
                Label(l10n.t("安装 .exe / .msi", "Install .exe / .msi"), systemImage: "plus.app.fill")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)

            Button {
                folderPresentation = URLWrapper(url: nil)
            } label: {
                Label(l10n.t("导入绿色文件夹", "Link Portable Folder"), systemImage: "folder.badge.plus")
            }
            .controlSize(.small)

            Button {
                showBatchScan = true
            } label: {
                Label(l10n.t("批量扫描导入", "Batch Scan"), systemImage: "magnifyingglass.circle")
            }
            .controlSize(.small)

            Spacer(minLength: 8)

            Button {
                showLiveLog.toggle()
            } label: {
                Label(
                    l10n.t("实时日志", "Live Log"),
                    systemImage: showLiveLog ? "terminal.fill" : "terminal"
                )
            }
            .controlSize(.small)

            Button {
                let extra = Array(Set(store.items.compactMap {
                    $0.runnerMode == .customWine && !$0.winePrefix.isEmpty ? $0.winePrefix : nil
                }))
                Task { await service.refreshAll(extraPrefixes: extra) }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .controlSize(.small)
            .disabled(service.isBusy)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private var filterBar: some View {
        HStack(spacing: 10) {
            Picker("", selection: $filter) {
                ForEach(LibraryFilter.allCases) { f in
                    Text(f.title(l10n)).tag(f)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(maxWidth: 260)
            .controlSize(.small)

            TextField(l10n.t("搜索名称、路径或容器…", "Search title, path, or prefix…"), text: $searchText)
                .textFieldStyle(.roundedBorder)
                .controlSize(.small)
                .frame(maxWidth: 280)

            Spacer(minLength: 0)

            Text(l10n.t("共 \(filteredItems.count) 项", "\(filteredItems.count) items"))
                .font(.caption)
                .foregroundStyle(.secondary)

            Picker("", selection: $viewMode) {
                Image(systemName: "square.grid.2x2").tag(LibraryViewMode.grid)
                Image(systemName: "list.bullet").tag(LibraryViewMode.list)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(width: 78)
            .controlSize(.small)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
    }

    @ViewBuilder
    private var mainCanvas: some View {
        if filteredItems.isEmpty {
            VStack(spacing: 14) {
                ContentUnavailableView(
                    store.items.isEmpty
                        ? l10n.t("将 .exe / .msi 或绿色软件文件夹拖到这里", "Drop .exe, .msi, or a Portable Folder Here")
                        : l10n.t("没有匹配的程序或游戏", "No Matching Apps or Games"),
                    systemImage: "square.grid.2x2.fill",
                    description: Text(
                        store.items.isEmpty
                        ? l10n.t(
                            "支持运行安装包并自动抓取快捷方式，或零拷贝符号链接任意免安装文件夹并智能递归查找主程序；创建容器时自动注入 macOS 中文字库消除方块乱码。",
                            "Install .exe/.msi setups with automatic shortcut capture, or zero-copy symlink any portable folder with smart recursive .exe discovery and offline macOS CJK font setup."
                        )
                        : l10n.t("尝试更改筛选分类或搜索关键字。", "Try changing the category filter or search query.")
                    )
                )
                if store.items.isEmpty {
                    HStack(spacing: 10) {
                        Button(l10n.t("安装 .exe / .msi", "Install .exe / .msi")) {
                            installerPresentation = URLWrapper(url: nil)
                        }
                        .buttonStyle(.borderedProminent)
                        Button(l10n.t("导入绿色文件夹", "Link Portable Folder")) {
                            folderPresentation = URLWrapper(url: nil)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if viewMode == .grid {
            ScrollView {
                LazyVGrid(columns: gridColumns, spacing: 12) {
                    ForEach(filteredItems) { item in
                        gridCard(item)
                    }
                }
                .padding(14)
            }
        } else {
            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(filteredItems) { item in
                        listRow(item)
                    }
                }
                .padding(14)
            }
        }
    }

    private func itemIconView(_ item: LibraryItem, size: CGFloat) -> some View {
        Group {
            if !item.iconPath.isEmpty, let img = NSImage(contentsOfFile: item.iconPath) {
                Image(nsImage: img)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill((item.category == .game ? Color.indigo : Color.teal).opacity(0.18))
                    Image(systemName: item.category == .game ? "gamecontroller.fill" : "macwindow")
                        .font(.system(size: size * 0.45))
                        .foregroundStyle(item.category == .game ? Color.indigo : Color.teal)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func containerLabel(_ item: LibraryItem) -> String {
        switch item.runnerMode {
        case .crossoverBottle:
            return item.selectedBottle.isEmpty ? "CrossOver" : "CrossOver: \(item.selectedBottle)"
        case .customWine:
            let pName = URL(fileURLWithPath: item.winePrefix).lastPathComponent
            return pName.isEmpty ? "Wine Prefix" : "Wine: \(pName)"
        }
    }

    private func gridCard(_ item: LibraryItem) -> some View {
        let isRunningThis = service.isGameRunning && service.runningItemID == item.id
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                itemIconView(item, size: 44)
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title)
                        .font(.headline)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    HStack(spacing: 5) {
                        BadgeChip(
                            text: item.category.title(l10n),
                            tint: item.category == .game ? .indigo : .teal
                        )
                        BadgeChip(
                            text: item.graphicsBackend.title(l10n),
                            tint: item.graphicsBackend == .d3dmetal ? .orange : .secondary
                        )
                    }
                    Text(containerLabel(item))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }

            Text(item.exePath)
                .font(.caption2.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)

            HStack(spacing: 6) {
                if isRunningThis {
                    Button(role: .destructive) {
                        Task { await service.forceStopLibraryItem(item) }
                    } label: {
                        Label(l10n.t("强制停止", "Force Stop"), systemImage: "stop.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                } else {
                    Button {
                        showLiveLog = true
                        service.launchLibraryItem(item, store: store)
                    } label: {
                        Label(l10n.t("启动", "Launch"), systemImage: "play.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(service.isGameRunning)
                }

                Spacer(minLength: 4)

                Button {
                    editingItem = item
                } label: {
                    Image(systemName: "slider.horizontal.3")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help(l10n.t("编辑配置", "Edit Configuration"))

                Button {
                    service.revealItemDirectory(item)
                } label: {
                    Image(systemName: "folder")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help(l10n.t("打开目录", "Reveal Directory"))

                Button {
                    showLiveLog = true
                } label: {
                    Image(systemName: "terminal")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help(l10n.t("实时日志", "Live Log"))
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(isRunningThis ? Color.accentColor : Color.primary.opacity(0.08), lineWidth: 1)
        )
        .contextMenu {
            Button(l10n.t("启动", "Launch")) {
                showLiveLog = true
                service.launchLibraryItem(item, store: store)
            }
            .disabled(service.isGameRunning)
            Button(l10n.t("强制结束容器进程 (Kill Wineserver)", "Force Kill Wineserver")) {
                Task { await service.forceStopLibraryItem(item) }
            }
            Divider()
            Button(l10n.t("编辑配置…", "Edit Settings…")) { editingItem = item }
            Button(l10n.t("在 Finder 中打开目录", "Open Folder in Finder")) { service.revealItemDirectory(item) }
            Divider()
            Button(l10n.t("从库中移除", "Remove from Library"), role: .destructive) {
                store.delete(id: item.id)
            }
        }
    }

    private func listRow(_ item: LibraryItem) -> some View {
        let isRunningThis = service.isGameRunning && service.runningItemID == item.id
        return HStack(spacing: 10) {
            itemIconView(item, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    BadgeChip(text: item.category.title(l10n), tint: item.category == .game ? .indigo : .teal)
                    BadgeChip(text: item.graphicsBackend.title(l10n), tint: item.graphicsBackend == .d3dmetal ? .orange : .secondary)
                }
                Text("\(containerLabel(item)) · \(item.exePath)")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            if isRunningThis {
                Button(role: .destructive) {
                    Task { await service.forceStopLibraryItem(item) }
                } label: {
                    Label(l10n.t("停止", "Stop"), systemImage: "stop.fill")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            } else {
                Button {
                    showLiveLog = true
                    service.launchLibraryItem(item, store: store)
                } label: {
                    Label(l10n.t("启动", "Launch"), systemImage: "play.fill")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(service.isGameRunning)
            }
            Button(l10n.t("配置", "Edit")) { editingItem = item }.controlSize(.small)
            Button(l10n.t("目录", "Dir")) { service.revealItemDirectory(item) }.controlSize(.small)
            Button(role: .destructive) {
                store.delete(id: item.id)
            } label: {
                Image(systemName: "trash")
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(nsColor: .controlBackgroundColor)))
    }

    private var dropOverlay: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .stroke(style: StrokeStyle(lineWidth: 2.5, dash: [8, 6]))
            .foregroundStyle(Color.accentColor)
            .background(Color.accentColor.opacity(0.08))
            .overlay(
                VStack(spacing: 8) {
                    Image(systemName: "arrow.down.doc.fill")
                        .font(.system(size: 38))
                        .foregroundStyle(Color.accentColor)
                    Text(l10n.t("松开以接入 .exe / .msi 安装包或绿色文件夹", "Drop to Import .exe / .msi or Portable Folder"))
                        .font(.headline)
                }
            )
            .padding(14)
    }

    private var liveLogDrawer: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(l10n.t("实时运行与安装日志 (stdout / stderr)", "Live Launch & Installer Output"))
                    .font(.caption.bold())
                    .foregroundStyle(.secondary)
                if service.isGameRunning {
                    ProgressView().controlSize(.mini)
                    Text(l10n.t("进程运行中", "Running"))
                        .font(.caption2)
                        .foregroundStyle(.green)
                }
                Spacer()
                if service.isGameRunning {
                    Button(l10n.t("强制终止", "Kill")) {
                        let running = store.items.first(where: { $0.id == service.runningItemID })
                        Task { await service.forceStopLibraryItem(running) }
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .foregroundStyle(.red)
                }
                Button(l10n.t("复制", "Copy")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(service.liveLog, forType: .string)
                }
                .buttonStyle(.borderless)
                .font(.caption)
                Button(l10n.t("清空", "Clear")) { service.liveLog = "" }
                    .buttonStyle(.borderless)
                    .font(.caption)
            }
            .padding(.horizontal, 12)
            .padding(.top, 6)

            ScrollView {
                Text(service.liveLog.isEmpty ? l10n.t("暂无日志输出。", "No log output yet.") : service.liveLog)
                    .font(.system(.caption, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
                    .textSelection(.enabled)
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
    }
}
