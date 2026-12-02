import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct EnginesAndPrefixesView: View {
    @ObservedObject var service: BackendService
    @ObservedObject var store: LibraryStore
    @EnvironmentObject var l10n: L10n

    @State private var section: EngineSection = .prefixes
    @State private var showCreatePrefix = false
    @State private var showClonePrefix = false
    @State private var showConsole = false
    @State private var selectedDPI: Int = 96
    @State private var selectedFontSmooth: FontSmoothMode = .rgb
    @State private var selectedWinver: PrefixWinverOption = .win10
    @State private var newDriveLetter: String = "D"
    @State private var showBuiltinFonts: Bool = false
    @State private var showInstalledFontsDisclosure: Bool = false
    @State private var fontSearchText: String = ""
    @State private var selectedVerbs: Set<String> = ["vcrun2022", "d3dcompiler_47"]
    @State private var confirmDeletePrefix = false
    @State private var pendingRemoveLayerKind: String? = nil

    private struct VerbCategoryGroup: Identifiable {
        let id: String
        let titleZh: String
        let titleEn: String
        let verbs: [(id: String, descZh: String, descEn: String)]
    }

    private let verbCategories: [VerbCategoryGroup] = [
        VerbCategoryGroup(
            id: "cpp",
            titleZh: "C++ 运行库",
            titleEn: "C++ Runtimes",
            verbs: [
                ("vcrun2022", "VC++ 2015–2022 (vcrun2022)", "VC++ 2015–2022 (vcrun2022)"),
                ("vcrun2019", "VC++ 2019 (vcrun2019)", "VC++ 2019 (vcrun2019)"),
                ("vcrun2015", "VC++ 2015 (vcrun2015)", "VC++ 2015 (vcrun2015)"),
                ("vcrun2013", "VC++ 2013 (vcrun2013)", "VC++ 2013 (vcrun2013)"),
                ("vcrun2010", "VC++ 2010 (vcrun2010)", "VC++ 2010 (vcrun2010)"),
            ]
        ),
        VerbCategoryGroup(
            id: "dx",
            titleZh: "DirectX 与着色器",
            titleEn: "DirectX & Shaders",
            verbs: [
                ("d3dcompiler_47", "D3DCompiler 47 (d3dcompiler_47)", "D3DCompiler 47"),
                ("d3dcompiler_43", "D3DCompiler 43 (d3dcompiler_43)", "D3DCompiler 43"),
                ("d3dx9", "DirectX 9 扩展 (d3dx9)", "DirectX 9 (d3dx9)"),
                ("d3dx11_43", "DirectX 11 扩展 (d3dx11_43)", "DirectX 11 (d3dx11_43)"),
            ]
        ),
        VerbCategoryGroup(
            id: "sys",
            titleZh: "系统与界面控件",
            titleEn: "System & UI Controls",
            verbs: [
                ("riched20", "RichEdit 2.0 (riched20)", "RichEdit 2.0 (riched20)"),
                ("gdiplus", "GDI+ 图形库 (gdiplus)", "GDI+ (gdiplus)"),
                ("msxml6", "MSXML 6.0 解析器 (msxml6)", "MSXML 6.0 (msxml6)"),
                ("corefonts", "Windows 基础字体 (corefonts)", "Core Windows Fonts"),
            ]
        ),
        VerbCategoryGroup(
            id: "runtime",
            titleZh: "运行时框架 (.NET / WebView2)",
            titleEn: "Runtimes (.NET / WebView2)",
            verbs: [
                ("dotnet48", ".NET Framework 4.8", ".NET Framework 4.8"),
                ("dotnetdesktop6", ".NET Desktop 6 (dotnetdesktop6)", ".NET Desktop 6"),
                ("webview2", "Edge WebView2 (webview2)", "Edge WebView2"),
            ]
        ),
        VerbCategoryGroup(
            id: "audio",
            titleZh: "音频与媒体",
            titleEn: "Audio & Media",
            verbs: [
                ("xact", "XACT 音频引擎 (xact)", "XACT Audio (xact)"),
                ("faudio", "FAudio (faudio)", "FAudio (faudio)"),
            ]
        ),
    ]

    private var selectedPrefix: PrefixSummary? {
        service.prefixes.first(where: { $0.path == service.selectedPrefixPath })
    }

    var body: some View {
        VStack(spacing: 0) {
            topSwitcher
            Divider()
            switch section {
            case .prefixes:
                prefixesBody
            case .engines:
                enginesBody
            case .layers:
                layersBody
            case .crossover:
                BottlesView(service: service)
            }
        }
        .onAppear {
            if let req = service.requestedEngineSection {
                section = req
                service.requestedEngineSection = nil
            }
            if section == .layers || service.graphicsLayers.isEmpty {
                Task { await service.refreshLayers() }
            }
            if let p = selectedPrefix {
                selectedDPI = p.dpi
                selectedFontSmooth = p.resolvedFontSmooth
                selectedWinver = p.resolvedWinver
                newDriveLetter = firstAvailableDriveLetter(for: p)
                Task { await service.refreshPrefixFonts(prefixPath: p.path) }
            }
        }
        .onChange(of: service.requestedEngineSection) { _, req in
            if let req {
                section = req
                service.requestedEngineSection = nil
            }
        }
        .onChange(of: section) { _, newSec in
            if newSec == .layers {
                Task { await service.refreshLayers() }
            }
        }
        .sheet(isPresented: $showCreatePrefix) {
            CreatePrefixSheet(service: service)
        }
        .sheet(isPresented: $showClonePrefix) {
            if let p = selectedPrefix {
                ClonePrefixSheet(service: service, sourcePrefix: p)
            }
        }
        .sheet(isPresented: $confirmDeletePrefix) {
            if let p = selectedPrefix {
                DeletePrefixConfirmSheet(service: service, store: store, prefix: p)
            }
        }
        .onChange(of: service.selectedPrefixPath) { _, _ in
            if let p = selectedPrefix {
                selectedDPI = p.dpi
                selectedFontSmooth = p.resolvedFontSmooth
                selectedWinver = p.resolvedWinver
                newDriveLetter = firstAvailableDriveLetter(for: p)
                Task { await service.refreshPrefixFonts(prefixPath: p.path) }
            } else {
                service.selectedPrefixFonts = []
            }
        }
    }

    private var topSwitcher: some View {
        HStack(spacing: 10) {
            Picker("", selection: $section) {
                Text(l10n.t("独立 Wine 容器", "Wine Prefixes")).tag(EngineSection.prefixes)
                Text(l10n.t("Wine 引擎管理", "Wine Engines")).tag(EngineSection.engines)
                Text(l10n.t("图形转译层", "Graphics Layers")).tag(EngineSection.layers)
                Text(l10n.t("CrossOver 补丁", "CrossOver")).tag(EngineSection.crossover)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(maxWidth: 620)

            Spacer()

            if section == .prefixes {
                Button {
                    showCreatePrefix = true
                } label: {
                    Label(l10n.t("新建容器", "New Prefix"), systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            } else if section == .engines {
                Button {
                    importLocalEnginePrompt()
                } label: {
                    Label(l10n.t("导入本地 .tar.xz / .app", "Import Local Archive/.app"), systemImage: "square.and.arrow.down")
                }
                .controlSize(.small)
                Button {
                    Task { await service.fetchGcenxReleases() }
                } label: {
                    Label(l10n.t("拉取 Gcenx Releases", "Fetch Gcenx Releases"), systemImage: "arrow.down.circle")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(service.isFetchingReleases)
            } else if section == .layers {
                Button {
                    Task { await service.refreshLayers() }
                } label: {
                    Label(l10n.t("刷新状态", "Refresh"), systemImage: "arrow.clockwise")
                }
                .controlSize(.small)
                Button {
                    Task {
                        await service.fetchLayerReleases(kind: "dxvk")
                        await service.fetchLayerReleases(kind: "dxmt")
                    }
                } label: {
                    Label(l10n.t("拉取全部 Releases", "Fetch All Releases"), systemImage: "arrow.down.circle")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(service.isFetchingLayerReleases)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private var prefixesBody: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(l10n.t("独立容器列表", "Standalone Prefixes"))
                        .font(.caption.bold())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                    Divider()
                    ScrollView {
                        LazyVStack(spacing: 4) {
                            if service.prefixes.isEmpty {
                                Text(l10n.t("尚未创建独立 Wine 容器。点击右上角「新建容器」。", "No standalone prefixes yet. Click 'New Prefix'."))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .padding(12)
                            } else {
                                ForEach(service.prefixes) { pref in
                                    let isSel = pref.path == service.selectedPrefixPath
                                    Button {
                                        service.selectedPrefixPath = pref.path
                                        selectedDPI = pref.dpi
                                        selectedFontSmooth = pref.resolvedFontSmooth
                                        selectedWinver = pref.resolvedWinver
                                        newDriveLetter = firstAvailableDriveLetter(for: pref)
                                        Task { await service.refreshPrefixFonts(prefixPath: pref.path) }
                                    } label: {
                                        HStack(spacing: 8) {
                                            Image(systemName: pref.initialized ? "checkmark.circle.fill" : "shippingbox")
                                                .foregroundStyle(pref.initialized ? .green : .secondary)
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(pref.name)
                                                    .font(.subheadline.weight(.semibold))
                                                    .foregroundStyle(.primary)
                                                    .lineLimit(1)
                                                Text("\(pref.resolvedWinver.rawValue) · \(l10n.t(pref.resolvedFontMode.shortZh, pref.resolvedFontMode.shortEn)) · DPI \(pref.dpi)")
                                                    .font(.caption2)
                                                    .foregroundStyle(.secondary)
                                            }
                                            Spacer()
                                        }
                                        .padding(8)
                                        .background(RoundedRectangle(cornerRadius: 7).fill(isSel ? Color.accentColor.opacity(0.18) : Color.clear))
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        .padding(8)
                    }
                }
                .frame(width: 230)

                Divider()

                if let pref = selectedPrefix {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            GroupBox(pref.name) {
                                VStack(alignment: .leading, spacing: 7) {
                                    CompactInfoRow(label: l10n.t("容器路径", "Path"), value: pref.path, monospaced: true)
                                    CompactInfoRow(
                                        label: l10n.t("关联 Wine 引擎", "Wine Engine"),
                                        value: pref.wineRoot ?? l10n.t("<自动探测>", "<auto>"),
                                        monospaced: true
                                    )
                                    CompactInfoRow(
                                        label: l10n.t("当前字体方案", "Font Setup"),
                                        value: "\(l10n.t(pref.resolvedFontMode.labelZh, pref.resolvedFontMode.labelEn)) · \(l10n.t(pref.resolvedFontSmooth.labelZh, pref.resolvedFontSmooth.labelEn)) (\(l10n.t("\(pref.cjkFontsFiles.count) 个中/日文字库 + \(pref.customFonts.count) 个自定义字体", "\(pref.cjkFontsFiles.count) Chinese/Japanese fonts + \(pref.customFonts.count) custom fonts"))",
                                        valueColor: pref.resolvedFontMode == .reset ? .secondary : (pref.cjkFontsPresent ? .green : .orange)
                                    )
                                    CompactInfoRow(label: l10n.t("当前 DPI", "DPI"), value: "\(pref.dpi)")

                                    ScrollView(.horizontal, showsIndicators: false) {
                                        HStack(spacing: 6) {
                                            Button("winecfg") {
                                                Task { await service.launchPrefixTool(prefixPath: pref.path, wineRoot: pref.wineRoot, crossoverBottle: nil, tool: "winecfg") }
                                            }
                                            Button("regedit") {
                                                Task { await service.launchPrefixTool(prefixPath: pref.path, wineRoot: pref.wineRoot, crossoverBottle: nil, tool: "regedit") }
                                            }
                                            Button("cmd") {
                                                Task { await service.launchPrefixTool(prefixPath: pref.path, wineRoot: pref.wineRoot, crossoverBottle: nil, tool: "cmd") }
                                            }
                                            Button("taskmgr") {
                                                Task { await service.launchPrefixTool(prefixPath: pref.path, wineRoot: pref.wineRoot, crossoverBottle: nil, tool: "taskmgr") }
                                            }
                                            Button(l10n.t("卸载程序", "uninstaller")) {
                                                Task { await service.launchPrefixTool(prefixPath: pref.path, wineRoot: pref.wineRoot, crossoverBottle: nil, tool: "uninstaller") }
                                            }
                                            Button(l10n.t("模拟重启", "Reboot")) {
                                                showConsole = true
                                                Task { await service.launchPrefixTool(prefixPath: pref.path, wineRoot: pref.wineRoot, crossoverBottle: nil, tool: "reboot") }
                                            }
                                            Button(l10n.t("打开 drive_c", "Open drive_c")) {
                                                service.revealInFinder(path: pref.path + "/drive_c")
                                            }
                                            Button(l10n.t("APFS 克隆备份…", "APFS Clone…")) {
                                                showClonePrefix = true
                                            }
                                            .disabled(service.isBusy)
                                            Button(l10n.t("Kill Wineserver", "Kill")) {
                                                Task { await service.launchPrefixTool(prefixPath: pref.path, wineRoot: pref.wineRoot, crossoverBottle: nil, tool: "kill") }
                                            }
                                            Button(l10n.t("删除容器", "Delete"), role: .destructive) {
                                                confirmDeletePrefix = true
                                            }
                                        }
                                        .controlSize(.small)
                                    }
                                    .padding(.top, 4)
                                }
                                .padding(6)
                            }

                            GroupBox(l10n.t("容器系统设置（Windows 版本 / APFS 克隆 / 盘符沙盒）", "Prefix System (Windows Version / APFS Clone / Drive Sandbox)")) {
                                VStack(alignment: .leading, spacing: 10) {
                                    HStack(spacing: 8) {
                                        Text(l10n.t("模拟 Windows 版本：", "Windows Version:"))
                                            .font(.caption.bold())
                                        Picker("", selection: $selectedWinver) {
                                            ForEach(PrefixWinverOption.allCases) { ver in
                                                Text(ver.title(l10n)).tag(ver)
                                            }
                                        }
                                        .labelsHidden()
                                        .frame(width: 210)
                                        Button(l10n.t("应用版本", "Apply Version")) {
                                            showConsole = true
                                            Task {
                                                _ = await service.applyWinver(
                                                    prefixPath: pref.path,
                                                    wineRoot: pref.wineRoot,
                                                    crossoverBottle: nil,
                                                    version: selectedWinver.rawValue
                                                )
                                            }
                                        }
                                        .disabled(service.isBusy)

                                        Spacer()

                                        Button {
                                            showClonePrefix = true
                                        } label: {
                                            Label(l10n.t("APFS 瞬时克隆容器…", "APFS Instant Clone…"), systemImage: "doc.on.doc.fill")
                                        }
                                        .disabled(service.isBusy)
                                    }
                                    .controlSize(.small)

                                    Divider()

                                    HStack(spacing: 8) {
                                        Toggle(
                                            l10n.t("暴露宿主机根目录 (Z: → /)", "Expose Host Root (Z: → /)"),
                                            isOn: Binding(
                                                get: { pref.zDriveEnabled },
                                                set: { enabled in
                                                    showConsole = true
                                                    Task {
                                                        _ = await service.managePrefixDrives(prefixPath: pref.path, zDrive: enabled)
                                                    }
                                                }
                                            )
                                        )
                                        .toggleStyle(.switch)
                                        .controlSize(.small)
                                        .font(.caption.bold())
                                        .disabled(service.isBusy)

                                        Text(l10n.t("关闭 Z: 可隔离宿主机文件，防止 Windows 软件误扫根目录", "Disable Z: to sandbox Windows apps away from macOS /"))
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                        Spacer()
                                    }

                                    VStack(alignment: .leading, spacing: 4) {
                                        ForEach(pref.drives) { drv in
                                            HStack(spacing: 8) {
                                                BadgeChip(text: "\(drv.letter):", tint: drv.protected ? .blue : (drv.letter == "Z" ? .orange : .secondary))
                                                Text(drv.resolved.isEmpty ? drv.target : drv.resolved)
                                                    .font(.caption2.monospaced())
                                                    .lineLimit(1)
                                                    .truncationMode(.middle)
                                                if !drv.exists {
                                                    BadgeChip(text: l10n.t("目标不存在", "Missing"), tint: .red)
                                                }
                                                Spacer()
                                                if !drv.protected {
                                                    Button {
                                                        showConsole = true
                                                        Task {
                                                            _ = await service.managePrefixDrives(prefixPath: pref.path, removeLetter: drv.letter)
                                                        }
                                                    } label: {
                                                        Image(systemName: "trash")
                                                            .foregroundStyle(.red)
                                                    }
                                                    .buttonStyle(.borderless)
                                                    .disabled(service.isBusy)
                                                    .help(l10n.t("移除 \(drv.letter): 盘符映射", "Remove \(drv.letter): mapping"))
                                                }
                                            }
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 3)
                                            .background(RoundedRectangle(cornerRadius: 5).fill(Color(nsColor: .controlBackgroundColor)))
                                        }
                                    }

                                    HStack(spacing: 8) {
                                        Text(l10n.t("新增自定义盘符：", "Add Drive Mapping:")).font(.caption)
                                        Picker("", selection: $newDriveLetter) {
                                            ForEach(availableDriveLetters(for: pref), id: \.self) { ltr in
                                                Text("\(ltr):").tag(ltr)
                                            }
                                        }
                                        .labelsHidden()
                                        .frame(width: 70)
                                        Button {
                                            addDriveMappingPrompt(for: pref)
                                        } label: {
                                            Label(l10n.t("选择目录并映射…", "Choose Folder & Map…"), systemImage: "externaldrive.badge.plus")
                                        }
                                        .disabled(service.isBusy || availableDriveLetters(for: pref).isEmpty)
                                        Spacer()
                                    }
                                    .controlSize(.small)
                                }
                                .padding(6)
                            }

                            GroupBox(l10n.t("字体设置、抗锯齿平滑与 DPI 缩放", "Font Setup, Font Smoothing & DPI Scaling")) {
                                VStack(alignment: .leading, spacing: 10) {
                                    HStack(spacing: 8) {
                                        Text(l10n.t("字体抗锯齿 (FontSmoothing)：", "Font Smoothing:"))
                                            .font(.caption.bold())
                                        Picker("", selection: $selectedFontSmooth) {
                                            ForEach(FontSmoothMode.allCases) { sm in
                                                Text(l10n.t(sm.labelZh, sm.labelEn)).tag(sm)
                                            }
                                        }
                                        .labelsHidden()
                                        .pickerStyle(.segmented)
                                        .frame(maxWidth: 280)

                                        Button(l10n.t("应用平滑", "Apply")) {
                                            showConsole = true
                                            Task {
                                                _ = await service.applyFontSmooth(
                                                    prefixPath: pref.path,
                                                    wineRoot: pref.wineRoot,
                                                    crossoverBottle: nil,
                                                    mode: selectedFontSmooth.rawValue
                                                )
                                            }
                                        }
                                        .disabled(service.isBusy)

                                        Spacer()

                                        BadgeChip(
                                            text: l10n.t(pref.resolvedFontMode.shortZh, pref.resolvedFontMode.shortEn),
                                            tint: pref.resolvedFontMode == .reset ? .secondary : .green
                                        )
                                    }
                                    .controlSize(.small)

                                    HStack(spacing: 8) {
                                        Picker("DPI:", selection: $selectedDPI) {
                                            Text("96 (100%)").tag(96)
                                            Text("120 (125%)").tag(120)
                                            Text("144 (150%)").tag(144)
                                            Text("192 (200%)").tag(192)
                                        }
                                        .frame(width: 170)

                                        Button(l10n.t("应用 DPI", "Apply DPI")) {
                                            showConsole = true
                                            Task { _ = await service.applyDPI(prefixPath: pref.path, wineRoot: pref.wineRoot, crossoverBottle: nil, dpi: selectedDPI) }
                                        }
                                        .disabled(service.isBusy)

                                        Spacer()

                                        Toggle(
                                            l10n.t("RetinaMode 高分屏渲染", "RetinaMode HiDPI"),
                                            isOn: Binding(
                                                get: { pref.retinaMode },
                                                set: { enabled in
                                                    showConsole = true
                                                    Task {
                                                        _ = await service.applyRetinaMode(
                                                            prefixPath: pref.path,
                                                            wineRoot: pref.wineRoot,
                                                            crossoverBottle: nil,
                                                            enabled: enabled
                                                        )
                                                    }
                                                }
                                            )
                                        )
                                        .toggleStyle(.checkbox)
                                        .disabled(service.isBusy)
                                    }
                                    .controlSize(.small)

                                    VStack(spacing: 8) {
                                        fontOptionCard(
                                            number: "①",
                                            title: l10n.t("开源中/日文 TrueType 字库（霞鹜新晰黑）+ 字体平滑（推荐）", "Open-Source Chinese/Japanese TrueType Fonts (LXGW Neo XiHei Plus) + Font Smoothing (Recommended)"),
                                            subtitle: l10n.t(
                                                "首次使用时下载并缓存开源中/日文 TrueType 字库（霞鹜新晰黑）LXGWNeoXiHeiPlus.ttf，复制进容器 Fonts/，注册 TrueType 字体表与最小 FontLink / MS Shell Dlg 回退（零暴力 Replacements），同时清理旧版 .otf 与 macOS .ttc 软链。韩文需导入自定义字体或运行 winetricks cjkfonts。",
                                                "Downloads and caches the Open-Source Chinese/Japanese TrueType Fonts (LXGW Neo XiHei Plus), LXGWNeoXiHeiPlus.ttf, on first use and copies it into Fonts/ with TrueType registration, minimal FontLink & MS Shell Dlg fallback (zero Replacements), while removing legacy .otf and macOS .ttc symlinks. Korean requires importing custom fonts or running winetricks cjkfonts."
                                            ),
                                            isActive: pref.resolvedFontMode == .noto
                                        ) {
                                            Button {
                                                showConsole = true
                                                Task {
                                                    _ = await service.applyCJKFonts(
                                                        prefixPath: pref.path,
                                                        wineRoot: pref.wineRoot,
                                                        crossoverBottle: nil,
                                                        mode: "noto",
                                                        smooth: selectedFontSmooth.rawValue,
                                                        dpi: selectedDPI
                                                    )
                                                }
                                            } label: {
                                                Label(l10n.t("一键配置中/日文字库（霞鹜新晰黑）+ 平滑", "Apply Chinese/Japanese Fonts (LXGW Neo XiHei Plus) + Smooth"), systemImage: "sparkles")
                                            }
                                            .buttonStyle(.borderedProminent)
                                            .disabled(service.isBusy)
                                        }

                                        fontOptionCard(
                                            number: "②",
                                            title: l10n.t("导入 Windows 原版字体目录（零映射，视觉小说最佳）", "Import Windows Fonts Directory (Zero Substitutions, VN Best)"),
                                            subtitle: l10n.t(
                                                "直接导入 Windows C:\\Windows\\Fonts 文件夹（或单文件 .ttf/.otf/.ttc）到容器，并自动清空全部 FontSubstitutes / Replacements，实现 100% 原生微软雅黑 / 宋体 / MS Gothic / Meiryo 体验。",
                                                "Copies a Windows Fonts folder (or single .ttf/.otf/.ttc) into Fonts/ and clears all FontSubstitutes/Replacements for 100% native Windows font behavior."
                                            ),
                                            isActive: pref.resolvedFontMode == .windowsNative
                                        ) {
                                            HStack(spacing: 6) {
                                                Button {
                                                    importWindowsFontsDirPrompt(for: pref)
                                                } label: {
                                                    Label(l10n.t("选择 Windows Fonts 目录", "Import Windows Fonts Dir"), systemImage: "folder.badge.plus")
                                                }
                                                .buttonStyle(.borderedProminent)
                                                .disabled(service.isBusy)

                                                Button {
                                                    importCustomFontsPrompt(for: pref)
                                                } label: {
                                                    Label(l10n.t("单个字体文件", "Add Font File"), systemImage: "plus.circle")
                                                }
                                                .disabled(service.isBusy)

                                                Button(l10n.t("清空映射", "Clear Overrides")) {
                                                    showConsole = true
                                                    Task {
                                                        _ = await service.applyCJKFonts(
                                                            prefixPath: pref.path,
                                                            wineRoot: pref.wineRoot,
                                                            crossoverBottle: nil,
                                                            mode: "reset",
                                                            smooth: selectedFontSmooth.rawValue
                                                        )
                                                    }
                                                }
                                                .disabled(service.isBusy)
                                            }
                                        }

                                        fontOptionCard(
                                            number: "③",
                                            title: l10n.t("Winetricks 标准字库 (fakechinese / cjkfonts)", "Winetricks Standard Fonts (fakechinese / cjkfonts)"),
                                            subtitle: l10n.t(
                                                "兼容旧版安装器或特定国产软件的 Winetricks 传统字库方案。韩文需导入自定义字体或运行 winetricks cjkfonts。",
                                                "Community winetricks font verbs for legacy installers and older CN/JP software. Korean requires importing custom fonts or running winetricks cjkfonts."
                                            ),
                                            isActive: false
                                        ) {
                                            HStack(spacing: 6) {
                                                Button("Winetricks fakechinese") {
                                                    showConsole = true
                                                    Task { _ = await service.runWinetricks(prefixPath: pref.path, wineRoot: pref.wineRoot, preset: nil, verbs: ["fakechinese"]) }
                                                }
                                                .disabled(service.isBusy)

                                                Button("Winetricks cjkfonts") {
                                                    showConsole = true
                                                    Task { _ = await service.runWinetricks(prefixPath: pref.path, wineRoot: pref.wineRoot, preset: nil, verbs: ["cjkfonts"]) }
                                                }
                                                .disabled(service.isBusy)
                                            }
                                        }
                                    }
                                    .controlSize(.small)

                                    Divider()

                                    DisclosureGroup(
                                        isExpanded: $showInstalledFontsDisclosure,
                                        content: {
                                            VStack(alignment: .leading, spacing: 8) {
                                                HStack(spacing: 8) {
                                                    TextField(
                                                        l10n.t("搜索字体文件名或族名…", "Filter by filename or family…"),
                                                        text: $fontSearchText
                                                    )
                                                    .textFieldStyle(.roundedBorder)
                                                    .frame(maxWidth: 240)

                                                    Toggle(l10n.t("显示已缓存的中/日文字库（霞鹜新晰黑）", "Show Cached Chinese/Japanese Fonts (LXGW Neo XiHei Plus)"), isOn: $showBuiltinFonts)
                                                        .toggleStyle(.checkbox)
                                                        .font(.caption2)

                                                    Spacer()

                                                    Button(l10n.t("打开 Fonts 目录", "Open Fonts")) {
                                                        service.revealInFinder(path: pref.path + "/drive_c/windows/Fonts")
                                                    }
                                                }
                                                .controlSize(.small)

                                                let query = fontSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
                                                let visibleFonts = service.selectedPrefixFonts.filter { font in
                                                    let typeOK = showBuiltinFonts || shouldShowInstalledFont(font, hasQuery: !query.isEmpty)
                                                    guard typeOK else { return false }
                                                    if query.isEmpty { return true }
                                                    if font.filename.localizedCaseInsensitiveContains(query) { return true }
                                                    return font.families.contains { $0.localizedCaseInsensitiveContains(query) }
                                                }
                                                if visibleFonts.isEmpty {
                                                    Text(l10n.t(
                                                        "没有匹配的已安装字体。勾选「显示已缓存的中/日文字库（霞鹜新晰黑）」可查看缓存字体，或从上方方案 ② 导入字体。",
                                                        "No matching fonts. Toggle 'Show Cached Chinese/Japanese Fonts (LXGW Neo XiHei Plus)' or import fonts via Option ② above."
                                                    ))
                                                    .font(.caption2)
                                                    .foregroundStyle(.secondary)
                                                } else {
                                                    ScrollView {
                                                        LazyVStack(spacing: 4) {
                                                            ForEach(visibleFonts) { font in
                                                                HStack(spacing: 8) {
                                                                    Image(systemName: font.custom ? "doc.text.fill" : "textformat")
                                                                        .font(.caption)
                                                                        .foregroundStyle(font.custom ? Color.accentColor : Color.secondary)
                                                                    Text(font.filename)
                                                                        .font(.caption.monospaced())
                                                                        .lineLimit(1)
                                                                    if !font.families.isEmpty {
                                                                        Text("(\(font.families.joined(separator: ", ")))")
                                                                            .font(.caption2)
                                                                            .foregroundStyle(.secondary)
                                                                            .lineLimit(1)
                                                                    }
                                                                    Spacer()
                                                                    BadgeChip(
                                                                        text: font.custom ? l10n.t("自定义/Windows", "Custom/Win") : l10n.t("霞鹜新晰黑", "LXGW Neo XiHei Plus"),
                                                                        tint: font.custom ? .blue : .green
                                                                    )
                                                                    Button {
                                                                        Task { _ = await service.removeCustomFont(prefixPath: pref.path, filename: font.filename) }
                                                                    } label: {
                                                                        Image(systemName: "trash")
                                                                            .foregroundStyle(.red)
                                                                    }
                                                                    .buttonStyle(.borderless)
                                                                    .help(l10n.t("从容器 Fonts/ 删除", "Remove from Fonts/"))
                                                                    .disabled(service.isBusy)
                                                                }
                                                                .padding(.horizontal, 8)
                                                                .padding(.vertical, 4)
                                                                .background(RoundedRectangle(cornerRadius: 5).fill(Color(nsColor: .controlBackgroundColor)))
                                                            }
                                                        }
                                                    }
                                                    .frame(maxHeight: 220)
                                                }
                                            }
                                            .padding(.top, 6)
                                        },
                                        label: {
                                            HStack(spacing: 8) {
                                                Text(l10n.t(
                                                    "已安装字体 (共 \(service.selectedPrefixFonts.count) 个，自定义 \(pref.customFonts.count) 个)",
                                                    "Installed Fonts (\(service.selectedPrefixFonts.count) total, \(pref.customFonts.count) custom)"
                                                ))
                                                .font(.caption.bold())
                                                Spacer()
                                            }
                                        }
                                    )
                                }
                                .padding(6)
                            }

                            GroupBox(l10n.t("依赖库市场与自动化管线 (Winetricks)", "Runtime Catalog & Pipeline (Winetricks)")) {
                                VStack(alignment: .leading, spacing: 10) {
                                    HStack(spacing: 8) {
                                        Button {
                                            showConsole = true
                                            Task { _ = await service.runWinetricks(prefixPath: pref.path, wineRoot: pref.wineRoot, preset: "app", verbs: []) }
                                        } label: {
                                            Label(l10n.t("一键配置：日常软件预设", "Apply Daily App Preset"), systemImage: "macwindow.badge.plus")
                                        }
                                        .buttonStyle(.borderedProminent)
                                        .disabled(service.isBusy)

                                        Button {
                                            showConsole = true
                                            Task { _ = await service.runWinetricks(prefixPath: pref.path, wineRoot: pref.wineRoot, preset: "game", verbs: []) }
                                        } label: {
                                            Label(l10n.t("一键配置：3D 游戏预设", "Apply 3D Game Preset"), systemImage: "gamecontroller.fill")
                                        }
                                        .disabled(service.isBusy)

                                        if service.isBusy {
                                            ProgressView().controlSize(.small)
                                            if !service.prefixTaskStatus.isEmpty {
                                                Text(service.prefixTaskStatus)
                                                    .font(.caption2)
                                                    .foregroundStyle(.secondary)
                                                    .lineLimit(1)
                                            }
                                            if service.canCancelPrefixTask {
                                                Button(l10n.t("取消任务", "Cancel Task"), role: .destructive) {
                                                    service.cancelActivePrefixTask()
                                                }
                                                .controlSize(.mini)
                                            }
                                        }
                                        Spacer()
                                    }
                                    .controlSize(.small)

                                    if service.isBusy && service.prefixTaskProgress > 0 {
                                        ProgressView(value: service.prefixTaskProgress, total: 1.0)
                                            .progressViewStyle(.linear)
                                    }

                                    if service.winetricksStepTotal > 0 {
                                        VStack(alignment: .leading, spacing: 4) {
                                            HStack {
                                                Text(l10n.t(
                                                    "正在安装运行库 (\(service.winetricksStepIndex)/\(service.winetricksStepTotal))：\(service.winetricksCurrentVerb)",
                                                    "Installing verb (\(service.winetricksStepIndex)/\(service.winetricksStepTotal)): \(service.winetricksCurrentVerb)"
                                                ))
                                                .font(.caption2.bold())
                                                Spacer()
                                            }
                                            ProgressView(value: Double(service.winetricksStepIndex), total: Double(max(1, service.winetricksStepTotal)))
                                                .progressViewStyle(.linear)
                                        }
                                    }

                                    Divider()

                                    VStack(alignment: .leading, spacing: 10) {
                                        ForEach(verbCategories) { cat in
                                            VStack(alignment: .leading, spacing: 5) {
                                                Text(l10n.t(cat.titleZh, cat.titleEn))
                                                    .font(.caption.bold())
                                                    .foregroundStyle(.secondary)
                                                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 5) {
                                                    ForEach(cat.verbs, id: \.id) { item in
                                                        let installed = pref.winetricksApplied.contains(item.id)
                                                        Toggle(isOn: Binding(
                                                            get: { selectedVerbs.contains(item.id) },
                                                            set: { if $0 { selectedVerbs.insert(item.id) } else { selectedVerbs.remove(item.id) } }
                                                        )) {
                                                            HStack(spacing: 5) {
                                                                Text(l10n.t(item.descZh, item.descEn)).font(.caption)
                                                                if installed {
                                                                    BadgeChip(text: l10n.t("已安装", "Installed"), tint: .green)
                                                                }
                                                            }
                                                        }
                                                    }
                                                }
                                            }
                                            if cat.id != verbCategories.last?.id {
                                                Divider()
                                            }
                                        }
                                    }

                                    HStack {
                                        Button(l10n.t("批量静默安装已选 (\(selectedVerbs.count))", "Install Checked (\(selectedVerbs.count))")) {
                                            showConsole = true
                                            let list = Array(selectedVerbs).sorted()
                                            Task { _ = await service.runWinetricks(prefixPath: pref.path, wineRoot: pref.wineRoot, preset: nil, verbs: list) }
                                        }
                                        .buttonStyle(.borderedProminent)
                                        .controlSize(.small)
                                        .disabled(service.isBusy || selectedVerbs.isEmpty)

                                        Spacer()

                                        Button {
                                            showConsole.toggle()
                                        } label: {
                                            Label(l10n.t("控制台日志", "Console"), systemImage: showConsole ? "chevron.down" : "chevron.up")
                                        }
                                        .controlSize(.small)
                                    }
                                }
                                .padding(6)
                            }
                        }
                        .padding(14)
                    }
                } else {
                    ContentUnavailableView(
                        l10n.t("请选择或新建一个独立容器", "Select or Create a Prefix"),
                        systemImage: "shippingbox",
                        description: Text(l10n.t("可为日常软件与 3D 游戏分别创建隔离的 Wine 容器。", "Create isolated Wine prefixes for daily apps and 3D games."))
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)

            if showConsole {
                Divider()
                ScrollView {
                    Text(service.consoleLog.isEmpty ? l10n.t("就绪。", "Ready.") : service.consoleLog)
                        .font(.system(.caption, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .textSelection(.enabled)
                }
                .frame(height: 130)
                .background(Color(nsColor: .textBackgroundColor))
            }
        }
    }

    private var enginesBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                GroupBox(l10n.t("已检测到的独立 Wine 引擎 (\(service.detectedWineEngines.count))", "Detected Standalone Wine Engines (\(service.detectedWineEngines.count))")) {
                    VStack(alignment: .leading, spacing: 8) {
                        if service.detectedWineEngines.isEmpty {
                            Text(l10n.t(
                                "未检测到可用独立 Wine。点击右上角「拉取 Gcenx Releases」在线下载安装，或导入本地 .tar.xz / .app。",
                                "No standalone Wine detected. Fetch Gcenx Releases or import a local .tar.xz / .app."
                            ))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        } else {
                            ForEach(service.detectedWineEngines) { eng in
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) {
                                            Text(eng.name).font(.subheadline.weight(.semibold))
                                            BadgeChip(text: "v\(eng.version)", tint: .blue)
                                            BadgeChip(text: eng.source, tint: .secondary)
                                            BadgeChip(text: eng.hasUnixLibs ? "unixlib OK" : "no unixlib", tint: eng.hasUnixLibs ? .green : .orange)
                                        }
                                        Text(eng.wineRoot)
                                            .font(.caption2.monospaced())
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                    }
                                    Spacer()
                                    Button(l10n.t("在 Finder 打开", "Reveal")) {
                                        service.revealInFinder(path: eng.appPath ?? eng.wineRoot)
                                    }
                                    .controlSize(.small)
                                }
                                Divider()
                            }
                        }
                    }
                    .padding(6)
                }

                if service.isDownloadingEngine {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Image(systemName: service.downloadPhase == "extracting" ? "archivebox.fill" : "arrow.down.circle.fill")
                                .foregroundStyle(Color.accentColor)
                            Text(service.downloadPhase == "extracting"
                                 ? l10n.t("正在解压并校验 Wine 引擎…", "Extracting & Verifying Wine Engine…")
                                 : l10n.t("正在下载 Wine 引擎…", "Downloading Wine Engine…"))
                                .font(.caption.bold())
                            Spacer()
                            Text(service.downloadStatusText)
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        if service.downloadPhase == "downloading" {
                            ProgressView(value: service.downloadProgress, total: 1.0)
                                .progressViewStyle(.linear)
                        } else {
                            ProgressView()
                                .progressViewStyle(.linear)
                        }
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.10)))
                }

                GroupBox(l10n.t("Gcenx macOS_Wine_builds 发布列表", "Gcenx macOS_Wine_builds Releases")) {
                    VStack(alignment: .leading, spacing: 8) {
                        if service.gcenxReleases.isEmpty {
                            Text(l10n.t("点击右上角「拉取 Gcenx Releases」从 GitHub 获取最新 Wine Staging / Devel 版本。", "Click 'Fetch Gcenx Releases' above to query available macOS Wine builds."))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(service.gcenxReleases) { rel in
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("\(rel.name) (\(rel.tagName))")
                                        .font(.subheadline.weight(.semibold))
                                    ForEach(rel.assets) { asset in
                                        HStack {
                                            Text("\(asset.name) · \(formatByteCount(asset.size))")
                                                .font(.caption.monospaced())
                                            Spacer()
                                            Button(l10n.t("下载并安装", "Download & Install")) {
                                                Task { _ = await service.downloadAndInstallGcenxAsset(asset, tagName: rel.tagName) }
                                            }
                                            .controlSize(.small)
                                            .disabled(service.isDownloadingEngine)
                                        }
                                    }
                                    Divider()
                                }
                            }
                        }
                    }
                    .padding(6)
                }
            }
            .padding(14)
        }
    }

    private var layersBody: some View {
        let d3d = service.graphicsLayers.first(where: { $0.kind == "d3dmetal" })
        let dxvk = service.graphicsLayers.first(where: { $0.kind == "dxvk" })
        let dxmt = service.graphicsLayers.first(where: { $0.kind == "dxmt" })

        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(l10n.t(
                    "第三方图形转译层独立存放在 ~/Library/Application Support/Port86/Layers/{dxvk,dxmt}/，运行时通过独立 Wine 覆盖层挂载，绝不覆盖容器 system32 或与内置 D3DMetal-x86 互相污染。",
                    "Third-party graphics translation layers live strictly isolated under ~/Library/Application Support/Port86/Layers/{dxvk,dxmt}/ and mount via dedicated Wine overlays without touching prefix system32 or D3DMetal-x86."
                ))
                .font(.caption)
                .foregroundStyle(.secondary)

                if service.isInstallingLayer {
                    let layerTitle = service.activeLayerKind == "dxvk" ? "DXVK-macOS" : (service.activeLayerKind == "dxmt" ? "DXMT" : service.activeLayerKind)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Image(systemName: service.layerDownloadPhase == "extracting" ? "archivebox.fill" : "arrow.down.circle.fill")
                                .foregroundStyle(Color.accentColor)
                            Text(service.layerDownloadPhase == "extracting"
                                 ? l10n.t("正在解压并校验 \(layerTitle)…", "Extracting & Verifying \(layerTitle)…")
                                 : l10n.t("正在下载 \(layerTitle)…", "Downloading \(layerTitle)…"))
                                .font(.caption.bold())
                            Spacer()
                            Text(service.layerDownloadStatusText)
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        if service.layerDownloadPhase == "downloading" {
                            ProgressView(value: service.layerDownloadProgress, total: 1.0)
                                .progressViewStyle(.linear)
                        } else {
                            ProgressView()
                                .progressViewStyle(.linear)
                        }
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.10)))
                }

                GroupBox(l10n.t("1. D3DMetal-x86（主力 · DX10/11/12 → Metal 3）", "1. D3DMetal-x86 (Primary · DX10/11/12 → Metal 3)")) {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text("D3DMetal-x86")
                                    .font(.subheadline.weight(.semibold))
                                let ok = d3d?.installed ?? !service.resolvedRuntimePath.isEmpty
                                BadgeChip(
                                    text: ok ? l10n.t("已内置可用", "Built-in Ready") : l10n.t("未检测到", "Not Found"),
                                    tint: ok ? .green : .orange
                                )
                            }
                            Text(l10n.t(
                                "Mullion 自研 Direct-to-Metal 运行时，支持 Direct3D 10/11/12 与 DXGI，默认推荐用于 3D 游戏与现代软件。",
                                "Mullion Direct-to-Metal runtime for Direct3D 10/11/12 & DXGI. Recommended default for 3D games and modern apps."
                            ))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            let rtPath = d3d?.path ?? service.resolvedRuntimePath
                            if !rtPath.isEmpty {
                                Text(rtPath)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }
                        Spacer()
                        let rtPath = d3d?.path ?? service.resolvedRuntimePath
                        if !rtPath.isEmpty {
                            Button(l10n.t("在 Finder 打开", "Reveal")) {
                                service.revealInFinder(path: rtPath)
                            }
                            .controlSize(.small)
                        }
                    }
                    .padding(6)
                }

                thirdPartyLayerGroup(
                    kind: "dxvk",
                    title: l10n.t("2. DXVK-macOS（DX10/11 → Vulkan → MoltenVK）", "2. DXVK-macOS (DX10/11 → Vulkan → MoltenVK)"),
                    subtitle: l10n.t(
                        "仓库：Gcenx/DXVK-macOS。仅需内置 Wine 引擎自带的 MoltenVK/Vulkan 即可运行 DX10/11。Port86 运行时自动设置 MVK_CONFIG_USE_METAL_ARGUMENT_BUFFERS=0 避免 Intel+AMD GPU 掉帧，并在开启 HUD 时启用 DXVK_HUD=fps,devinfo。",
                        "Repo: Gcenx/DXVK-macOS. Translates DX10/11 via MoltenVK. Port86 automatically sets MVK_CONFIG_USE_METAL_ARGUMENT_BUFFERS=0 to avoid Intel+AMD frame-pacing stalls and DXVK_HUD=fps,devinfo when HUD is enabled."
                    ),
                    status: dxvk,
                    releases: service.dxvkReleases
                )

                thirdPartyLayerGroup(
                    kind: "dxmt",
                    title: l10n.t("3. DXMT（实验性 Intel Mac · DX10/11 → 原生 Metal）", "3. DXMT (Experimental Intel Mac · DX10/11 → Native Metal)"),
                    subtitle: l10n.t(
                        "仓库：3Shain/dxmt（v0.72+ 实验性支持 Intel Mac）。通过完全隔离的覆盖层挂载 dxmt 自带 winemetal.so 与 DLL，与 D3DMetal-x86 互不冲突；开启 HUD 时同时使用 Metal Performance HUD。",
                        "Repo: 3Shain/dxmt (v0.72+ experimental Intel Mac support). Mounts its own winemetal.so and builtin DLLs inside an isolated overlay without touching D3DMetal-x86."
                    ),
                    status: dxmt,
                    releases: service.dxmtReleases
                )
            }
            .padding(14)
        }
        .confirmationDialog(
            l10n.t("确认移除图形转译层？", "Remove Graphics Layer?"),
            isPresented: Binding(
                get: { pendingRemoveLayerKind != nil },
                set: { if !$0 { pendingRemoveLayerKind = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let kind = pendingRemoveLayerKind {
                Button(l10n.t("仍然移除 \(kind.uppercased())", "Remove \(kind.uppercased()) Anyway"), role: .destructive) {
                    pendingRemoveLayerKind = nil
                    Task { _ = await service.removeLayer(kind: kind) }
                }
            }
            Button(l10n.t("取消", "Cancel"), role: .cancel) {
                pendingRemoveLayerKind = nil
            }
        } message: {
            if let kind = pendingRemoveLayerKind {
                let count = store.items.filter { $0.graphicsBackend.rawValue == kind }.count
                Text(l10n.t(
                    "应用库中仍有 \(count) 个条目配置为使用 \(kind.uppercased())。移除后这些程序将无法启动，直到重新安装或切换渲染后端。",
                    "\(count) library item(s) still reference \(kind.uppercased()). Removing it will prevent them from launching until reinstalled or switched."
                ))
            }
        }
    }

    @ViewBuilder
    private func thirdPartyLayerGroup(
        kind: String,
        title: String,
        subtitle: String,
        status: GraphicsLayerStatus?,
        releases: [GcenxRelease]
    ) -> some View {
        let installed = status?.installed ?? false
        let installPath = status?.path ?? service.defaultLayersRoot.appendingPathComponent(kind).path

        GroupBox(title) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            BadgeChip(
                                text: installed ? l10n.t("已安装", "Installed") : l10n.t("未安装", "Not Installed"),
                                tint: installed ? .green : .secondary
                            )
                            if installed, let ver = status?.version, !ver.isEmpty {
                                BadgeChip(text: ver, tint: .blue)
                            }
                            if installed, status?.hasI386 == true {
                                BadgeChip(text: l10n.t("32+64位", "32+64-bit"), tint: .teal)
                            }
                        }
                        Text(subtitle)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(installPath)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 6) {
                        HStack(spacing: 6) {
                            Button {
                                Task { await service.fetchLayerReleases(kind: kind) }
                            } label: {
                                Label(l10n.t("拉取 Releases", "Fetch Releases"), systemImage: "arrow.down.circle")
                            }
                            .controlSize(.small)
                            .disabled(service.isFetchingLayerReleases)

                            Button {
                                importLocalLayerPrompt(kind: kind)
                            } label: {
                                Label(l10n.t("本地导入…", "Import Local…"), systemImage: "folder.badge.plus")
                            }
                            .controlSize(.small)
                            .disabled(service.isInstallingLayer)
                        }
                        if installed {
                            HStack(spacing: 6) {
                                Button(l10n.t("在 Finder 打开", "Reveal")) {
                                    service.revealInFinder(path: installPath)
                                }
                                .controlSize(.small)

                                Button(l10n.t("移除", "Remove"), role: .destructive) {
                                    let dependentCount = store.items.filter { $0.graphicsBackend.rawValue == kind }.count
                                    if dependentCount > 0 {
                                        pendingRemoveLayerKind = kind
                                    } else {
                                        Task { _ = await service.removeLayer(kind: kind) }
                                    }
                                }
                                .controlSize(.small)
                                .disabled(service.isInstallingLayer)
                            }
                        }
                    }
                }

                if !releases.isEmpty {
                    Divider()
                    VStack(alignment: .leading, spacing: 6) {
                        Text(l10n.t("GitHub Releases (*-builtin)", "GitHub Releases (*-builtin)"))
                            .font(.caption.bold())
                        ForEach(releases.prefix(5)) { rel in
                            VStack(alignment: .leading, spacing: 3) {
                                Text("\(rel.name.isEmpty ? rel.tagName : rel.name) (\(rel.tagName))")
                                    .font(.caption.weight(.semibold))
                                ForEach(rel.assets) { asset in
                                    HStack {
                                        Text("\(asset.name) · \(formatByteCount(asset.size))")
                                            .font(.caption2.monospaced())
                                        Spacer()
                                        Button(l10n.t("下载并安装", "Download & Install")) {
                                            Task { _ = await service.downloadAndInstallLayer(kind: kind, asset: asset, tagName: rel.tagName) }
                                        }
                                        .controlSize(.mini)
                                        .disabled(service.isInstallingLayer)
                                    }
                                }
                            }
                            if rel.id != releases.prefix(5).last?.id {
                                Divider()
                            }
                        }
                    }
                }
            }
            .padding(6)
        }
    }

    private func importLocalLayerPrompt(kind: String) {
        let p = NSOpenPanel()
        p.canChooseFiles = true
        p.canChooseDirectories = true
        p.allowsMultipleSelection = false
        p.allowedContentTypes = [
            UTType(filenameExtension: "gz") ?? .data,
            UTType(filenameExtension: "xz") ?? .data,
            UTType(filenameExtension: "tgz") ?? .data,
            UTType(filenameExtension: "tar") ?? .data,
            .folder,
        ]
        p.message = l10n.t(
            "选择 *-builtin.tar.gz / .tar.xz 压缩包或已解压的目录（需含 x86_64-windows/*.dll）",
            "Choose a *-builtin.tar.gz/.tar.xz archive or extracted folder containing x86_64-windows/*.dll"
        )
        if p.runModal() == .OK, let u = p.url {
            Task { _ = await service.importLocalLayer(kind: kind, url: u) }
        }
    }

    @ViewBuilder
    private func fontOptionCard<Action: View>(
        number: String,
        title: String,
        subtitle: String,
        isActive: Bool,
        @ViewBuilder action: () -> Action
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(number)
                    .font(.caption.bold())
                    .foregroundStyle(Color.accentColor)
                Text(title)
                    .font(.caption.bold())
                if isActive {
                    BadgeChip(text: l10n.t("当前启用", "Active"), tint: .green)
                }
                Spacer()
            }
            Text(subtitle)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            action()
        }
        .padding(9)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color(nsColor: .controlBackgroundColor))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(isActive ? Color.green.opacity(0.6) : Color.secondary.opacity(0.18), lineWidth: 1)
                )
        )
    }

    private func importWindowsFontsDirPrompt(for pref: PrefixSummary) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = l10n.t(
            "选择包含 Windows 字体的文件夹（例如 C:\\Windows\\Fonts 的拷贝）",
            "Choose a folder containing Windows .ttf/.otf/.ttc font files"
        )
        if panel.runModal() == .OK, let dirURL = panel.url {
            showConsole = true
            Task {
                _ = await service.importWindowsFontsDirectory(
                    prefixPath: pref.path,
                    wineRoot: pref.wineRoot,
                    crossoverBottle: nil,
                    directoryURL: dirURL,
                    smooth: selectedFontSmooth.rawValue
                )
            }
        }
    }

    private func shouldShowInstalledFont(_ font: PrefixFontItem, hasQuery: Bool) -> Bool {
        hasQuery || font.custom
    }

    private func importCustomFontsPrompt(for pref: PrefixSummary) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [
            UTType(filenameExtension: "ttf") ?? .data,
            UTType(filenameExtension: "otf") ?? .data,
            UTType(filenameExtension: "ttc") ?? .data,
        ]
        if panel.runModal() == .OK, !panel.urls.isEmpty {
            showConsole = true
            Task { _ = await service.addCustomFonts(prefixPath: pref.path, urls: panel.urls) }
        }
    }

    private func importLocalEnginePrompt() {
        let p = NSOpenPanel()
        p.canChooseFiles = true
        p.canChooseDirectories = true
        p.allowsMultipleSelection = false
        if p.runModal() == .OK, let u = p.url {
            Task { _ = await service.importLocalWineEngine(url: u) }
        }
    }

    private func availableDriveLetters(for pref: PrefixSummary) -> [String] {
        let used = Set(pref.drives.map { $0.letter.uppercased() })
        return (68...89) // D..Y
            .compactMap { UnicodeScalar($0).map { String($0) } }
            .filter { !used.contains($0) }
    }

    private func firstAvailableDriveLetter(for pref: PrefixSummary) -> String {
        availableDriveLetters(for: pref).first ?? "D"
    }

    private func addDriveMappingPrompt(for pref: PrefixSummary) {
        let letter = newDriveLetter
        let p = NSOpenPanel()
        p.canChooseFiles = false
        p.canChooseDirectories = true
        p.allowsMultipleSelection = false
        p.message = l10n.t(
            "选择要挂载为 \(letter): 盘的宿主机目录",
            "Choose a host folder to map as \(letter): drive"
        )
        if p.runModal() == .OK, let u = p.url {
            showConsole = true
            Task {
                _ = await service.managePrefixDrives(prefixPath: pref.path, setMapping: (letter, u))
            }
        }
    }
}

struct CreatePrefixSheet: View {
    @ObservedObject var service: BackendService
    @EnvironmentObject var l10n: L10n
    @Environment(\.dismiss) private var dismiss

    @State private var name: String = "DailyApps"
    @State private var wineRoot: String = ""
    @State private var cjkFonts: Bool = true
    @State private var fontSmooth: FontSmoothMode = .rgb
    @State private var dpi: Int = 96
    @State private var preset: String = "app"

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(l10n.t("新建独立 Wine 容器", "Create Standalone Wine Prefix"))
                .font(.headline)

            if service.detectedWineEngines.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(l10n.t("未检测到独立 Wine 引擎，请先到「Wine 引擎管理」下载 Gcenx Wine。", "No standalone Wine engine detected. Download Gcenx Wine first."))
                        .font(.caption)
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.orange.opacity(0.14)))
            }

            TextField(l10n.t("容器名称（如 DailyApps 或 Games）", "Prefix Name"), text: $name)
                .textFieldStyle(.roundedBorder)

            Picker(l10n.t("Wine 引擎：", "Wine Engine:"), selection: $wineRoot) {
                ForEach(service.detectedWineEngines) { eng in
                    Text("\(eng.name) (v\(eng.version))").tag(eng.wineRoot)
                }
            }

            SettingToggleRow(
                title: l10n.t("霞鹜新晰黑中/日文字库", "LXGW Neo XiHei Chinese/Japanese Fonts"),
                subtitle: l10n.t(
                    "首次使用自动下载缓存开源 TrueType 字库并启用字体平滑（推荐，零暴力替换）。韩文需导入自定义字体或运行 winetricks cjkfonts。",
                    "Downloads and caches the open-source TrueType font on first use and applies font smoothing (Recommended, Zero Replacements). Korean requires importing custom fonts or running winetricks cjkfonts."
                ),
                isOn: $cjkFonts
            )

            Picker(l10n.t("字体抗锯齿 (FontSmoothing)：", "Font Smoothing:"), selection: $fontSmooth) {
                ForEach(FontSmoothMode.allCases) { sm in
                    Text(l10n.t(sm.labelZh, sm.labelEn)).tag(sm)
                }
            }

            Picker("DPI:", selection: $dpi) {
                Text("96 (100%)").tag(96)
                Text("120 (125%)").tag(120)
                Text("144 (150%)").tag(144)
                Text("192 (200%)").tag(192)
            }

            Picker(l10n.t("自动运行库预设：", "Winetricks Preset:"), selection: $preset) {
                Text(l10n.t("日常软件预设 (vcrun2022 + riched20 + gdiplus + corefonts)", "Daily App Preset")).tag("app")
                Text(l10n.t("3D 游戏预设 (vcrun2022 + d3dcompiler_47 + d3dcompiler_43)", "3D Game Preset")).tag("game")
                Text(l10n.t("暂不安装 Winetricks（仅初始化 + 中/日文字库）", "None (Init + Chinese/Japanese Fonts only)")).tag("none")
            }

            if service.isBusy {
                VStack(alignment: .leading, spacing: 6) {
                    if service.prefixTaskProgress > 0 {
                        ProgressView(value: service.prefixTaskProgress, total: 1.0)
                            .progressViewStyle(.linear)
                    } else {
                        ProgressView()
                            .progressViewStyle(.linear)
                    }
                    if !service.prefixTaskStatus.isEmpty {
                        Text(service.prefixTaskStatus)
                            .font(.caption2.bold())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }

            if !service.prefixTaskLog.isEmpty {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(service.prefixTaskLog)
                                .font(.system(.caption2, design: .monospaced))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(6)
                                .textSelection(.enabled)
                            Color.clear.frame(height: 1).id("createPrefixLogBottom")
                        }
                    }
                    .frame(height: 140)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
                    .onChange(of: service.prefixTaskLog) { _, _ in
                        proxy.scrollTo("createPrefixLogBottom", anchor: .bottom)
                    }
                }
            }

            HStack {
                Spacer()
                Button(l10n.t("取消", "Cancel")) {
                    if service.isBusy && service.canCancelPrefixTask {
                        service.cancelActivePrefixTask()
                    }
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                Button(l10n.t("创建", "Create")) {
                    Task {
                        let created = await service.createPrefix(
                            name: name,
                            wineRoot: wineRoot,
                            cjkFonts: cjkFonts,
                            fontMode: "noto",
                            fontSmooth: fontSmooth.rawValue,
                            dpi: dpi,
                            preset: preset,
                            noWinetricks: preset == "none"
                        )
                        if created != nil { dismiss() }
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || service.isBusy || (wineRoot.isEmpty && service.detectedWineEngines.isEmpty))
            }
        }
        .padding(18)
        .frame(width: 540)
        .onAppear {
            if wineRoot.isEmpty {
                wineRoot = service.detectedWineEngines.first?.wineRoot ?? ""
            }
        }
    }
}

struct DeletePrefixConfirmSheet: View {
    @ObservedObject var service: BackendService
    @ObservedObject var store: LibraryStore
    let prefix: PrefixSummary
    @EnvironmentObject var l10n: L10n
    @Environment(\.dismiss) private var dismiss

    @State private var removeLinkedItems: Bool = true
    @State private var isDeleting: Bool = false

    private var affectedItems: [LibraryItem] {
        store.items(forPrefixPath: prefix.path)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "trash.circle.fill")
                    .font(.title2)
                    .foregroundStyle(.red)
                Text(l10n.t("将独立 Wine 容器移至废纸篓？", "Move Wine Prefix to Trash?"))
                    .font(.headline)
            }

            Text(l10n.t(
                "仅将容器目录移入 macOS 废纸篓，并先解除 Port86Apps/ 下的符号链接，绝不删除外部原始绿色文件夹：\n\(prefix.path)",
                "Detaches symlinks under Port86Apps/ first and moves only the prefix to Trash without touching external folders:\n\(prefix.path)"
            ))
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

            if !affectedItems.isEmpty {
                GroupBox(l10n.t("受影响的应用库条目 (\(affectedItems.count) 项)", "Affected Library Items (\(affectedItems.count))")) {
                    VStack(alignment: .leading, spacing: 6) {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(affectedItems) { item in
                                    HStack(spacing: 6) {
                                        Image(systemName: "app.dashed")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                        Text(item.title)
                                            .font(.caption.weight(.medium))
                                        Spacer()
                                        Text(item.exePath)
                                            .font(.caption2.monospaced())
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                    }
                                }
                            }
                        }
                        .frame(maxHeight: 110)

                        Toggle(
                            l10n.t("同时从应用库移除以上 \(affectedItems.count) 个关联条目（推荐）", "Also remove these \(affectedItems.count) linked item(s) from Library (Recommended)"),
                            isOn: $removeLinkedItems
                        )
                        .font(.caption.bold())
                    }
                    .padding(6)
                }
            }

            HStack {
                Spacer()
                Button(l10n.t("取消", "Cancel")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(isDeleting)
                Button(l10n.t("移至废纸篓", "Move to Trash"), role: .destructive) {
                    isDeleting = true
                    Task {
                        for item in affectedItems where service.isItemRunning(item.id) {
                            await service.forceStopLibraryItem(item, killWineserver: false)
                        }
                        let ok = await service.deletePrefixDirectory(path: prefix.path)
                        if ok && removeLinkedItems {
                            store.deleteItems(forPrefixPath: prefix.path)
                        }
                        isDeleting = false
                        if ok { dismiss() }
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(isDeleting)
            }
        }
        .padding(18)
        .frame(width: 500)
    }
}

struct ClonePrefixSheet: View {
    @ObservedObject var service: BackendService
    let sourcePrefix: PrefixSummary
    @EnvironmentObject var l10n: L10n
    @Environment(\.dismiss) private var dismiss

    @State private var cloneName: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(l10n.t("APFS 瞬时克隆容器", "APFS Instant Prefix Clone"))
                .font(.headline)

            Text(l10n.t(
                "使用 macOS APFS 写时复制 (cp -cRP) 瞬间创建「\(sourcePrefix.name)」的独立副本，零额外磁盘占用，软链完好保留。非常适合安装运行库或未知软件前的安全快照。",
                "Uses macOS APFS copy-on-write (cp -cRP) to instantly clone '\(sourcePrefix.name)' with zero extra disk usage while keeping symlinks intact."
            ))
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

            TextField(l10n.t("新容器名称", "New Prefix Name"), text: $cloneName)
                .textFieldStyle(.roundedBorder)

            if service.isBusy {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(service.prefixTaskStatus)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            HStack {
                Spacer()
                Button(l10n.t("取消", "Cancel")) { dismiss() }
                Button(l10n.t("开始克隆", "Clone Now")) {
                    Task {
                        if await service.clonePrefix(sourcePath: sourcePrefix.path, newName: cloneName) {
                            dismiss()
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(cloneName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || service.isBusy)
            }
        }
        .padding(18)
        .frame(width: 460)
        .onAppear {
            cloneName = "\(sourcePrefix.name)-Backup"
        }
    }
}
