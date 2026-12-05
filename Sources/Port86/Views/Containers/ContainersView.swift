import AppKit
import Port86Kit
import SwiftUI
import UniformTypeIdentifiers

struct ContainersView: View {
    @ObservedObject var service: BackendService
    @ObservedObject var store: LibraryStore
    @EnvironmentObject var l10n: L10n

    @State private var selection: ContainerSelection?
    @State private var showCreatePrefix = false
    @State private var showClonePrefix = false
    @State private var showDeletePrefix = false
    @State private var advancedExpanded = false
    @State private var selectedWinver: PrefixWinverOption = .win10
    @State private var selectedDPI = 96
    @State private var selectedFontSmooth: FontSmoothMode = .rgb
    @State private var selectedWinetricksCategory: WinetricksCategory = .cpp
    @State private var selectedFontScriptID: String = "sc"
    @State private var selectedVerbs = ""
    @State private var dllOverrides = ""
    @State private var newDriveLetter = "D"

    private var selectedPrefix: PrefixSummary? {
        guard case let .wine(path) = selection else { return nil }
        return service.prefixes.first(where: { $0.path == path })
    }

    private var selectedBottle: BottleInfo? {
        guard case let .crossover(name) = selection else { return nil }
        return service.bottlesResponse?.bottles.first(where: { $0.bottle == name })
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HStack(spacing: 0) {
                containerList
                    .frame(width: 238)
                Divider()
                detail
            }
        }
        .onAppear {
            ensureSelection()
            applyRequestedContainer()
        }
        .onChange(of: service.prefixes.map(\.path)) { _, _ in ensureSelection() }
        .onChange(of: service.bottlesResponse?.bottles.map(\.bottle)) { _, _ in ensureSelection() }
        .onChange(of: service.selectedPrefixPath) { _, path in
            guard service.prefixes.contains(where: { $0.path == path }) else {
                return
            }
            selection = .wine(path)
        }
        .onChange(of: service.requestedContainerID) { _, _ in applyRequestedContainer() }
        .onChange(of: selection) { _, _ in loadSelectedConfiguration() }
        .sheet(isPresented: $showCreatePrefix) {
            CreatePrefixSheet(service: service)
                .environmentObject(l10n)
        }
        .sheet(isPresented: $showClonePrefix) {
            if let prefix = selectedPrefix {
                ClonePrefixSheet(service: service, sourcePrefix: prefix)
                    .environmentObject(l10n)
            }
        }
        .sheet(isPresented: $showDeletePrefix) {
            if let prefix = selectedPrefix {
                DeletePrefixConfirmSheet(
                    service: service,
                    store: store,
                    prefix: prefix
                )
                .environmentObject(l10n)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(l10n.t("容器", "Containers"))
                    .font(.title2.bold())
                Text(l10n.t("Wine Prefix 与 CrossOver Bottle", "Wine prefixes and CrossOver bottles"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if service.isBusy {
                ProgressView().controlSize(.small)
            }
            Button {
                Task { await service.refreshBottles() }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.borderless)
            .help(l10n.t("刷新容器", "Refresh Containers"))
            Button {
                showCreatePrefix = true
            } label: {
                Label(l10n.t("新建容器", "New Container"), systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    private var containerList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 4) {
                containerGroupTitle(l10n.t("Wine 容器", "Wine Containers"))
                if service.prefixes.isEmpty {
                    emptyGroup(l10n.t("尚未创建 Wine 容器", "No Wine containers"))
                } else {
                    ForEach(service.prefixes) { prefix in
                        containerRow(
                            title: prefix.name,
                            subtitle: "\(prefix.resolvedWinver.rawValue) · DPI \(prefix.dpi)",
                            symbol: prefix.initialized ? "shippingbox.fill" : "shippingbox",
                            color: prefix.initialized ? .green : .secondary,
                            selected: selection == .wine(prefix.path)
                        ) {
                            selection = .wine(prefix.path)
                            service.selectedPrefixPath = prefix.path
                            Task { await service.refreshPrefixFonts(prefixPath: prefix.path) }
                        }
                    }
                }

                containerGroupTitle(l10n.t("CrossOver 容器", "CrossOver Containers"))
                    .padding(.top, 10)
                let bottles = service.bottlesResponse?.bottles ?? []
                if bottles.isEmpty {
                    emptyGroup(l10n.t("未检测到 CrossOver 容器", "No CrossOver bottles"))
                } else {
                    ForEach(bottles) { bottle in
                        containerRow(
                            title: bottle.bottle,
                            subtitle: bottle.installed
                                ? "D3DMetal-x86"
                                : l10n.t("原生容器", "Stock Bottle"),
                            symbol: bottle.installed ? "checkmark.seal.fill" : "shippingbox",
                            color: bottle.installed ? .green : .secondary,
                            selected: selection == .crossover(bottle.bottle)
                        ) {
                            selection = .crossover(bottle.bottle)
                            service.selectBottle(bottle)
                        }
                    }
                }
            }
            .padding(8)
        }
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.45))
    }

    @ViewBuilder
    private var detail: some View {
        if let prefix = selectedPrefix {
            wineDetail(prefix)
        } else if let bottle = selectedBottle {
            crossOverDetail(bottle)
        } else {
            ContentUnavailableView(
                l10n.t("选择一个容器", "Select a Container"),
                systemImage: "shippingbox",
                description: Text(l10n.t(
                    "从左侧选择 Wine 容器或 CrossOver 容器。",
                    "Choose a Wine or CrossOver container from the sidebar."
                ))
            )
        }
    }

    private func wineDetail(_ prefix: PrefixSummary) -> some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    containerStatus(
                        title: prefix.name,
                        subtitle: prefix.path,
                        ready: prefix.initialized
                    )
                    linkedItemsSection(
                        store.items.filter {
                            $0.runnerMode == .customWine
                                && $0.winePrefix == prefix.path
                        }
                    )

                    HStack(spacing: 8) {
                        Button(l10n.t("打开 C 盘", "Open C: Drive")) {
                            service.revealInFinder(path: prefix.path + "/drive_c")
                        }
                        Button(l10n.t("在终端中打开", "Open in Terminal")) {
                            Task {
                                await service.launchPrefixTool(
                                    prefixPath: prefix.path,
                                    wineRoot: prefix.wineRoot,
                                    crossoverBottle: nil,
                                    tool: "terminal"
                                )
                            }
                        }
                        Menu(l10n.t("Windows 工具", "Windows Tools")) {
                            Button("winecfg") {
                                launchTool("winecfg", prefix: prefix, bottle: nil)
                            }
                            Button("regedit") {
                                launchTool("regedit", prefix: prefix, bottle: nil)
                            }
                            Button("taskmgr") {
                                launchTool("taskmgr", prefix: prefix, bottle: nil)
                            }
                            Button("uninstaller") {
                                launchTool("uninstaller", prefix: prefix, bottle: nil)
                            }
                        }
                        Button(l10n.t("修复运行库", "Repair Runtimes")) {
                            Task {
                                _ = await service.runWinetricks(
                                    prefixPath: prefix.path,
                                    wineRoot: prefix.wineRoot,
                                    preset: "app",
                                    verbs: []
                                )
                            }
                        }
                        Button {
                            showClonePrefix = true
                        } label: {
                            Label(l10n.t("克隆", "Clone"), systemImage: "doc.on.doc")
                        }
                        Spacer()
                    }
                    .controlSize(.small)

                    if let performance = service.lastClonePerformance,
                       URL(fileURLWithPath: performance.dest).lastPathComponent == prefix.name {
                        HStack(spacing: 8) {
                            Image(systemName: performance.cowUsed ? "bolt.fill" : "doc.on.doc.fill")
                                .foregroundStyle(performance.cowUsed ? .green : .orange)
                            Text(
                                performance.elapsedMs.map {
                                    l10n.t(
                                        "APFS CoW 克隆耗时 \($0) ms",
                                        "APFS CoW clone took \($0) ms"
                                    )
                                } ?? l10n.t("容器克隆完成", "Container clone completed")
                            )
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                    }

                    fontStatusSection(prefix)

                    DisclosureGroup(isExpanded: $advancedExpanded) {
                        wineAdvanced(prefix)
                            .padding(.top, 12)
                    } label: {
                        Label(
                            l10n.t("高级配置", "Advanced Configuration"),
                            systemImage: "slider.horizontal.3"
                        )
                        .font(.headline)
                    }
                }
                .padding(18)
            }

        }
    }

    private func wineAdvanced(_ prefix: PrefixSummary) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            GroupBox(l10n.t("系统与显示", "System & Display")) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(l10n.t("Windows 版本", "Windows Version"))
                        Picker("", selection: $selectedWinver) {
                            ForEach(PrefixWinverOption.allCases) { version in
                                Text(version.title(l10n)).tag(version)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 170)
                        Button(l10n.t("应用", "Apply")) {
                            Task {
                                _ = await service.applyWinver(
                                    prefixPath: prefix.path,
                                    wineRoot: prefix.wineRoot,
                                    crossoverBottle: nil,
                                    version: selectedWinver.rawValue
                                )
                            }
                        }
                        Spacer()
                    }
                    HStack {
                        Text("DPI")
                        Picker("", selection: $selectedDPI) {
                            Text("96").tag(96)
                            Text("120").tag(120)
                            Text("144").tag(144)
                            Text("192").tag(192)
                        }
                        .labelsHidden()
                        .frame(width: 100)
                        Button(l10n.t("应用", "Apply")) {
                            Task {
                                _ = await service.applyDPI(
                                    prefixPath: prefix.path,
                                    wineRoot: prefix.wineRoot,
                                    crossoverBottle: nil,
                                    dpi: selectedDPI
                                )
                            }
                        }
                        Toggle(
                            l10n.t("RetinaMode", "RetinaMode"),
                            isOn: Binding(
                                get: { prefix.retinaMode },
                                set: { enabled in
                                    Task {
                                        _ = await service.applyRetinaMode(
                                            prefixPath: prefix.path,
                                            wineRoot: prefix.wineRoot,
                                            crossoverBottle: nil,
                                            enabled: enabled
                                        )
                                    }
                                }
                            )
                        )
                        .toggleStyle(.checkbox)
                        Spacer()
                    }
                }
                .controlSize(.small)
                .padding(6)
            }

            GroupBox(l10n.t("盘符", "Drive Mappings")) {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(prefix.drives) { drive in
                        HStack {
                            Text("\(drive.letter):")
                                .font(.caption.monospaced().bold())
                            Text(drive.resolved.isEmpty ? drive.target : drive.resolved)
                                .font(.caption2.monospaced())
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            if !drive.protected {
                                Button(role: .destructive) {
                                    Task {
                                        _ = await service.managePrefixDrives(
                                            prefixPath: prefix.path,
                                            removeLetter: drive.letter
                                        )
                                    }
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                    }
                    HStack {
                        Button(l10n.t("添加盘符映射", "Add Drive Mapping")) {
                            addDriveMapping(for: prefix)
                        }
                        Spacer()
                    }
                    .controlSize(.small)
                }
                .padding(6)
            }

            GroupBox(l10n.t("运行库与组件", "Runtimes & Components")) {
                let installedSet = WinetricksCatalog.installedSet(from: prefix.winetricksApplied)
                VStack(alignment: .leading, spacing: 10) {
                    Picker("", selection: $selectedWinetricksCategory) {
                        ForEach(WinetricksCategory.allCases) { category in
                            Label(
                                l10n.t(category.zhTitle, category.enTitle),
                                systemImage: category.symbolName
                            )
                            .tag(category)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()

                    LazyVGrid(
                        columns: [
                            GridItem(.adaptive(minimum: 185), spacing: 8)
                        ],
                        alignment: .leading,
                        spacing: 6
                    ) {
                        ForEach(WinetricksCatalog.items(in: selectedWinetricksCategory)) { item in
                            let installed = installedSet.contains(item.verb.lowercased())
                            Button {
                                Task {
                                    _ = await service.runWinetricks(
                                        prefixPath: prefix.path,
                                        wineRoot: prefix.wineRoot,
                                        preset: nil,
                                        verbs: [item.verb]
                                    )
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 4) {
                                        Image(systemName: installed ? "checkmark.circle.fill" : "circle")
                                        Text(item.title)
                                            .font(.caption.weight(.medium))
                                            .lineLimit(1)
                                        Spacer(minLength: 0)
                                        Text(item.verb)
                                            .font(.caption2.monospaced())
                                            .foregroundStyle(.secondary)
                                    }
                                    Text(l10n.t(item.zhSummary, item.enSummary))
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.bordered)
                            .tint(installed ? .green : .secondary)
                        }
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text(l10n.t("场景一键预设", "One-Click Scene Presets"))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(WinetricksCatalog.presets) { preset in
                                    Button {
                                        Task {
                                            _ = await service.runWinetricks(
                                                prefixPath: prefix.path,
                                                wineRoot: prefix.wineRoot,
                                                preset: preset.id,
                                                verbs: []
                                            )
                                        }
                                    } label: {
                                        Text(l10n.t(preset.zhTitle, preset.enTitle))
                                    }
                                    .buttonStyle(.bordered)
                                    .help(l10n.t(preset.zhSummary, preset.enSummary))
                                }
                            }
                        }
                    }

                    DisclosureGroup(l10n.t("手动 Winetricks verbs", "Manual Winetricks Verbs")) {
                        HStack {
                            TextField(
                                l10n.t("逗号分隔的 verbs", "Comma-separated verbs"),
                                text: $selectedVerbs
                            )
                            .textFieldStyle(.roundedBorder)
                            .font(.caption.monospaced())
                            Button(l10n.t("安装", "Install")) {
                                let verbs = selectedVerbs
                                    .split(separator: ",")
                                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                                    .filter { !$0.isEmpty }
                                Task {
                                    _ = await service.runWinetricks(
                                        prefixPath: prefix.path,
                                        wineRoot: prefix.wineRoot,
                                        preset: nil,
                                        verbs: verbs
                                    )
                                }
                            }
                            .disabled(selectedVerbs.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                        .padding(.top, 6)
                    }
                    .font(.caption)
                }
                .controlSize(.small)
                .padding(6)
            }

            GroupBox(l10n.t("DLL 覆写", "DLL Overrides")) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        TextField("d3dcompiler_47=n,b; winmm=native,builtin", text: $dllOverrides)
                            .textFieldStyle(.roundedBorder)
                            .font(.caption.monospaced())
                        Button(l10n.t("应用 DLL 覆写", "Apply DLL Overrides")) {
                            Task {
                                _ = await service.applyPrefixDLLOverrides(
                                    prefixPath: prefix.path,
                                    wineRoot: prefix.wineRoot,
                                    specifications: dllOverrides
                                )
                            }
                        }
                        .disabled(dllOverrides.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .controlSize(.small)
                .padding(6)
            }

            HStack {
                Button(l10n.t("Kill Wineserver", "Kill Wineserver"), role: .destructive) {
                    Task {
                        await service.launchPrefixTool(
                            prefixPath: prefix.path,
                            wineRoot: prefix.wineRoot,
                            crossoverBottle: nil,
                            tool: "kill"
                        )
                    }
                }
                Spacer()
                Button(l10n.t("删除容器", "Delete Container"), role: .destructive) {
                    showDeletePrefix = true
                }
            }
            .controlSize(.small)
        }
    }

    private func crossOverDetail(_ bottle: BottleInfo) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                containerStatus(
                    title: bottle.bottle,
                    subtitle: bottle.bottlePath,
                    ready: FileManager.default.fileExists(atPath: bottle.bottlePath)
                )
                HStack(spacing: 8) {
                    BadgeChip(
                        text: bottle.installed
                            ? l10n.t("Port86 覆盖已安装", "Port86 Overlay Installed")
                            : l10n.t("原生 CrossOver 后端", "Stock CrossOver Backend"),
                        tint: bottle.installed ? .green : .secondary
                    )
                    if let backend = bottle.cxGraphicsBackend, !backend.isEmpty {
                        BadgeChip(text: backend.uppercased(), tint: .blue)
                    }
                    if bottle.checksumOk == false {
                        BadgeChip(text: l10n.t("校验异常", "Checksum Mismatch"), tint: .red)
                    }
                }
                linkedItemsSection(
                    store.items.filter {
                        $0.runnerMode == .crossoverBottle
                            && $0.selectedBottle == bottle.bottle
                    }
                )
                HStack {
                    Button(l10n.t("打开容器", "Open Container")) {
                        service.revealInFinder(path: bottle.bottlePath)
                    }
                    Button(l10n.t("在终端中打开", "Open in Terminal")) {
                        Task {
                            await service.launchPrefixTool(
                                prefixPath: nil,
                                wineRoot: nil,
                                crossoverBottle: bottle.bottle,
                                tool: "terminal"
                            )
                        }
                    }
                    if let overlay = bottle.cxRoot {
                        Button(l10n.t("打开叠加层", "Open Overlay")) {
                            service.revealInFinder(path: overlay)
                        }
                    }
                    Spacer()
                }
                .controlSize(.small)

                DisclosureGroup(isExpanded: $advancedExpanded) {
                    VStack(alignment: .leading, spacing: 10) {
                        SettingToggleRow(
                            title: "Metal HUD",
                            subtitle: "MTL_HUD_ENABLED",
                            isOn: $service.editedOptions.hud
                        )
                        SettingToggleRow(
                            title: "MetalFX",
                            subtitle: "MULLION_ENABLE_NVEXT",
                            isOn: $service.editedOptions.metalfx
                        )
                        SettingToggleRow(
                            title: "DXR",
                            subtitle: "MULLION_D3D12_RAYTRACING",
                            isOn: $service.editedOptions.dxrEnabled
                        )
                        SettingToggleRow(
                            title: "Metal Validation",
                            subtitle: "MTL_DEBUG_LAYER",
                            isOn: $service.editedOptions.debugMetal
                        )
                    }
                    .padding(.top, 10)
                } label: {
                    Label(
                        l10n.t("高级配置", "Advanced Configuration"),
                        systemImage: "slider.horizontal.3"
                    )
                    .font(.headline)
                }

                HStack {
                    Button(bottle.installed
                           ? l10n.t("应用补丁与配置", "Apply Patch & Settings")
                           : l10n.t("安装 D3DMetal-x86", "Install D3DMetal-x86")) {
                        Task {
                            await service.applyPatch(
                                bottleName: bottle.bottle,
                                options: service.editedOptions
                            )
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(service.isBusy)
                    Button(l10n.t("恢复原生容器", "Restore Stock"), role: .destructive) {
                        Task { await service.restoreBottle(bottleName: bottle.bottle) }
                    }
                    .disabled(service.isBusy)
                }
                .controlSize(.small)
            }
            .padding(18)
        }
    }

    private func containerStatus(title: String, subtitle: String, ready: Bool) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text(title)
                        .font(.title3.bold())
                    Spacer()
                    StatusPill(
                        label: ready
                            ? l10n.t("就绪", "Ready")
                            : l10n.t("未初始化", "Not Initialized"),
                        ok: ready
                    )
                }
                CompactInfoRow(
                    label: l10n.t("路径", "Path"),
                    value: subtitle,
                    monospaced: true
                )
            }
            .padding(6)
        }
    }

    @ViewBuilder
    private func linkedItemsSection(_ items: [LibraryItem]) -> some View {
        GroupBox(l10n.t("关联应用 (\(items.count))", "Linked Apps (\(items.count))")) {
            if items.isEmpty {
                Text(l10n.t("此容器暂无关联应用。", "No apps use this container yet."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(6)
            } else {
                VStack(spacing: 6) {
                    ForEach(items) { item in
                        HStack(spacing: 8) {
                            Image(systemName: item.category == .game ? "gamecontroller.fill" : "macwindow")
                                .foregroundStyle(item.category == .game ? Color.indigo : Color.teal)
                            Text(item.title)
                                .font(.subheadline)
                                .lineLimit(1)
                            Spacer()
                            if service.isItemRunning(item.id) {
                                Button(l10n.t("停止", "Stop"), role: .destructive) {
                                    Task { await service.forceStopLibraryItem(item) }
                                }
                            } else {
                                Button(l10n.t("启动", "Launch")) {
                                    service.launchLibraryItem(item, store: store)
                                }
                            }
                        }
                        .controlSize(.small)
                    }
                }
                .padding(6)
            }
        }
    }

    private func fontStatusSection(_ prefix: PrefixSummary) -> some View {
        let custom = Set(prefix.customFonts)
        let builtin = prefix.cjkFontsFiles.filter { !custom.contains($0) }
        let inventory = ContainerFontInventory(
            mode: prefix.fontMode,
            smooth: prefix.fontSmooth,
            builtinFiles: builtin,
            customFiles: prefix.customFonts
        )
        let statusText: String
        if inventory.usesOpenSourceCJK {
            statusText = l10n.t(
                "已启用开源中/日文 TrueType 字库（霞鹜新晰黑）",
                "Open-Source Chinese/Japanese TrueType fonts enabled"
            )
        } else if inventory.usesWindowsNativeFonts {
            statusText = l10n.t("Windows 原生字体模式", "Windows Native Font Mode")
        } else {
            statusText = l10n.t("字体状态待确认", "Font status needs review")
        }

        let activeScript = FontCatalog.scriptPacks.first(where: { $0.id == selectedFontScriptID }) ?? FontCatalog.scriptPacks[0]
        return GroupBox(l10n.t("多语种字库（简中 / 繁中 / 日文 / 韩文）", "Multi-Language Fonts (SC / TC / JP / KR)")) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 9) {
                    Circle()
                        .fill(inventory.usesOpenSourceCJK ? Color.green : Color.secondary)
                        .frame(width: 8, height: 8)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(statusText)
                            .font(.subheadline.weight(.medium))
                        Text(l10n.t(
                            "平滑：\(inventory.smooth.uppercased()) · 内置 \(inventory.builtinCount) · 其他 \(inventory.customCount)",
                            "Smoothing: \(inventory.smooth.uppercased()) · Built-in \(inventory.builtinCount) · Other \(inventory.customCount)"
                        ))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    Spacer()
                }

                HStack(spacing: 6) {
                    ForEach(FontCatalog.scriptPacks) { pack in
                        Button {
                            selectedFontScriptID = pack.id
                        } label: {
                            Text(l10n.t(pack.zhTitle, pack.enTitle))
                                .font(.caption2.weight(selectedFontScriptID == pack.id ? .semibold : .regular))
                        }
                        .buttonStyle(.bordered)
                        .tint(selectedFontScriptID == pack.id ? .accentColor : .secondary)
                    }
                    Spacer()
                }
                .controlSize(.mini)

                VStack(alignment: .leading, spacing: 3) {
                    Text(activeScript.sampleText)
                        .font(.callout)
                    Text(
                        l10n.t("映射 Windows 字体：", "Mapped Windows families: ")
                            + activeScript.windowsFamilies.joined(separator: ", ")
                    )
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 6))

                HStack(spacing: 8) {
                    Picker("", selection: $selectedFontSmooth) {
                        ForEach(FontSmoothMode.allCases) { mode in
                            Text(l10n.t(mode.labelZh, mode.labelEn)).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 130)
                    Button(l10n.t("应用开源字库", "Apply Open-Source Fonts")) {
                        Task {
                            _ = await service.applyCJKFonts(
                                prefixPath: prefix.path,
                                wineRoot: prefix.wineRoot,
                                crossoverBottle: nil,
                                mode: "noto",
                                smooth: selectedFontSmooth.rawValue,
                                dpi: selectedDPI
                            )
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    Button(l10n.t("导入字体文件…", "Add Font File…")) {
                        importCustomFontFiles(for: prefix)
                    }
                    Button(l10n.t("导入 Windows 字体…", "Import Windows Fonts…")) {
                        importWindowsFonts(for: prefix)
                    }
                    if activeScript.id == "kr" {
                        Button(l10n.t("安装韩文字体包", "Install KR Pack")) {
                            Task {
                                _ = await service.runWinetricks(
                                    prefixPath: prefix.path,
                                    wineRoot: prefix.wineRoot,
                                    preset: nil,
                                    verbs: ["cjkfonts"]
                                )
                            }
                        }
                    }
                    Button(l10n.t("恢复默认", "Reset")) {
                        Task {
                            _ = await service.applyCJKFonts(
                                prefixPath: prefix.path,
                                wineRoot: prefix.wineRoot,
                                crossoverBottle: nil,
                                mode: "reset",
                                smooth: selectedFontSmooth.rawValue
                            )
                        }
                    }
                    Spacer()
                }
                .controlSize(.small)

                if !prefix.cjkFontsFiles.isEmpty || !prefix.customFonts.isEmpty {
                    DisclosureGroup(
                        l10n.t(
                            "查看已安装字体（\(prefix.cjkFontsFiles.count + prefix.customFonts.count)）",
                            "Installed fonts (\(prefix.cjkFontsFiles.count + prefix.customFonts.count))"
                        )
                    ) {
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(Array(Set(prefix.cjkFontsFiles + prefix.customFonts)).sorted(), id: \.self) { file in
                                Text(file)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.top, 4)
                    }
                    .font(.caption)
                }
            }
            .padding(6)
        }
    }

    private func launchTool(
        _ tool: String,
        prefix: PrefixSummary?,
        bottle: BottleInfo?
    ) {
        Task {
            await service.launchPrefixTool(
                prefixPath: prefix?.path,
                wineRoot: prefix?.wineRoot,
                crossoverBottle: bottle?.bottle,
                tool: tool
            )
        }
    }

    private var commonRuntimeVerbs: [String] {
        [
            "corefonts",
            "vcrun2022",
            "d3dcompiler_47",
            "d3dcompiler_43",
            "d3dx11_43",
            "faudio",
        ]
    }

    private func containerGroupTitle(_ title: String) -> some View {
        Text(title)
            .font(.caption.bold())
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
    }

    private func emptyGroup(_ text: String) -> some View {
        Text(text)
            .font(.caption2)
            .foregroundStyle(.tertiary)
            .padding(.horizontal, 10)
            .padding(.bottom, 4)
    }

    private func containerRow(
        title: String,
        subtitle: String,
        symbol: String,
        color: Color,
        selected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .foregroundStyle(color)
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 7)
                    .fill(selected ? Color.accentColor.opacity(0.16) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func ensureSelection() {
        if selection != nil {
            let stillExists: Bool
            switch selection {
            case let .wine(path):
                stillExists = service.prefixes.contains(where: { $0.path == path })
            case let .crossover(name):
                stillExists = service.bottlesResponse?.bottles.contains(where: { $0.bottle == name }) ?? false
            case nil:
                stillExists = false
            }
            if stillExists {
                loadSelectedConfiguration()
                return
            }
        }
        if let prefix = service.prefixes.first {
            selection = .wine(prefix.path)
            service.selectedPrefixPath = prefix.path
        } else if let bottle = service.bottlesResponse?.bottles.first {
            selection = .crossover(bottle.bottle)
            service.selectBottle(bottle)
        } else {
            selection = nil
        }
        loadSelectedConfiguration()
    }

    private func applyRequestedContainer() {
        guard let requested = service.requestedContainerID else { return }
        if requested.rawValue.hasPrefix("wine:") {
            selection = .wine(String(requested.rawValue.dropFirst("wine:".count)))
        } else if requested.rawValue.hasPrefix("crossover:") {
            selection = .crossover(String(requested.rawValue.dropFirst("crossover:".count)))
        }
        service.requestedContainerID = nil
    }

    private func loadSelectedConfiguration() {
        guard let prefix = selectedPrefix else { return }
        selectedDPI = prefix.dpi
        selectedWinver = prefix.resolvedWinver
        selectedFontSmooth = prefix.resolvedFontSmooth
        newDriveLetter = availableDriveLetters(for: prefix).first ?? "D"
    }

    private func availableDriveLetters(for prefix: PrefixSummary) -> [String] {
        let used = Set(prefix.drives.map { $0.letter.uppercased() })
        return (68...89)
            .compactMap { UnicodeScalar($0).map(String.init) }
            .filter { !used.contains($0) }
    }

    private func addDriveMapping(for prefix: PrefixSummary) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = l10n.t("选择要映射进容器的目录", "Choose a folder to map into the container")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            _ = await service.managePrefixDrives(
                prefixPath: prefix.path,
                setMapping: (newDriveLetter, url)
            )
        }
    }

    private func importWindowsFonts(for prefix: PrefixSummary) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = l10n.t("选择 Windows Fonts 文件夹", "Choose the Windows Fonts folder")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            _ = await service.importWindowsFontsDirectory(
                prefixPath: prefix.path,
                wineRoot: prefix.wineRoot,
                crossoverBottle: nil,
                directoryURL: url,
                smooth: selectedFontSmooth.rawValue
            )
        }
    }

    private func importCustomFontFiles(for prefix: PrefixSummary) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.font]
        panel.prompt = l10n.t("校验并导入", "Validate & Import")
        panel.message = l10n.t(
            "选择 .ttf / .otf / .ttc 字体文件（导入前自动校验字体文件头）",
            "Select .ttf / .otf / .ttc font files (binary header validated before import)"
        )
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        Task {
            _ = await service.addCustomFonts(
                prefixPath: prefix.path,
                crossoverBottle: nil,
                urls: panel.urls
            )
        }
    }
}
