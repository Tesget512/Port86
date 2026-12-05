import AppKit
import Foundation
import Port86Kit

// MARK: - System, Engine, Layer & Cache Domain Service

@MainActor
extension BackendService {
    func isLayerInstalled(_ backend: GraphicsBackend) -> Bool {
        switch backend {
        case .wineNative:
            return true
        case .d3dmetal:
            if let entry = graphicsLayers.first(where: { $0.kind == "d3dmetal" }) {
                return entry.installed
            }
            return !resolvedRuntimePath.isEmpty
        case .dxvk, .dxmt:
            return graphicsLayers.first(where: { $0.kind == backend.rawValue })?.installed ?? false
        }
    }

    func isValidRuntimeDir(_ path: String) -> Bool {
        let fm = FileManager.default
        let dir = URL(fileURLWithPath: path)
        return fm.fileExists(atPath: dir.appendingPathComponent("x86_64-windows/d3d12.dll").path)
            && fm.fileExists(atPath: dir.appendingPathComponent("x86_64-unix/winemetal.so").path)
    }

    func discoverPaths() {
        let fm = FileManager.default
        let env = ProcessInfo.processInfo.environment
        let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        let home = fm.homeDirectoryForCurrentUser

        var cliCandidates: [String] = []
        var runtimeCandidates: [String] = []

        if let envCLI = env["PORT86_CLI_PATH"] ?? env["GPTK_X86_CLI"], !envCLI.isEmpty {
            cliCandidates.append(envCLI)
        }
        if let envRT = env["PORT86_RUNTIME_DIR"] ?? env["GPTK_X86_RUNTIME_DIR"], !envRT.isEmpty {
            runtimeCandidates.append(envRT)
        }

        if let resURL = Bundle.main.resourceURL {
            cliCandidates.append(resURL.appendingPathComponent("bin/gptk-x86").path)
            runtimeCandidates.append(resURL.appendingPathComponent("runtime").path)
            runtimeCandidates.append(resURL.appendingPathComponent("lib").path)
        }

        if let appSupport {
            for folder in ["Port86", "GPTK-x86"] {
                let base = appSupport.appendingPathComponent(folder)
                cliCandidates.append(base.appendingPathComponent("bin/gptk-x86").path)
                runtimeCandidates.append(base.appendingPathComponent("runtime").path)
                runtimeCandidates.append(base.appendingPathComponent("lib").path)
            }
        }
        cliCandidates.append(contentsOf: [
            "/usr/local/bin/gptk-x86",
            "/opt/homebrew/bin/gptk-x86",
            home.appendingPathComponent(".local/bin/gptk-x86").path,
        ])

        var rootsToWalk = [URL(fileURLWithPath: fm.currentDirectoryPath)]
        let bundleParent = Bundle.main.bundleURL.deletingLastPathComponent()
        if bundleParent.path != fm.currentDirectoryPath {
            rootsToWalk.append(bundleParent)
        }
        rootsToWalk.append(bundleParent.appendingPathComponent("../GPTK_For_x86").standardizedFileURL)
        rootsToWalk.append(URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("../GPTK_For_x86").standardizedFileURL)

        for startRoot in rootsToWalk {
            var cursor = startRoot
            for _ in 0..<8 {
                cliCandidates.append(cursor.appendingPathComponent("tools/gptk-x86/gptk-x86").path)
                runtimeCandidates.append(cursor.appendingPathComponent("build/runtime").path)
                runtimeCandidates.append(cursor.appendingPathComponent("build/dist/D3DMetal-x86-latest/lib").path)
                runtimeCandidates.append(cursor.appendingPathComponent("build/install-x86").path)
                cursor.deleteLastPathComponent()
            }
        }

        cliScriptPath = cliCandidates.first(where: { fm.isExecutableFile(atPath: $0) }) ?? ""
        resolvedRuntimePath = runtimeCandidates.first(where: { isValidRuntimeDir($0) }) ?? ""
    }


    func refreshDoctor() async {
        let res = await runCLI(arguments: ["doctor", "--json"])
        if res.exitCode != 0 && res.exitCode != 2 {
            lastError = res.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            doctorState = .failed(lastError ?? "Doctor failed.")
            appendConsole("[doctor] ERROR: \(lastError ?? "")")
            return
        }
        rawDoctorJSON = res.stdout
        guard let data = res.stdout.data(using: .utf8) else {
            doctorState = .failed("Empty doctor response.")
            return
        }
        do {
            let decoded = try JSONDecoder().decode(DoctorResponse.self, from: data)
            doctorResponse = decoded
            doctorState = .ready(decoded)
        } catch {
            lastError = "Failed to decode doctor JSON: \(error.localizedDescription)"
            doctorState = .failed(lastError ?? "Failed to decode doctor JSON.")
            appendConsole("[doctor] decode error: \(error)")
        }
    }

    func refreshCache() async {
        let res = await runCLI(arguments: ["cache", "status", "--json"])
        if res.exitCode != 0 {
            lastError = res.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            cacheState = .failed(lastError ?? "Cache status failed.")
            appendConsole("[cache] ERROR: \(lastError ?? "")")
            return
        }
        guard let data = res.stdout.data(using: .utf8) else {
            cacheState = .failed("Empty cache status response.")
            return
        }
        do {
            let decoded = try JSONDecoder().decode(CacheStatusResponse.self, from: data)
            cacheResponse = decoded
            cacheState = .ready(decoded)
        } catch {
            lastError = "Failed to decode cache JSON: \(error.localizedDescription)"
            cacheState = .failed(lastError ?? "Failed to decode cache JSON.")
            appendConsole("[cache] decode error: \(error)")
        }
    }


    func fetchGcenxReleases() async {
        isFetchingReleases = true
        lastError = nil
        let url = "https://api.github.com/repos/Gcenx/macOS_Wine_builds/releases?per_page=10"
        let preferredProxy = resolvePreferredProxy()
        var res: CLIResult
        if let preferredProxy {
            res = await runExecutableDirect(
                path: "/usr/bin/curl",
                arguments: ["-fsSL", "--max-time", "20", "-x", preferredProxy.url, "-H", "Accept: application/vnd.github+json", url]
            )
            if res.exitCode != 0 {
                res = await runExecutableDirect(
                    path: "/usr/bin/curl",
                    arguments: ["-fsSL", "--max-time", "15", "-H", "Accept: application/vnd.github+json", url]
                )
            }
        } else {
            res = await runExecutableDirect(
                path: "/usr/bin/curl",
                arguments: ["-fsSL", "--max-time", "15", "-H", "Accept: application/vnd.github+json", url]
            )
        }
        isFetchingReleases = false
        if res.exitCode != 0 {
            lastError = "Failed to fetch Gcenx releases: \(res.stderr.trimmingCharacters(in: .whitespacesAndNewlines))"
            return
        }
        guard let data = res.stdout.data(using: .utf8) else { return }
        do {
            let decoded = try JSONDecoder().decode([GcenxRelease].self, from: data)
            gcenxReleases = decoded.map { rel in
                let filtered = rel.assets.filter { a in
                    let low = a.name.lowercased()
                    return (low.hasSuffix(".tar.xz") || low.hasSuffix(".tar.gz")) && low.contains("wine")
                }
                return GcenxRelease(tagName: rel.tagName, name: rel.name, prerelease: rel.prerelease, publishedAt: rel.publishedAt, assets: filtered)
            }.filter { !$0.assets.isEmpty }
        } catch {
            lastError = "Failed to decode Gcenx releases: \(error.localizedDescription)"
        }
    }

    @discardableResult
    func downloadRecommendedWineEngine() async -> Bool {
        await downloadAndInstallWineCX(WineEngineCatalog.recommendedWineCX, setAsDefault: true)
    }

    @discardableResult
    func setDefaultWineEngine(_ engine: WineEngineInfo) async -> Bool {
        lastError = nil
        let res = await runCLI(arguments: ["engines", "set-default", engine.wineRoot, "--json"])
        if res.exitCode != 0 {
            lastError = "Failed to set default engine: \(res.stderr.trimmingCharacters(in: .whitespacesAndNewlines))"
            return false
        }
        defaultWineEngineRoot = engine.wineRoot
        appendConsole("[engine] default Wine engine set to \(engine.name) (\(engine.wineRoot))")
        await refreshBottles()
        await refreshDoctor()
        return true
    }


    @discardableResult
    func downloadAndInstallWineCX(
        _ release: CuratedWineEngineRelease = WineEngineCatalog.recommendedWineCX,
        setAsDefault: Bool = true
    ) async -> Bool {
        guard let engineURL = URL(string: release.archiveUrl) else {
            lastError = "Invalid WineCX archive URL."
            return false
        }

        isDownloadingEngine = true
        lastError = nil
        let operationID = operations.start(
            kind: .engineInstall,
            title: "安装 \(release.name)",
            phase: "下载",
            detail: release.id,
            cancellable: true
        )
        activeDownloadOperationID = operationID
        downloadPhase = "downloading"
        downloadProgress = 0.0
        downloadedBytes = 0
        expectedBytes = Int64(release.totalDownloadSize)
        downloadStatusText = "准备下载 \(release.name)…"
        let preferredProxy = resolvePreferredProxy()
        appendConsole("[engine] installing open-source WineCX \(release.id) (proxy: \(preferredProxy?.url ?? "direct"))")

        let fm = FileManager.default
        let tmpEngine = fm.temporaryDirectory.appendingPathComponent("port86-\(UUID().uuidString)-\(release.id).tar.gz")
        let tmpFrameworks = fm.temporaryDirectory.appendingPathComponent("port86-\(UUID().uuidString)-\(release.id)-frameworks.tar.xz")
        let stagingDir = defaultEnginesRoot.appendingPathComponent(".staging-\(release.id)-\(UUID().uuidString)", isDirectory: true)
        defer {
            try? fm.removeItem(at: tmpEngine)
            try? fm.removeItem(at: tmpFrameworks)
            try? fm.removeItem(at: stagingDir)
        }

        func failInstall(_ message: String) -> Bool {
            lastError = message
            operations.fail(id: operationID, error: message)
            activeDownloadOperationID = nil
            isDownloadingEngine = false
            downloadPhase = ""
            downloadStatusText = ""
            return false
        }

        let hasFrameworks = release.frameworksUrl != nil && release.frameworksSha256 != nil
        do {
            try await downloadArchiveWithFallback(
                url: engineURL,
                to: tmpEngine,
                expectedHint: Int64(release.archiveSize),
                preferredProxy: preferredProxy,
                progressBase: 0.0,
                progressSpan: hasFrameworks ? 0.68 : 0.85,
                label: release.name,
                operationID: operationID
            )
        } catch {
            return failInstall("WineCX 下载失败：\(error.localizedDescription)")
        }

        downloadPhase = "verifying"
        downloadStatusText = "正在校验 WineCX SHA-256…"
        operations.update(id: operationID, phase: "校验 SHA-256", detail: release.id, progress: hasFrameworks ? 0.70 : 0.88)
        let engineSha: String
        do {
            engineSha = try sha256Hex(of: tmpEngine)
        } catch {
            return failInstall("无法计算 WineCX SHA-256：\(error.localizedDescription)")
        }
        guard engineSha.lowercased() == release.archiveSha256.lowercased() else {
            return failInstall("WineCX SHA-256 校验失败（期望 \(release.archiveSha256.prefix(16))…，实际 \(engineSha.prefix(16))…）")
        }

        var verifiedFrameworksSha: String? = nil
        if hasFrameworks,
           let fwUrlString = release.frameworksUrl,
           let fwURL = URL(string: fwUrlString),
           let expectedFwSha = release.frameworksSha256 {
            downloadPhase = "downloading"
            do {
                try await downloadArchiveWithFallback(
                    url: fwURL,
                    to: tmpFrameworks,
                    expectedHint: Int64(release.frameworksSize),
                    preferredProxy: preferredProxy,
                    progressBase: 0.70,
                    progressSpan: 0.18,
                    label: "WineCX 运行库 Frameworks",
                    operationID: operationID
                )
            } catch {
                return failInstall("WineCX Frameworks 下载失败：\(error.localizedDescription)")
            }
            downloadPhase = "verifying"
            downloadStatusText = "正在校验 Frameworks SHA-256…"
            operations.update(id: operationID, phase: "校验 SHA-256", detail: "Frameworks", progress: 0.90)
            do {
                let gotFwSha = try sha256Hex(of: tmpFrameworks)
                guard gotFwSha.lowercased() == expectedFwSha.lowercased() else {
                    return failInstall("Frameworks SHA-256 校验失败（期望 \(expectedFwSha.prefix(16))…，实际 \(gotFwSha.prefix(16))…）")
                }
                verifiedFrameworksSha = gotFwSha
            } catch {
                return failInstall("无法计算 Frameworks SHA-256：\(error.localizedDescription)")
            }
        }

        downloadPhase = "extracting"
        downloadProgress = 0.92
        downloadStatusText = "正在解压安装 \(release.name)…"
        operations.update(id: operationID, phase: "解压与部署", detail: release.name, progress: 0.93)
        do {
            try fm.createDirectory(at: defaultEnginesRoot, withIntermediateDirectories: true)
            try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        } catch {
            return failInstall("无法创建引擎目录：\(error.localizedDescription)")
        }

        let tarRes = await runExecutableDirect(path: "/usr/bin/tar", arguments: ["-xf", tmpEngine.path, "-C", stagingDir.path])
        guard tarRes.exitCode == 0 else {
            return failInstall("WineCX 解压失败：\(tarRes.stderr)")
        }

        let engineRootStage = stagingDir.appendingPathComponent("engine", isDirectory: true)
        guard containsValidWineBinary(in: engineRootStage) else {
            return failInstall("解压后的 WineCX 缺少有效 engine/bin/wine 可执行文件。")
        }

        if verifiedFrameworksSha != nil {
            let fwDest = stagingDir.appendingPathComponent("frameworks", isDirectory: true)
            try? fm.createDirectory(at: fwDest, withIntermediateDirectories: true)
            var fwArgs = ["-xf", tmpFrameworks.path, "-C", fwDest.path]
            if release.frameworksStripComponents > 0 {
                fwArgs.append("--strip-components=\(release.frameworksStripComponents)")
            }
            if let subpath = release.frameworksSubpath, !subpath.isEmpty {
                fwArgs.append(subpath)
            }
            let fwTarRes = await runExecutableDirect(path: "/usr/bin/tar", arguments: fwArgs)
            guard fwTarRes.exitCode == 0 else {
                return failInstall("Frameworks 解压失败：\(fwTarRes.stderr)")
            }
        }

        let meta: [String: Any] = [
            "flavor": "winecx",
            "id": release.id,
            "display_name": release.name,
            "version": release.version,
            "tag": release.tagName,
            "license": release.license,
            "source_url": release.archiveUrl,
            "sha256": engineSha,
            "frameworks_url": verifiedFrameworksSha != nil ? (release.frameworksUrl ?? "") : "",
            "frameworks_sha256": verifiedFrameworksSha ?? "",
            "wine_subdir": "engine",
            "frameworks_subdir": verifiedFrameworksSha != nil ? "frameworks" : "",
            "installed_at": Int(Date().timeIntervalSince1970),
        ]
        if let metaData = try? JSONSerialization.data(withJSONObject: meta, options: [.prettyPrinted, .sortedKeys]) {
            try? metaData.write(to: stagingDir.appendingPathComponent("port86-engine.json"), options: .atomic)
        }
        await stripQuarantineAttribute(at: stagingDir)

        let destDir = defaultEnginesRoot.appendingPathComponent(release.id, isDirectory: true)
        do {
            if fm.fileExists(atPath: destDir.path) {
                try fm.removeItem(at: destDir)
            }
            try fm.moveItem(at: stagingDir, to: destDir)
        } catch {
            return failInstall("部署 WineCX 到 Engines 目录失败：\(error.localizedDescription)")
        }

        let installedWineRoot = destDir.appendingPathComponent("engine", isDirectory: true).path
        if setAsDefault || defaultWineEngineRoot == nil {
            _ = await runCLI(arguments: ["engines", "set-default", installedWineRoot, "--json"])
            defaultWineEngineRoot = installedWineRoot
        }

        isDownloadingEngine = false
        activeDownloadOperationID = nil
        downloadPhase = ""
        downloadStatusText = ""
        operations.complete(id: operationID)
        await refreshBottles()
        await refreshDoctor()
        return true
    }

    @discardableResult

    func downloadAndInstallGcenxAsset(_ asset: GcenxReleaseAsset, tagName: String) async -> Bool {
        guard let url = URL(string: asset.browserDownloadUrl) else {
            lastError = "Invalid download URL."
            return false
        }

        isDownloadingEngine = true
        lastError = nil
        let operationID = operations.start(
            kind: .engineInstall,
            title: "安装 Wine 引擎",
            phase: "下载",
            detail: asset.name,
            cancellable: true
        )
        activeDownloadOperationID = operationID
        downloadPhase = "downloading"
        downloadProgress = 0.0
        downloadedBytes = 0
        expectedBytes = Int64(asset.size)
        downloadStatusText = "0% · 0 B / \(formatByteCount(asset.size))"
        let preferredProxy = resolvePreferredProxy()
        appendConsole("[engine] downloading \(asset.browserDownloadUrl) (proxy: \(preferredProxy?.url ?? "direct"))")

        let fm = FileManager.default
        let tmpArchive = fm.temporaryDirectory.appendingPathComponent("port86-\(UUID().uuidString)-\(asset.name)")
        defer { try? fm.removeItem(at: tmpArchive) }

        do {
            try await downloadFileWithProgress(
                url: url,
                to: tmpArchive,
                expectedHint: Int64(asset.size),
                proxy: preferredProxy.map { ($0.host, $0.port) }
            )
        } catch {
            if preferredProxy != nil {
                downloadStatusText = "Proxy failed, retrying direct..."
                downloadedBytes = 0
                downloadProgress = 0.0
                do {
                    try await downloadFileWithProgress(url: url, to: tmpArchive, expectedHint: Int64(asset.size), proxy: nil)
                } catch {
                    lastError = "Download failed: \(error.localizedDescription)"
                    operations.fail(id: operationID, error: lastError ?? "Download failed.")
                    activeDownloadOperationID = nil
                    isDownloadingEngine = false
                    downloadPhase = ""
                    downloadStatusText = ""
                    return false
                }
            } else {
                lastError = "Download failed: \(error.localizedDescription)"
                operations.fail(id: operationID, error: lastError ?? "Download failed.")
                activeDownloadOperationID = nil
                isDownloadingEngine = false
                downloadPhase = ""
                downloadStatusText = ""
                return false
            }
        }

        downloadPhase = "extracting"
        operations.update(
            id: operationID,
            phase: "解压与校验",
            detail: asset.name,
            progress: 0.9
        )
        downloadProgress = 1.0
        downloadStatusText = "Extracting & verifying \(asset.name)..."
        let safeTag = tagName.replacingOccurrences(of: "/", with: "_")
        let destDir = defaultEnginesRoot.appendingPathComponent(safeTag, isDirectory: true)
        try? fm.createDirectory(at: destDir, withIntermediateDirectories: true)

        let tarRes = await runExecutableDirect(path: "/usr/bin/tar", arguments: ["-xf", tmpArchive.path, "-C", destDir.path])
        if tarRes.exitCode == 0 {
            await stripQuarantineAttribute(at: destDir)
        }
        isDownloadingEngine = false
        activeDownloadOperationID = nil
        downloadPhase = ""
        downloadStatusText = ""
        if tarRes.exitCode != 0 {
            lastError = "Extraction failed: \(tarRes.stderr)"
            operations.fail(id: operationID, error: lastError ?? "Extraction failed.")
            return false
        }
        operations.complete(id: operationID)
        await refreshBottles()
        await refreshDoctor()
        return true
    }


    func containsValidWineBinary(in root: URL) -> Bool {
        let fm = FileManager.default
        let names = ["wine", "wine64", "wineloader"]
        let directBins = [
            root.appendingPathComponent("bin"),
            root.appendingPathComponent("engine/bin"),
            root.appendingPathComponent("wswine.bundle/bin"),
            root.appendingPathComponent("Contents/Resources/wine/bin"),
            root.appendingPathComponent("Contents/SharedSupport/wine/bin"),
        ]
        for binDir in directBins {
            for name in names {
                let p = binDir.appendingPathComponent(name).path
                if fm.isExecutableFile(atPath: p) {
                    return true
                }
            }
        }
        guard let enumerator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return false
        }
        for case let fileURL as URL in enumerator {
            let relComponents = fileURL.pathComponents.dropFirst(root.pathComponents.count)
            if relComponents.count > 6 {
                enumerator.skipDescendants()
                continue
            }
            let last = fileURL.lastPathComponent
            if names.contains(last) && fileURL.deletingLastPathComponent().lastPathComponent == "bin" && fm.isExecutableFile(atPath: fileURL.path) {
                return true
            }
        }
        return false
    }

    func importLocalWineEngine(url: URL) async -> Bool {
        let fm = FileManager.default
        isDownloadingEngine = true
        let operationID = operations.start(
            kind: .engineInstall,
            title: "导入 Wine 引擎",
            phase: "校验",
            detail: url.lastPathComponent,
            cancellable: false
        )
        activeDownloadOperationID = operationID
        downloadPhase = "extracting"
        lastError = nil
        try? fm.createDirectory(at: defaultEnginesRoot, withIntermediateDirectories: true)

        let low = url.lastPathComponent.lowercased()
        if url.pathExtension.lowercased() == "app" {
            guard containsValidWineBinary(in: url) else {
                lastError = "所选 .app 中未包含有效的 Wine 可执行文件 (bin/wine, wine64 或 wineloader)。"
                operations.fail(id: operationID, error: lastError ?? "Invalid Wine engine.")
                activeDownloadOperationID = nil
                isDownloadingEngine = false
                downloadPhase = ""
                return false
            }
            let dest = defaultEnginesRoot.appendingPathComponent(url.lastPathComponent, isDirectory: true)
            try? fm.removeItem(at: dest)
            do {
                try fm.copyItem(at: url, to: dest)
                await stripQuarantineAttribute(at: dest)
            } catch {
                lastError = error.localizedDescription
                operations.fail(id: operationID, error: lastError ?? "Wine import failed.")
                activeDownloadOperationID = nil
                isDownloadingEngine = false
                downloadPhase = ""
                return false
            }
        } else if low.hasSuffix(".tar.xz") || low.hasSuffix(".tar.gz") || low.hasSuffix(".tgz") || low.hasSuffix(".txz") {
            let stem = url.deletingPathExtension().deletingPathExtension().lastPathComponent
            let dest = defaultEnginesRoot.appendingPathComponent(stem.isEmpty ? "ImportedWine" : stem, isDirectory: true)
            let existedBefore = fm.fileExists(atPath: dest.path)
            try? fm.createDirectory(at: dest, withIntermediateDirectories: true)
            downloadStatusText = "Extracting \(url.lastPathComponent)..."
            let res = await runExecutableDirect(path: "/usr/bin/tar", arguments: ["-xf", url.path, "-C", dest.path])
            if res.exitCode != 0 {
                if !existedBefore { try? fm.removeItem(at: dest) }
                lastError = "Extraction failed: \(res.stderr)"
                operations.fail(id: operationID, error: lastError ?? "Extraction failed.")
                activeDownloadOperationID = nil
                isDownloadingEngine = false
                downloadPhase = ""
                downloadStatusText = ""
                return false
            }
            guard containsValidWineBinary(in: dest) else {
                if !existedBefore { try? fm.removeItem(at: dest) }
                lastError = "压缩包中未检测到有效的 Wine 可执行文件 (bin/wine, wine64 或 wineloader)。"
                operations.fail(id: operationID, error: lastError ?? "Invalid Wine engine.")
                activeDownloadOperationID = nil
                isDownloadingEngine = false
                downloadPhase = ""
                downloadStatusText = ""
                return false
            }
            await stripQuarantineAttribute(at: dest)
        } else {
            lastError = "Select a Wine *.app bundle or .tar.xz/.tar.gz archive."
            operations.fail(id: operationID, error: lastError ?? "Unsupported Wine bundle.")
            activeDownloadOperationID = nil
            isDownloadingEngine = false
            downloadPhase = ""
            return false
        }

        isDownloadingEngine = false
        activeDownloadOperationID = nil
        downloadPhase = ""
        downloadStatusText = ""
        await refreshBottles()
        await refreshDoctor()
        operations.complete(id: operationID)
        return true
    }

    // MARK: - Graphics Translation Layers (D3DMetal-x86 / DXVK-macOS / DXMT)

    func refreshLayers() async {
        let res = await runCLI(arguments: ["layers", "list", "--json"])
        if res.exitCode != 0 {
            layersState = .failed(res.stderr.isEmpty ? "Layer list failed." : res.stderr)
            appendConsole("[layers list] ERROR: \(res.stderr)")
            return
        }
        guard let data = res.stdout.data(using: .utf8) else {
            layersState = .failed("Empty layer list response.")
            return
        }
        do {
            let decoded = try JSONDecoder().decode(GraphicsLayersListResponse.self, from: data)
            graphicsLayers = decoded.layers
            layersState = .ready(decoded.layers)
            if !decoded.layersDir.isEmpty {
                layersDir = decoded.layersDir
            }
        } catch {
            layersState = .failed(error.localizedDescription)
            appendConsole("[layers list] decode error: \(error)")
        }
    }

    func fetchLayerReleases(kind: String) async {
        let repo: String
        switch kind {
        case "dxvk":
            repo = "Gcenx/DXVK-macOS"
        case "dxmt":
            repo = "3Shain/dxmt"
        default:
            return
        }

        isFetchingLayerReleases = true
        lastError = nil
        let url = "https://api.github.com/repos/\(repo)/releases?per_page=10"
        let preferredProxy = resolvePreferredProxy()
        var res: CLIResult
        if let preferredProxy {
            res = await runExecutableDirect(
                path: "/usr/bin/curl",
                arguments: ["-fsSL", "--max-time", "20", "-x", preferredProxy.url, "-H", "Accept: application/vnd.github+json", url]
            )
            if res.exitCode != 0 {
                res = await runExecutableDirect(
                    path: "/usr/bin/curl",
                    arguments: ["-fsSL", "--max-time", "15", "-H", "Accept: application/vnd.github+json", url]
                )
            }
        } else {
            res = await runExecutableDirect(
                path: "/usr/bin/curl",
                arguments: ["-fsSL", "--max-time", "15", "-H", "Accept: application/vnd.github+json", url]
            )
        }
        isFetchingLayerReleases = false

        if res.exitCode != 0 {
            lastError = "Failed to fetch \(repo) releases: \(res.stderr.trimmingCharacters(in: .whitespacesAndNewlines))"
            return
        }
        guard let data = res.stdout.data(using: .utf8) else { return }
        do {
            let decoded = try JSONDecoder().decode([GcenxRelease].self, from: data)
            let filtered = decoded.map { rel in
                let matched = rel.assets.filter { a in
                    let low = a.name.lowercased()
                    return low.hasSuffix("-builtin.tar.gz") || low.hasSuffix("-builtin.tar.xz")
                }
                return GcenxRelease(tagName: rel.tagName, name: rel.name, prerelease: rel.prerelease, publishedAt: rel.publishedAt, assets: matched)
            }.filter { !$0.assets.isEmpty }
            if kind == "dxvk" {
                dxvkReleases = filtered
            } else {
                dxmtReleases = filtered
            }
        } catch {
            lastError = "Failed to decode \(repo) releases: \(error.localizedDescription)"
        }
    }

    func downloadAndInstallLayer(kind: String, asset: GcenxReleaseAsset, tagName: String) async -> Bool {
        guard let url = URL(string: asset.browserDownloadUrl) else {
            lastError = "Invalid layer download URL."
            return false
        }

        isInstallingLayer = true
        activeLayerKind = kind
        lastError = nil
        let operationID = operations.start(
            kind: .graphicsLayer,
            title: "安装 \(kind.uppercased())",
            phase: "下载",
            detail: asset.name,
            cancellable: true
        )
        activeDownloadOperationID = operationID
        layerDownloadPhase = "downloading"
        layerDownloadProgress = 0.0
        layerDownloadStatusText = "0% · 0 B / \(formatByteCount(asset.size))"
        appendConsole("[layers] downloading \(asset.browserDownloadUrl)")

        let fm = FileManager.default
        let tmpArchive = fm.temporaryDirectory.appendingPathComponent("port86-layer-\(UUID().uuidString)-\(asset.name)")
        defer { try? fm.removeItem(at: tmpArchive) }

        let progressHandler: @Sendable (Int64, Int64) -> Void = { [weak self] written, total in
            DispatchQueue.main.async {
                guard let self else { return }
                self.layerDownloadProgress = total > 0 ? min(1.0, max(0.0, Double(written) / Double(total))) : 0.0
                self.operations.update(
                    id: operationID,
                    detail: "\(formatByteCount(UInt64(max(0, written)))) / \(total > 0 ? formatByteCount(UInt64(total)) : "?")",
                    progress: self.layerDownloadProgress
                )
                let pct = Int(self.layerDownloadProgress * 100.0)
                let wStr = formatByteCount(UInt64(max(0, written)))
                let tStr = total > 0 ? formatByteCount(UInt64(total)) : "?"
                self.layerDownloadStatusText = "\(pct)% · \(wStr) / \(tStr)"
            }
        }

        let preferredProxy = resolvePreferredProxy()
        do {
            try await downloadFileWithProgress(
                url: url,
                to: tmpArchive,
                expectedHint: Int64(asset.size),
                proxy: preferredProxy.map { ($0.host, $0.port) },
                onProgress: progressHandler
            )
        } catch {
            if preferredProxy != nil {
                layerDownloadStatusText = "Proxy failed, retrying direct..."
                layerDownloadProgress = 0.0
                do {
                    try await downloadFileWithProgress(url: url, to: tmpArchive, expectedHint: Int64(asset.size), proxy: nil, onProgress: progressHandler)
                } catch {
                    lastError = "Layer download failed: \(error.localizedDescription)"
                    operations.fail(id: operationID, error: lastError ?? "Layer download failed.")
                    activeDownloadOperationID = nil
                    isInstallingLayer = false
                    activeLayerKind = ""
                    layerDownloadPhase = ""
                    layerDownloadStatusText = ""
                    return false
                }
            } else {
                lastError = "Layer download failed: \(error.localizedDescription)"
                operations.fail(id: operationID, error: lastError ?? "Layer download failed.")
                activeDownloadOperationID = nil
                isInstallingLayer = false
                activeLayerKind = ""
                layerDownloadPhase = ""
                layerDownloadStatusText = ""
                return false
            }
        }

        layerDownloadPhase = "extracting"
        layerDownloadProgress = 1.0
        layerDownloadStatusText = "Extracting & verifying \(asset.name)..."
        operations.update(
            id: operationID,
            phase: "解压与校验",
            detail: asset.name,
            progress: 0.9
        )

        let res = await runCLI(arguments: [
            "layers", "install", kind,
            "--source", tmpArchive.path,
            "--version", tagName,
            "--url", asset.browserDownloadUrl,
            "--json",
        ])
        if res.exitCode == 0 {
            await stripQuarantineAttribute(at: defaultLayersRoot.appendingPathComponent(kind, isDirectory: true))
        }
        isInstallingLayer = false
        activeLayerKind = ""
        activeDownloadOperationID = nil
        layerDownloadPhase = ""
        layerDownloadStatusText = ""

        if res.exitCode != 0 {
            let msg = res.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            lastError = msg.isEmpty ? "Layer installation failed." : msg
            operations.fail(id: operationID, error: lastError ?? "Layer installation failed.")
            appendConsole("[layers install] ERROR: \(lastError ?? "")")
            return false
        }
        operations.update(id: operationID, phase: "完成", progress: 1)
        operations.complete(id: operationID)
        await refreshLayers()
        return true
    }

    func importLocalLayer(kind: String, url: URL) async -> Bool {
        isInstallingLayer = true
        activeLayerKind = kind
        lastError = nil
        let operationID = operations.start(
            kind: .graphicsLayer,
            title: "导入 \(kind.uppercased())",
            phase: "校验本地层",
            detail: url.lastPathComponent,
            cancellable: false
        )
        activeDownloadOperationID = operationID
        layerDownloadPhase = "extracting"
        layerDownloadProgress = 1.0
        layerDownloadStatusText = url.lastPathComponent

        let res = await runCLI(arguments: [
            "layers", "install", kind,
            "--source", url.path,
            "--json",
        ])
        if res.exitCode == 0 {
            await stripQuarantineAttribute(at: defaultLayersRoot.appendingPathComponent(kind, isDirectory: true))
        }
        isInstallingLayer = false
        activeLayerKind = ""
        activeDownloadOperationID = nil
        layerDownloadPhase = ""
        layerDownloadStatusText = ""

        if res.exitCode != 0 {
            let msg = res.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            lastError = msg.isEmpty ? "Failed to import local layer." : msg
            operations.fail(id: operationID, error: lastError ?? "Failed to import local layer.")
            appendConsole("[layers import] ERROR: \(lastError ?? "")")
            return false
        }
        operations.complete(id: operationID)
        await refreshLayers()
        return true
    }

    func removeLayer(kind: String) async -> Bool {
        lastError = nil
        let operationID = operations.start(
            kind: .graphicsLayer,
            title: "移除 \(kind.uppercased())",
            phase: "清理已安装文件",
            cancellable: false
        )
        let res = await runCLI(arguments: ["layers", "remove", kind, "--json"])
        if res.exitCode != 0 {
            let msg = res.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            lastError = msg.isEmpty ? "Failed to remove layer." : msg
            operations.fail(id: operationID, error: lastError ?? "Failed to remove layer.")
            return false
        }
        operations.complete(id: operationID)
        await refreshLayers()
        return true
    }


    func cleanCache(exe: String?, staleOnly: Bool, all: Bool) async {
        lastError = nil
        var args = ["cache", "clean"]
        if staleOnly {
            args.append("--stale-only")
        } else if all {
            args.append("--all")
        } else if let exe {
            args += ["--exe", exe]
        }
        appendConsole("$ gptk-x86 " + args.joined(separator: " "))
        let res = await runCLIStreaming(
            arguments: args,
            operation: OperationRequest(
                kind: .cacheMaintenance,
                title: "清理着色器缓存",
                cancellable: false
            )
        )
        if res.exitCode != 0 {
            lastError = res.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        await refreshCache()
    }

    func exportCache(exe: String, destinationURL: URL) async {
        lastError = nil
        let args = ["cache", "export", "--exe", exe, "--out", destinationURL.path]
        appendConsole("$ gptk-x86 " + args.joined(separator: " "))
        let res = await runCLIStreaming(
            arguments: args,
            operation: OperationRequest(
                kind: .cacheMaintenance,
                title: "导出着色器缓存",
                cancellable: false
            )
        )
        if res.exitCode != 0 {
            lastError = res.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    func importCache(archiveURL: URL, exe: String) async {
        lastError = nil
        let args = ["cache", "import", archiveURL.path, "--exe", exe]
        appendConsole("$ gptk-x86 " + args.joined(separator: " "))
        let res = await runCLIStreaming(
            arguments: args,
            operation: OperationRequest(
                kind: .cacheMaintenance,
                title: "导入着色器缓存",
                cancellable: false
            )
        )
        if res.exitCode != 0 {
            lastError = res.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        await refreshCache()
    }

}
