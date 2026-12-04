import AppKit
import SwiftUI
import UniformTypeIdentifiers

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
    @State private var showLiveLog = false
    @State private var autoScrollLog = true
    @State private var isDropTargeted = false

    @State private var installerPresentation: URLWrapper?
    @State private var folderPresentation: URLWrapper?
    @State private var editingItem: LibraryItem?
    @State private var showBatchScan = false

    private let gridColumns = [
        GridItem(.adaptive(minimum: 270, maximum: 360), spacing: 12)
    ]

    private var hasAnyEngineOrBottle: Bool {
        !service.detectedWineEngines.isEmpty || !(service.bottlesResponse?.bottles.isEmpty ?? true)
    }

    private var needsDefaultPrefixGuide: Bool {
        !service.detectedWineEngines.isEmpty && service.prefixes.isEmpty && (service.bottlesResponse?.bottles.isEmpty ?? true)
    }

    private var brokenItems: [LibraryItem] {
        store.items.filter { service.itemHealthIssue($0) != nil }
    }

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

    private var steamInstalled: Bool {
        service.steamStatus?.installed == true
    }

    private var showsSteamCard: Bool {
        guard steamInstalled else { return false }
        if filter == .app { return false }
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return true }
        return "Steam".localizedCaseInsensitiveContains(query)
            || "Windows Steam".localizedCaseInsensitiveContains(query)
    }

    private var visibleItemCount: Int {
        filteredItems.count + (showsSteamCard ? 1 : 0)
    }

    var body: some View {
        VStack(spacing: 0) {
            topToolbar
            Divider()
            if let recovery = store.loadRecoveryWarning, !recovery.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(recovery)
                        .font(.caption)
                    Spacer()
                    Button(l10n.t("知道了", "Dismiss")) {
                        store.loadRecoveryWarning = nil
                    }
                    .controlSize(.small)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color.orange.opacity(0.14))
                Divider()
            }
            if !hasAnyEngineOrBottle || needsDefaultPrefixGuide {
                onboardingBanner
                Divider()
            }
            if !brokenItems.isEmpty {
                orphanedItemsBanner
                Divider()
            }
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
                    .frame(height: 195)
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

    @ViewBuilder
    private var onboardingBanner: some View {
        if !hasAnyEngineOrBottle {
            HStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .font(.title3)
                VStack(alignment: .leading, spacing: 2) {
                    Text(l10n.t("尚未检测到可用的 Wine 引擎", "No Wine Engine Detected"))
                        .font(.subheadline.bold())
                    Text(l10n.t(
                        "运行 Windows 软件前请先一键下载 Gcenx Wine 引擎（或安装 CrossOver）。",
                        "Download a Gcenx Wine engine (or install CrossOver) before running Windows apps."
                    ))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    service.navigateToEngines()
                } label: {
                    Label(l10n.t("前往下载 Gcenx Wine", "Get Gcenx Wine"), systemImage: "arrow.down.circle.fill")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Color.orange.opacity(0.12))
        } else if needsDefaultPrefixGuide {
            HStack(spacing: 12) {
                Image(systemName: "shippingbox.badge.plus")
                    .foregroundStyle(.blue)
                    .font(.title3)
                VStack(alignment: .leading, spacing: 2) {
                    Text(l10n.t("已检测到 Wine 引擎，尚未创建独立容器", "Wine Engine Ready — Create Your First Prefix"))
                        .font(.subheadline.bold())
                    Text(l10n.t(
                        "点击右侧按钮一键创建带开源中/日文 TrueType 字库（霞鹜新晰黑）与运行库的默认容器，即可直接拖入软件/游戏。韩文需导入自定义字体或运行 winetricks cjkfonts。",
                        "Create a default Wine prefix with the Open-Source Chinese/Japanese TrueType Fonts (LXGW Neo XiHei Plus) and runtimes before adding apps. Korean requires importing custom fonts or running winetricks cjkfonts."
                    ))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Spacer()
                if service.isBusy {
                    ProgressView().controlSize(.small)
                    if !service.prefixTaskStatus.isEmpty {
                        Text(service.prefixTaskStatus)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    if service.canCancelPrefixTask {
                        Button(l10n.t("取消", "Cancel"), role: .destructive) {
                            service.cancelActivePrefixTask()
                        }
                        .controlSize(.mini)
                    }
                }
                Button {
                    let firstWine = service.detectedWineEngines.first?.wineRoot ?? ""
                    Task {
                        _ = await service.createPrefix(
                            name: "DefaultApps",
                            wineRoot: firstWine,
                            cjkFonts: true,
                            dpi: 96,
                            preset: "app",
                            noWinetricks: false
                        )
                    }
                } label: {
                    Label(l10n.t("一键创建默认容器", "Create Default Prefix"), systemImage: "plus.circle.fill")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(service.isBusy)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Color.accentColor.opacity(0.10))
        }
    }

    private var orphanedItemsBanner: some View {
        let count = brokenItems.count
        return HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
            Text(l10n.t(
                "检测到 \(count) 个失效库条目（目标容器或 .exe 可执行文件已缺失），建议重新定位或一键清理。",
                "\(count) broken library item(s) detected (missing prefix, bottle, or .exe)."
            ))
            .font(.caption)
            Spacer()
            Button(l10n.t("一键清理失效条目 (\(count))", "Remove Broken (\(count))"), role: .destructive) {
                store.deleteItems(ids: Set(brokenItems.map(\.id)))
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color.red.opacity(0.10))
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
        HStack(spacing: 10) {
            TextField(l10n.t("搜索名称、路径或容器…", "Search title, path, or prefix…"), text: $searchText)
                .textFieldStyle(.roundedBorder)
                .controlSize(.small)
                .frame(minWidth: 220, maxWidth: 340)

            Picker("", selection: $filter) {
                ForEach(LibraryFilter.allCases) { itemFilter in
                    Text(itemFilter.title(l10n)).tag(itemFilter)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(width: 230)
            .controlSize(.small)

            Text(l10n.t("共 \(visibleItemCount) 项", "\(visibleItemCount) items"))
                .font(.caption)
                .foregroundStyle(.secondary)

            Spacer(minLength: 8)

            Button {
                showLiveLog.toggle()
            } label: {
                Image(systemName: showLiveLog ? "terminal.fill" : "terminal")
            }
            .buttonStyle(.borderless)
            .controlSize(.small)
            .help(l10n.t("实时日志", "Live Log"))

            Button {
                let extra = Array(Set(store.items.compactMap {
                    $0.runnerMode == .customWine && !$0.winePrefix.isEmpty ? $0.winePrefix : nil
                }))
                Task { await service.refreshAll(extraPrefixes: extra) }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.borderless)
            .controlSize(.small)
            .disabled(service.isBusy)

            Menu {
                Button(l10n.t("安装 .exe / .msi", "Install .exe / .msi")) {
                    installerPresentation = URLWrapper(url: nil)
                }
                Button(l10n.t("导入绿色文件夹", "Link Portable Folder")) {
                    folderPresentation = URLWrapper(url: nil)
                }
                Button(l10n.t("批量扫描导入", "Batch Scan")) {
                    showBatchScan = true
                }
                Divider()
                if steamInstalled {
                    Button(l10n.t("同步 Steam 游戏", "Sync Steam Games")) {
                        Task { _ = await service.syncSteamLibrary(into: store) }
                    }
                    Button(l10n.t("打开 Steam", "Open Steam")) {
                        Task {
                            _ = await service.launchManagedSteam(
                                language: l10n.language.steamLanguage
                            )
                        }
                    }
                } else {
                    Button(l10n.t("安装 Steam", "Install Steam")) {
                        Task { _ = await service.installSteam() }
                    }
                }
            } label: {
                Label(l10n.t("添加", "Add"), systemImage: "plus")
            }
            .menuStyle(.borderlessButton)
            .controlSize(.small)
            .disabled(service.isBusy || service.isSteamBusy)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    @ViewBuilder
    private var mainCanvas: some View {
        if filteredItems.isEmpty && !showsSteamCard {
            VStack(spacing: 14) {
                ContentUnavailableView(
                    store.items.isEmpty
                        ? l10n.t("将 .exe / .msi 或绿色软件文件夹拖到这里", "Drop .exe, .msi, or a Portable Folder Here")
                        : l10n.t("没有匹配的程序或游戏", "No Matching Apps or Games"),
                    systemImage: "square.grid.2x2.fill",
                    description: Text(
                        store.items.isEmpty
                        ? l10n.t(
                            "支持运行安装包并自动抓取快捷方式，或零拷贝符号链接任意免安装文件夹并智能递归查找主程序；创建容器时自动配置开源中/日文 TrueType 字库（霞鹜新晰黑），改善中/日文缺字显示。韩文需导入自定义字体或运行 winetricks cjkfonts。",
                            "Install .exe/.msi setups with automatic shortcut capture, or zero-copy symlink any portable folder with smart recursive .exe discovery and the Open-Source Chinese/Japanese TrueType Fonts (LXGW Neo XiHei Plus) to improve Chinese/Japanese glyph coverage. Korean requires importing custom fonts or running winetricks cjkfonts."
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
        } else {
            ScrollView {
                LazyVGrid(columns: gridColumns, spacing: 12) {
                    if showsSteamCard {
                        steamLibraryCard
                    }
                    ForEach(filteredItems) { item in
                        gridCard(item)
                    }
                }
                .padding(14)
            }
        }
    }

    private var steamLibraryCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.blue.opacity(0.16))
                    Image(systemName: "gamecontroller.fill")
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundStyle(.blue)
                }
                .frame(width: 44, height: 44)

                VStack(alignment: .leading, spacing: 4) {
                    Text("Steam")
                        .font(.headline)
                    HStack(spacing: 5) {
                        BadgeChip(text: l10n.t("游戏", "Game"), tint: .indigo)
                        BadgeChip(text: "D3DMetal-x86", tint: .blue)
                        if service.steamStatus?.proxyInstalled == true {
                            BadgeChip(text: l10n.t("兼容层就绪", "Compatibility Ready"), tint: .green)
                        }
                    }
                    Text(l10n.t("Port86 管理的 Windows Steam 容器", "Port86-managed Windows Steam container"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }

            if let root = service.steamStatus?.steamRoot {
                Text(root)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            HStack(spacing: 6) {
                Button {
                    showLiveLog = true
                    Task {
                        _ = await service.launchManagedSteam(
                            language: l10n.language.steamLanguage
                        )
                    }
                } label: {
                    Label(l10n.t("启动", "Launch"), systemImage: "play.fill")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(service.isSteamBusy)

                Button {
                    Task { _ = await service.syncSteamLibrary(into: store) }
                } label: {
                    Label(l10n.t("同步", "Sync"), systemImage: "arrow.triangle.2.circlepath")
                }
                .controlSize(.small)
                .disabled(service.isSteamBusy)

                Spacer(minLength: 4)

                if service.isSteamBusy {
                    ProgressView().controlSize(.small)
                }
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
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

    private func localeShortBadge(_ code: String) -> String {
        switch code {
        case "zh_CN.UTF-8": return "简中"
        case "ja_JP.UTF-8": return "日本語"
        case "zh_TW.UTF-8": return "繁中"
        case "en_US.UTF-8": return "EN"
        default: return code
        }
    }

    private func gridCard(_ item: LibraryItem) -> some View {
        let isRunningThis = service.isItemRunning(item.id)
        let issue = service.itemHealthIssue(item)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                itemIconView(item, size: 44)
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title)
                        .font(.headline)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    HStack(spacing: 5) {
                        if let issue {
                            BadgeChip(text: issue.badgeText(l10n), tint: .red)
                        }
                        BadgeChip(
                            text: item.category.title(l10n),
                            tint: item.category == .game ? .indigo : .teal
                        )
                        BadgeChip(
                            text: item.graphicsBackend.title(l10n),
                            tint: backendTint(item.graphicsBackend)
                        )
                        if !item.locale.isEmpty {
                            BadgeChip(text: localeShortBadge(item.locale), tint: .blue)
                        }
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
                } else if issue != nil {
                    Button {
                        editingItem = item
                    } label: {
                        Label(l10n.t("重新定位…", "Relocate…"), systemImage: "folder.badge.questionmark")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    Button(role: .destructive) {
                        store.delete(id: item.id)
                    } label: {
                        Label(l10n.t("移除", "Remove"), systemImage: "trash")
                    }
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
                }

                Spacer(minLength: 4)

                Button {
                    editingItem = item
                } label: {
                    Image(systemName: "slider.horizontal.3")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help(l10n.t("编辑配置 (区域 / DLL覆写 / 虚拟桌面)", "Edit Settings (Locale / DLL Overrides / Virtual Desktop)"))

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
            itemContextMenu(item)
        }
    }

    @ViewBuilder
    private func itemContextMenu(_ item: LibraryItem) -> some View {
        let isRunningThis = service.isItemRunning(item.id)
        Button(l10n.t("启动", "Launch")) {
            showLiveLog = true
            service.launchLibraryItem(item, store: store)
        }
        .disabled(isRunningThis)
        if isRunningThis {
            Button(l10n.t("停止此应用", "Stop This App")) {
                Task { await service.forceStopLibraryItem(item, killWineserver: false) }
            }
        }
        Button(l10n.t("强制结束容器进程 (Kill Wineserver)", "Force Kill Wineserver")) {
            Task { await service.forceStopLibraryItem(item, killWineserver: true) }
        }
        Menu(l10n.t("切换图形渲染层", "Switch Graphics Layer")) {
            ForEach(GraphicsBackend.allCases) { b in
                Button((item.graphicsBackend == b ? "✓ " : "") + b.title(l10n)) {
                    var updated = item
                    updated.graphicsBackend = b
                    store.update(updated)
                }
            }
        }
        Menu(l10n.t("切换运行区域 (Locale)", "Switch Locale")) {
            ForEach(AppLocaleOption.all) { opt in
                Button((item.locale == opt.code ? "✓ " : "") + l10n.t(opt.labelZh, opt.labelEn)) {
                    var updated = item
                    updated.locale = opt.code
                    store.update(updated)
                }
            }
        }
        Menu(l10n.t("字体方案 / 修复乱码", "Font Setup & Missing-Glyph Fix")) {
            Button(l10n.t("开源中/日文 TrueType 字库（霞鹜新晰黑）+ 平滑（推荐）", "Open-Source Chinese/Japanese TrueType Fonts (LXGW Neo XiHei Plus) + Smoothing (Recommended)")) {
                showLiveLog = true
                Task {
                    if item.runnerMode == .crossoverBottle {
                        _ = await service.applyCJKFonts(prefixPath: nil, wineRoot: nil, crossoverBottle: item.selectedBottle, mode: "noto", smooth: "rgb")
                    } else {
                        _ = await service.applyCJKFonts(prefixPath: item.winePrefix, wineRoot: item.wineRoot, crossoverBottle: nil, mode: "noto", smooth: "rgb")
                    }
                }
            }
            Button(l10n.t("清空字体映射（原版字体模式）", "Clear Overrides (Windows Native Font Mode)")) {
                Task {
                    if item.runnerMode == .crossoverBottle {
                        _ = await service.applyCJKFonts(prefixPath: nil, wineRoot: nil, crossoverBottle: item.selectedBottle, mode: "reset", smooth: "rgb")
                    } else {
                        _ = await service.applyCJKFonts(prefixPath: item.winePrefix, wineRoot: item.wineRoot, crossoverBottle: nil, mode: "reset", smooth: "rgb")
                    }
                }
            }
            Button(l10n.t("开启 RGB 字体抗锯齿平滑", "Enable RGB Font Smoothing")) {
                Task {
                    if item.runnerMode == .crossoverBottle {
                        _ = await service.applyFontSmooth(prefixPath: nil, wineRoot: nil, crossoverBottle: item.selectedBottle, mode: "rgb")
                    } else {
                        _ = await service.applyFontSmooth(prefixPath: item.winePrefix, wineRoot: item.wineRoot, crossoverBottle: nil, mode: "rgb")
                    }
                }
            }
            if item.runnerMode == .customWine && !item.winePrefix.isEmpty {
                Divider()
                Button(l10n.t("Winetricks 兜底：安装 fakechinese", "Winetricks: fakechinese")) {
                    showLiveLog = true
                    Task { _ = await service.runWinetricks(prefixPath: item.winePrefix, wineRoot: item.wineRoot, preset: nil, verbs: ["fakechinese"]) }
                }
                Button(l10n.t("Winetricks 兜底：安装 cjkfonts（韩文方案）", "Winetricks: cjkfonts (Korean Option)")) {
                    showLiveLog = true
                    Task { _ = await service.runWinetricks(prefixPath: item.winePrefix, wineRoot: item.wineRoot, preset: nil, verbs: ["cjkfonts"]) }
                }
            }
        }
        Divider()
        Button(l10n.t("编辑配置…", "Edit Settings…")) { editingItem = item }
        Button(l10n.t("复制配置", "Duplicate Config")) {
            if let copy = store.duplicate(id: item.id) {
                editingItem = copy
            }
        }
        Button(l10n.t("导出为 .app 快捷方式…", "Export as macOS .app Shortcut…")) {
            promptAndExportAppShortcut(for: item, service: service, l10n: l10n)
        }
        Button(l10n.t("在 Finder 中打开目录", "Open Folder in Finder")) { service.revealItemDirectory(item) }
        Divider()
        Button(l10n.t("从库中移除", "Remove from Library"), role: .destructive) {
            store.delete(id: item.id)
        }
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
        let selectedSession = service.activeLogFilterID.flatMap { service.appSessions[$0] }
        let displayedLog = selectedSession?.log ?? service.liveLog

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(l10n.t("实时运行与安装日志 (stdout / stderr)", "Live Launch & Installer Output"))
                    .font(.caption.bold())
                    .foregroundStyle(.secondary)
                if service.runningSessionCount > 0 {
                    ProgressView().controlSize(.mini)
                    Text(l10n.t("\(service.runningSessionCount) 个进程运行中", "\(service.runningSessionCount) running"))
                        .font(.caption2)
                        .foregroundStyle(.green)
                }
                Spacer()
                Toggle(l10n.t("自动跟随", "Auto-Scroll"), isOn: $autoScrollLog)
                    .toggleStyle(.checkbox)
                    .controlSize(.small)
                    .font(.caption)
                if let sel = selectedSession, sel.isRunning {
                    Button(l10n.t("停止当前应用", "Kill This App")) {
                        let target = store.items.first(where: { $0.id == sel.id })
                        Task { await service.forceStopLibraryItem(target, killWineserver: false) }
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .foregroundStyle(.red)
                } else if service.isGameRunning {
                    Button(l10n.t("全部终止", "Kill All")) {
                        Task { await service.forceStopLibraryItem(nil, killWineserver: false) }
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .foregroundStyle(.red)
                }
                Button(l10n.t("复制", "Copy")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(displayedLog, forType: .string)
                }
                .buttonStyle(.borderless)
                .font(.caption)
                Button(l10n.t("清空", "Clear")) {
                    service.clearLog(for: service.activeLogFilterID)
                }
                .buttonStyle(.borderless)
                .font(.caption)
            }
            .padding(.horizontal, 12)
            .padding(.top, 6)

            if !service.orderedSessions.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        Button {
                            service.activeLogFilterID = nil
                        } label: {
                            Text(l10n.t("全部日志", "All Logs"))
                                .font(.caption2.weight(service.activeLogFilterID == nil ? .bold : .regular))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(
                                    Capsule().fill(service.activeLogFilterID == nil ? Color.accentColor.opacity(0.22) : Color.secondary.opacity(0.12))
                                )
                        }
                        .buttonStyle(.plain)

                        ForEach(service.orderedSessions) { session in
                            let isSelected = service.activeLogFilterID == session.id
                            HStack(spacing: 4) {
                                Button {
                                    service.activeLogFilterID = session.id
                                } label: {
                                    HStack(spacing: 4) {
                                        Circle()
                                            .fill(session.isRunning ? Color.green : Color.secondary)
                                            .frame(width: 6, height: 6)
                                        Text(session.title)
                                            .font(.caption2.weight(isSelected ? .bold : .regular))
                                            .lineLimit(1)
                                    }
                                }
                                .buttonStyle(.plain)

                                if !session.isRunning {
                                    Button {
                                        service.dismissFinishedSession(session.id)
                                    } label: {
                                        Image(systemName: "xmark")
                                            .font(.system(size: 8, weight: .bold))
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(
                                Capsule().fill(isSelected ? Color.accentColor.opacity(0.22) : Color.secondary.opacity(0.12))
                            )
                        }
                    }
                    .padding(.horizontal, 12)
                }
                .padding(.vertical, 2)
            }

            if !service.detectedMissingVerbs.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "wrench.and.screwdriver.fill")
                        .foregroundStyle(.orange)
                    Text(l10n.t(
                        "检测到缺失运行库：\(service.detectedMissingVerbs.map(\.dllName).joined(separator: ", ")) → 推荐安装 \(Array(Set(service.detectedMissingVerbs.map(\.verb))).sorted().joined(separator: ", "))",
                        "Missing DLLs detected (\(service.detectedMissingVerbs.map(\.dllName).joined(separator: ", "))) → Recommended winetricks: \(Array(Set(service.detectedMissingVerbs.map(\.verb))).sorted().joined(separator: ", "))"
                    ))
                    .font(.caption)
                    .lineLimit(2)
                    Spacer()
                    Button(l10n.t("一键用 Winetricks 自动补全", "Auto-Fix via Winetricks")) {
                        Task { await service.autoFixDetectedVerbs(for: service.lastLaunchedItem) }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
                    .disabled(service.isBusy)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(Color.orange.opacity(0.14))
            }

            if service.detectedLocaleEmulatorHint {
                HStack(spacing: 8) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(.blue)
                    Text(l10n.t(
                        "检测到 Locale Emulator 进程注入失败（Wine 下常见）；建议检查游戏目录配置文件关闭内置 LE，或将启动文件改为游戏本体 .exe + 配合同目录代理 DLL 覆写与原生区域设置。",
                        "Locale Emulator process injection failed (common under Wine); disable built-in LE in the game's config file, or launch the original game .exe with same-folder proxy DLL overrides and native Locale settings."
                    ))
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(Color.blue.opacity(0.12))
            }

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(displayedLog.isEmpty ? l10n.t("暂无日志输出。", "No log output yet.") : displayedLog)
                            .font(.system(.caption, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 12)
                            .padding(.bottom, 4)
                            .textSelection(.enabled)
                        Color.clear
                            .frame(height: 1)
                            .id("liveLogBottom")
                    }
                }
                .onChange(of: displayedLog) { _, _ in
                    if autoScrollLog {
                        proxy.scrollTo("liveLogBottom", anchor: .bottom)
                    }
                }
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
    }

    private func backendTint(_ backend: GraphicsBackend) -> Color {
        switch backend {
        case .d3dmetal: return .orange
        case .dxvk: return .purple
        case .dxmt: return .mint
        case .wineNative: return .secondary
        }
    }
}
