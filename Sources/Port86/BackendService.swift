import AppKit
import CFNetwork
import CryptoKit
import Darwin
import Foundation
import Port86Kit

struct CLIResult: Sendable {
    let exitCode: Int32
    let stdout: String
    let stderr: String
}

private final class StreamCaptureState: @unchecked Sendable {
    private let lock = NSLock()
    private var outBuf = Data()
    private var errBuf = Data()
    private var didResume = false

    func appendOut(_ data: Data) {
        lock.lock()
        outBuf.append(data)
        lock.unlock()
    }

    func appendErr(_ data: Data) {
        lock.lock()
        errBuf.append(data)
        lock.unlock()
    }

    func claimResume() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if didResume { return false }
        didResume = true
        return true
    }

    func finish(remOut: Data, remErr: Data) -> (shouldResume: Bool, outStr: String, errStr: String) {
        lock.lock()
        defer { lock.unlock() }
        if !remOut.isEmpty { outBuf.append(remOut) }
        if !remErr.isEmpty { errBuf.append(remErr) }
        let outStr = String(data: outBuf, encoding: .utf8) ?? ""
        let errStr = String(data: errBuf, encoding: .utf8) ?? ""
        let shouldResume = !didResume
        didResume = true
        return (shouldResume, outStr, errStr)
    }
}

private final class StreamingLineState: @unchecked Sendable {
    private let lock = NSLock()
    private var decoder = StreamingLineDecoder()

    func append(_ text: String) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return decoder.append(text)
    }

    func finish() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return decoder.finish()
    }
}

private final class EngineDownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let destinationURL: URL
    private let expectedTotalHint: Int64
    private let onProgress: @Sendable (Int64, Int64) -> Void
    private var continuation: CheckedContinuation<Void, Error>?
    private let lock = NSLock()
    private var finished = false

    init(
        destinationURL: URL,
        expectedTotalHint: Int64,
        onProgress: @escaping @Sendable (Int64, Int64) -> Void,
        continuation: CheckedContinuation<Void, Error>
    ) {
        self.destinationURL = destinationURL
        self.expectedTotalHint = expectedTotalHint
        self.onProgress = onProgress
        self.continuation = continuation
    }

    private func complete(_ result: Result<Void, Error>) {
        lock.lock()
        guard !finished, let cont = continuation else {
            lock.unlock()
            return
        }
        finished = true
        continuation = nil
        lock.unlock()
        switch result {
        case .success:
            cont.resume()
        case .failure(let err):
            cont.resume(throwing: err)
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        let total = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : expectedTotalHint
        onProgress(totalBytesWritten, total)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        if let http = downloadTask.response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            complete(.failure(NSError(domain: "Port86Download", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode)"])))
            return
        }
        let fm = FileManager.default
        do {
            if fm.fileExists(atPath: destinationURL.path) {
                try fm.removeItem(at: destinationURL)
            }
            try fm.moveItem(at: location, to: destinationURL)
            complete(.success(()))
        } catch {
            complete(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            complete(.failure(error))
        } else {
            complete(.failure(NSError(domain: "Port86Download", code: -1, userInfo: [NSLocalizedDescriptionKey: "Download incomplete"])))
        }
    }
}

@MainActor
final class BackendService: ObservableObject {
    @Published var bottlesResponse: BottlesResponse?
    @Published var bottlesState: ResourceState<BottlesResponse> = .loading
    @Published var selectedBottleName: String = ""
    @Published var editedOptions: BottleOptions = BottleOptions()

    @Published var doctorResponse: DoctorResponse?
    @Published var doctorState: ResourceState<DoctorResponse> = .loading
    @Published var rawDoctorJSON: String = ""
    @Published var cacheResponse: CacheStatusResponse?
    @Published var cacheState: ResourceState<CacheStatusResponse> = .loading

    @Published var prefixesDir: String = ""
    @Published var prefixes: [PrefixSummary] = []
    @Published var prefixesState: ResourceState<[PrefixSummary]> = .loading
    @Published var selectedPrefixPath: String = ""
    @Published var selectedPrefixFonts: [PrefixFontItem] = []

    @Published var gcenxReleases: [GcenxRelease] = []
    @Published var isFetchingReleases: Bool = false
    @Published var isDownloadingEngine: Bool = false
    @Published var downloadProgress: Double = 0.0
    @Published var downloadedBytes: Int64 = 0
    @Published var expectedBytes: Int64 = 0
    @Published var downloadPhase: String = ""
    @Published var downloadStatusText: String = ""

    @Published var graphicsLayers: [GraphicsLayerStatus] = []
    @Published var layersState: ResourceState<[GraphicsLayerStatus]> = .loading
    @Published var layersDir: String = ""
    @Published var dxvkReleases: [GcenxRelease] = []
    @Published var dxmtReleases: [GcenxRelease] = []
    @Published var isFetchingLayerReleases: Bool = false
    @Published var isInstallingLayer: Bool = false
    @Published var activeLayerKind: String = ""
    @Published var layerDownloadPhase: String = ""
    @Published var layerDownloadProgress: Double = 0.0
    @Published var layerDownloadStatusText: String = ""

    @Published var liveLog: String = ""
    @Published var lastError: String?
    @Published var isInstallingApp: Bool = false
    @Published var appSessions: [UUID: AppRunSession] = [:]
    @Published var sessionOrder: [UUID] = []
    @Published var activeLogFilterID: UUID? = nil
    @Published var lastLaunchedItem: LibraryItem?

    @Published var winetricksStepIndex: Int = 0
    @Published var winetricksStepTotal: Int = 0
    @Published var winetricksCurrentVerb: String = ""

    @Published var detectedMissingVerbs: [MissingDllSuggestion] = []
    @Published var detectedLocaleEmulatorHint: Bool = false

    @Published var requestedTab: PatcherTab?
    @Published var requestedSettingsSection: SettingsSection?

    @Published var steamStatus: SteamStatus?
    @Published var steamState: ResourceState<SteamStatus> = .loading
    @Published var steamScanResponse: SteamScanResponse?
    @Published var steamMode: SteamCEFMode = .inProcessDisableGPU
    @Published var isSteamBusy: Bool = false

    @Published var cliScriptPath: String = ""
    @Published var resolvedRuntimePath: String = ""
    @Published var pendingIncomingURLs: [URL] = []
    @Published var requestedContainerID: ContainerID?
    @Published var lastClonePerformance: ClonePerformance?
    @Published var defaultWineEngineRoot: String?

    let operations = OperationCenter()

    var isBusy: Bool {
        !operations.active.isEmpty
            || isInstallingApp
            || isDownloadingEngine
            || isInstallingLayer
            || isFetchingReleases
            || isFetchingLayerReleases
            || isSteamBusy
    }

    var activeOperation: OperationRecord? {
        operations.active.last
    }

    private var sessionProcesses: [UUID: Process] = [:]
    private var sessionLineDecoders: [UUID: StreamingLineDecoder] = [:]
    private var installerProcess: Process?
    private var installerOperationID: UUID?
    private var installerCancelledByUser: Bool = false
    private var operationProcesses: [UUID: Process] = [:]
    private var cancelledOperationIDs: Set<UUID> = []
    private var activeDownloadOperationID: UUID?
    private var activeDownloadTask: URLSessionDownloadTask?
    private var activeDownloadSession: URLSession?

    var isGameRunning: Bool {
        appSessions.values.contains(where: { $0.isRunning })
    }

    var runningSessionCount: Int {
        appSessions.values.filter(\.isRunning).count
    }

    var orderedSessions: [AppRunSession] {
        sessionOrder.compactMap { appSessions[$0] }
    }

    func isItemRunning(_ id: UUID) -> Bool {
        appSessions[id]?.isRunning == true
    }

    var detectedWineEngines: [WineEngineInfo] {
        if let engines = bottlesResponse?.wineEngines, !engines.isEmpty {
            return engines
        }
        return doctorResponse?.wineEngines ?? []
    }

    var curatedWineCXReleases: [CuratedWineEngineRelease] {
        WineEngineCatalog.curatedWineCX
    }

    var preferredWineEngine: WineEngineInfo? {
        let engines = detectedWineEngines
        guard !engines.isEmpty else { return nil }
        let tuples = engines.map { (wineRoot: $0.wineRoot, flavor: $0.engineFlavor, isDefault: $0.isDefault) }
        if let chosen = WineEngineCatalog.selectPreferredWineRoot(
            engines: tuples,
            savedDefault: defaultWineEngineRoot
        ), let match = engines.first(where: { $0.wineRoot == chosen }) {
            return match
        }
        return engines.first
    }

    var preferredWineRoot: String {
        preferredWineEngine?.wineRoot ?? ""
    }

    func isInstalledWineCX(_ release: CuratedWineEngineRelease) -> Bool {
        detectedWineEngines.contains { engine in
            engine.engineId == release.id
                || (engine.engineFlavor == .winecx && engine.wineRoot.contains("/\(release.id)/"))
        }
    }

    var coreResourceLoading: Bool {
        bottlesState.isLoading || prefixesState.isLoading || steamState.isLoading
    }

    var coreResourceFailure: String? {
        bottlesState.error ?? prefixesState.error ?? steamState.error
    }

    var onboardingState: OnboardingState {
        return OnboardingState.derive(
            loading: coreResourceLoading,
            engineCount: detectedWineEngines.count,
            containerCount: prefixes.count,
            failure: coreResourceFailure
        )
    }

    var installedLayerKinds: Set<String> {
        Set(graphicsLayers.filter(\.installed).map(\.kind))
    }

    var containerRecords: [ContainerRecord] {
        let wines = prefixes.map {
            ContainerRecord(
                id: .wine($0.path),
                name: $0.name,
                path: $0.path,
                kind: .wine,
                ready: $0.initialized,
                backend: .d3dmetal
            )
        }
        let bottles = (bottlesResponse?.bottles ?? []).map {
            ContainerRecord(
                id: .crossover($0.bottle),
                name: $0.bottle,
                path: $0.bottlePath,
                kind: .crossover,
                ready: FileManager.default.fileExists(atPath: $0.bottlePath),
                backend: .wine
            )
        }
        return wines + bottles
    }

    var steamProductItem: LibraryItem? {
        guard steamStatus?.installed == true else { return nil }
        let root = steamStatus?.steamRoot ?? ""
        let container = ContainerID.wine(managedSteamPrefixURL.path).rawValue
        return LibraryItem(
            title: "Steam",
            provider: .steam,
            productID: ProductID.steamClient,
            productKind: .launcher,
            containerID: container,
            category: .game,
            exePath: root.isEmpty ? managedSteamPrefixURL.path : root,
            workingDir: root,
            arguments: "",
            iconPath: "",
            runnerMode: .customWine,
            wineRoot: preferredWineRoot,
            winePrefix: managedSteamPrefixURL.path,
            graphicsBackend: .d3dmetal,
            customEnv: [
                "PORT86_CEF_MODE": steamMode.rawValue,
                "PORT86_PROVIDER": ProductProvider.steam.rawValue,
            ]
        )
    }

    func backendResolution(for item: LibraryItem) -> BackendResolution {
        BackendCompatibility.resolve(
            containerKind: item.runnerMode == .crossoverBottle ? .crossover : .wine,
            requested: item.graphicsBackend.rawValue,
            installedLayers: installedLayerKinds
        )
    }

    var port86SupportDir: URL {
        Port86Paths.supportDirectory()
    }

    var defaultPrefixesRoot: URL {
        port86SupportDir.appendingPathComponent("Prefixes", isDirectory: true)
    }

    var defaultEnginesRoot: URL {
        port86SupportDir.appendingPathComponent("Engines", isDirectory: true)
    }

    var defaultLayersRoot: URL {
        port86SupportDir.appendingPathComponent("Layers", isDirectory: true)
    }

    var managedSteamPrefixURL: URL {
        defaultPrefixesRoot.appendingPathComponent("Steam", isDirectory: true)
    }

    init() {
        discoverPaths()
        self.prefixesDir = defaultPrefixesRoot.path
        self.layersDir = defaultLayersRoot.path
    }

    func navigateToEngines() {
        requestedSettingsSection = .engines
        requestedTab = .settings
    }

    func navigateToPrefixes() {
        requestedTab = .containers
    }

    func navigateToLayers() {
        requestedSettingsSection = .layers
        requestedTab = .settings
    }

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

    private func isValidRuntimeDir(_ path: String) -> Bool {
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

    func appendConsole(_ line: String) {
        if !line.isEmpty, let operationID = operations.active.last?.id {
            operations.appendLog(id: operationID, text: line)
        }
    }

    private func shellQuoteForLog(_ value: String) -> String {
        if value.isEmpty { return "''" }
        return "'" + value.replacingOccurrences(of: "'", with: "'\"'\"'") + "'"
    }

    func appendLiveLog(_ text: String) {
        if !text.isEmpty {
            liveLog += text
            liveLog = LogBuffer.clampedTail(
                liveLog,
                limit: 65_536,
                keeping: 49_152
            )
            if let installerOperationID {
                operations.appendLog(id: installerOperationID, text: text)
            }
            inspectLogChunk(text)
        }
    }

    func appendSessionLog(itemID: UUID, text: String) {
        guard !text.isEmpty else { return }
        var decoder = sessionLineDecoders[itemID] ?? StreamingLineDecoder()
        let lines = decoder.append(text)
        sessionLineDecoders[itemID] = decoder
        appendVisibleSessionLines(itemID: itemID, lines: lines)
    }

    private func appendVisibleSessionLines(itemID: UUID, lines: [String]) {
        let visible = lines.filter { !LogNoiseFilter.shouldSuppress(line: $0) }
        guard !visible.isEmpty else { return }
        let text = visible.joined(separator: "\n") + "\n"
        if var session = appSessions[itemID] {
            session.log += text
            session.log = LogBuffer.clampedTail(
                session.log,
                limit: 65_536,
                keeping: 49_152
            )
            appSessions[itemID] = session
        }
        appendLiveLog(text)
    }

    private func flushSessionLogDecoder(itemID: UUID) {
        guard var decoder = sessionLineDecoders.removeValue(forKey: itemID) else {
            return
        }
        appendVisibleSessionLines(itemID: itemID, lines: decoder.finish())
    }

    func clearLog(for sessionID: UUID?) {
        if let sessionID {
            if var session = appSessions[sessionID] {
                session.log = ""
                appSessions[sessionID] = session
            }
        } else {
            liveLog = ""
            detectedMissingVerbs = []
            detectedLocaleEmulatorHint = false
        }
    }

    func dismissFinishedSession(_ id: UUID) {
        guard appSessions[id]?.isRunning != true else { return }
        appSessions.removeValue(forKey: id)
        sessionLineDecoders.removeValue(forKey: id)
        sessionOrder.removeAll { $0 == id }
        if activeLogFilterID == id {
            activeLogFilterID = nil
        }
    }

    private func inspectLogChunk(_ text: String) {
        if text.contains("LepCreateProcess") || text.localizedCaseInsensitiveContains("0xC0000142") {
            detectedLocaleEmulatorHint = true
        }
        for line in text.components(separatedBy: .newlines) {
            let low = line.lowercased()
            guard low.contains("not found") || low.contains("import_dll") || low.contains("failed to load module") else {
                continue
            }
            let candidates: [(pattern: String, verb: String, label: String)] = [
                ("mfc140", "vcrun2022", "MFC / VC++ 2022"),
                ("vcruntime140", "vcrun2022", "VC++ 2022 Runtime"),
                ("msvcp140", "vcrun2022", "VC++ 2022 Runtime"),
                ("concrt140", "vcrun2022", "VC++ 2022 Runtime"),
                ("vcomp140", "vcrun2022", "VC++ 2022 OpenMP"),
                ("mfc120", "vcrun2013", "VC++ 2013 Runtime"),
                ("msvcr120", "vcrun2013", "VC++ 2013 Runtime"),
                ("msvcp120", "vcrun2013", "VC++ 2013 Runtime"),
                ("mfc100", "vcrun2010", "VC++ 2010 Runtime"),
                ("msvcr100", "vcrun2010", "VC++ 2010 Runtime"),
                ("d3dcompiler_47", "d3dcompiler_47", "D3DCompiler 47"),
                ("d3dcompiler_43", "d3dcompiler_43", "D3DCompiler 43"),
                ("d3dx9_", "d3dcompiler_43", "DirectX 9 Runtime"),
                ("d3dx10_", "d3dcompiler_43", "DirectX 10 Runtime"),
                ("d3dx11_", "d3dcompiler_43", "DirectX 11 Runtime"),
                ("riched20", "riched20", "RichEdit 2.0"),
                ("riched32", "riched20", "RichEdit 2.0"),
                ("gdiplus", "gdiplus", "GDI+ Graphics"),
                ("mscoree", "dotnet48", ".NET Framework 4.8"),
            ]
            for c in candidates where low.contains(c.pattern) {
                if !detectedMissingVerbs.contains(where: { $0.verb == c.verb }) {
                    detectedMissingVerbs.append(MissingDllSuggestion(dllName: c.pattern, verb: c.verb, reason: c.label))
                }
            }
        }
    }

    private func isLocalPortReachable(host: String, port: UInt16, timeoutMs: Int32 = 150) -> Bool {
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { Darwin.close(fd) }

        let flags = Darwin.fcntl(fd, F_GETFL, 0)
        _ = Darwin.fcntl(fd, F_SETFL, flags | O_NONBLOCK)

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        guard host.withCString({ inet_pton(AF_INET, $0, &addr.sin_addr) }) == 1 else {
            return false
        }

        let res = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if res == 0 { return true }
        guard errno == EINPROGRESS else { return false }

        var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
        let pollRes = Darwin.poll(&pfd, 1, timeoutMs)
        guard pollRes > 0 else { return false }
        var soError: Int32 = 0
        var len = socklen_t(MemoryLayout<Int32>.size)
        guard Darwin.getsockopt(fd, SOL_SOCKET, SO_ERROR, &soError, &len) == 0 else {
            return false
        }
        return soError == 0
    }

    func resolvePreferredProxy() -> (url: String, host: String, port: Int)? {
        let env = ProcessInfo.processInfo.environment
        for key in ["https_proxy", "HTTPS_PROXY", "http_proxy", "HTTP_PROXY", "ALL_PROXY", "all_proxy"] {
            if let raw = env[key]?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty,
               let parsed = URL(string: raw.contains("://") ? raw : "http://\(raw)"),
               let host = parsed.host, !host.isEmpty {
                let port = parsed.port ?? 7890
                return (raw, host, port)
            }
        }
        if let settings = CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any] {
            for (enableKey, hostKey, portKey) in [
                ("HTTPSEnable", "HTTPSProxy", "HTTPSPort"),
                ("HTTPEnable", "HTTPProxy", "HTTPPort"),
            ] {
                if let enabled = settings[enableKey] as? Int, enabled == 1,
                   let host = settings[hostKey] as? String, !host.isEmpty,
                   let port = settings[portKey] as? Int, port > 0 {
                    if host == "127.0.0.1" || host == "localhost" {
                        if isLocalPortReachable(host: "127.0.0.1", port: UInt16(port)) {
                            return ("http://\(host):\(port)", host, port)
                        }
                    } else {
                        return ("http://\(host):\(port)", host, port)
                    }
                }
            }
        }
        if isLocalPortReachable(host: "127.0.0.1", port: 7890) {
            return ("http://127.0.0.1:7890", "127.0.0.1", 7890)
        }
        return nil
    }

    private func buildCLIEnvironment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let basePath = env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        if !basePath.contains("/usr/bin") {
            env["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin:" + basePath
        }
        if !resolvedRuntimePath.isEmpty {
            env["GPTK_X86_RUNTIME_DIR"] = resolvedRuntimePath
        }
        if env["https_proxy"] == nil && env["HTTPS_PROXY"] == nil, let proxy = resolvePreferredProxy() {
            env["http_proxy"] = proxy.url
            env["https_proxy"] = proxy.url
            env["HTTP_PROXY"] = proxy.url
            env["HTTPS_PROXY"] = proxy.url
        }
        return env
    }

    func runCLI(arguments: [String], extraEnv: [String: String] = [:]) async -> CLIResult {
        guard !cliScriptPath.isEmpty else {
            return CLIResult(exitCode: 127, stdout: "", stderr: "gptk-x86 helper script not found.")
        }

        let script = cliScriptPath
        var env = buildCLIEnvironment()
        for (k, v) in extraEnv { env[k] = v }

        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
                proc.arguments = [script] + arguments
                proc.environment = env
                proc.standardInput = FileHandle.nullDevice

                let outPipe = Pipe()
                let errPipe = Pipe()
                proc.standardOutput = outPipe
                proc.standardError = errPipe

                do {
                    try proc.run()
                } catch {
                    continuation.resume(returning: CLIResult(exitCode: 1, stdout: "", stderr: error.localizedDescription))
                    return
                }

                var outData = Data()
                var errData = Data()
                let group = DispatchGroup()
                group.enter()
                DispatchQueue.global().async {
                    outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                    group.leave()
                }
                group.enter()
                DispatchQueue.global().async {
                    errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                    group.leave()
                }
                proc.waitUntilExit()
                group.wait()

                let outStr = String(data: outData, encoding: .utf8) ?? ""
                let errStr = String(data: errData, encoding: .utf8) ?? ""
                continuation.resume(returning: CLIResult(exitCode: proc.terminationStatus, stdout: outStr, stderr: errStr))
            }
        }
    }

    func cancelActivePrefixTask() {
        for operation in operations.active {
            cancelledOperationIDs.insert(operation.id)
            operations.appendLog(
                id: operation.id,
                text: "[Port86] 已由用户取消后台任务。"
            )
            operations.cancel(id: operation.id)
            cancelProcess(for: operation.id)
        }
        activeDownloadTask?.cancel()
    }

    private func handleStreamingProgressLine(_ line: String, operationID: UUID) {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if trimmed.hasPrefix("PORT86_PROGRESS:") {
            let payload = String(trimmed.dropFirst("PORT86_PROGRESS:".count))
            let parts = payload.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            if parts.count == 2 {
                let nums = parts[0].split(separator: "/")
                if nums.count == 2, let cur = Double(nums[0]), let tot = Double(nums[1]), tot > 0 {
                    operations.update(
                        id: operationID,
                        progress: min(1.0, max(0.0, cur / tot))
                    )
                }
                let msg = String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !msg.isEmpty {
                    operations.update(
                        id: operationID,
                        phase: msg,
                        detail: msg
                    )
                }
            }
        } else {
            if LogNoiseFilter.isActionableDiagnostic(line: trimmed) {
                operations.update(
                    id: operationID,
                    detail: String(trimmed.prefix(240))
                )
            }
        }
    }

    func runCLIStreaming(
        arguments: [String],
        extraEnv: [String: String] = [:],
        operation: OperationRequest? = nil,
        existingOperationID: UUID? = nil
    ) async -> CLIResult {
        guard !cliScriptPath.isEmpty else {
            return CLIResult(exitCode: 127, stdout: "", stderr: "gptk-x86 helper script not found.")
        }

        let ownsOperation = existingOperationID == nil
        let operationID: UUID
        if let existingOperationID {
            operationID = existingOperationID
        } else {
            let request = operation ?? OperationCatalog.infer(arguments: arguments)
            operationID = operations.start(
                kind: request.kind,
                title: request.title,
                phase: "准备中",
                cancellable: request.cancellable
            )
        }
        operations.appendLog(
            id: operationID,
            text: "$ gptk-x86 \(arguments.map(shellQuoteForLog).joined(separator: " "))"
        )

        let script = cliScriptPath
        var env = buildCLIEnvironment()
        for (k, v) in extraEnv { env[k] = v }

        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
                proc.arguments = [script] + arguments
                proc.environment = env
                proc.standardInput = FileHandle.nullDevice

                let outPipe = Pipe()
                let errPipe = Pipe()
                proc.standardOutput = outPipe
                proc.standardError = errPipe

                let capture = StreamCaptureState()
                let lineState = StreamingLineState()

                outPipe.fileHandleForReading.readabilityHandler = { handle in
                    let d = handle.availableData
                    if d.isEmpty { handle.readabilityHandler = nil; return }
                    capture.appendOut(d)
                }
                errPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
                    let d = handle.availableData
                    if d.isEmpty { handle.readabilityHandler = nil; return }
                    capture.appendErr(d)
                    if let t = String(data: d, encoding: .utf8) {
                        let lines = lineState.append(t)
                        DispatchQueue.main.async {
                            guard let self else { return }
                            let visibleLines = lines.filter {
                                !LogNoiseFilter.shouldSuppress(line: $0)
                            }
                            for line in visibleLines {
                                self.handleStreamingProgressLine(line, operationID: operationID)
                                self.operations.appendLog(id: operationID, text: line)
                            }
                        }
                    }
                }

                do {
                    try proc.run()
                } catch {
                    if ownsOperation {
                        DispatchQueue.main.async {
                            self.operations.fail(
                                id: operationID,
                                error: error.localizedDescription
                            )
                        }
                    }
                    outPipe.fileHandleForReading.readabilityHandler = nil
                    errPipe.fileHandleForReading.readabilityHandler = nil
                    continuation.resume(returning: CLIResult(exitCode: 1, stdout: "", stderr: error.localizedDescription))
                    return
                }

                DispatchQueue.main.async {
                    self.operationProcesses[operationID] = proc
                }

                proc.waitUntilExit()
                outPipe.fileHandleForReading.readabilityHandler = nil
                errPipe.fileHandleForReading.readabilityHandler = nil
                // A launcher such as Wine's start.exe can exit while its UI child
                // keeps inherited pipe descriptors open. Do not wait for EOF.
                try? outPipe.fileHandleForReading.close()
                try? errPipe.fileHandleForReading.close()
                let done = capture.finish(remOut: Data(), remErr: Data())
                let remainingLines = lineState.finish()

                DispatchQueue.main.async {
                    for line in remainingLines where !LogNoiseFilter.shouldSuppress(line: line) {
                        self.handleStreamingProgressLine(line, operationID: operationID)
                        self.operations.appendLog(id: operationID, text: line)
                    }
                    self.operationProcesses.removeValue(forKey: operationID)
                    if ownsOperation {
                        if self.cancelledOperationIDs.remove(operationID) != nil {
                            self.operations.cancel(id: operationID)
                        } else if proc.terminationStatus == 0 {
                            self.operations.complete(id: operationID)
                        } else {
                            let message = LogNoiseFilter.errorSummary(done.errStr)
                            self.operations.fail(
                                id: operationID,
                                error: message.isEmpty ? "命令执行失败。" : message
                            )
                        }
                    }
                }
                continuation.resume(returning: CLIResult(
                    exitCode: proc.terminationStatus,
                    stdout: done.outStr,
                    stderr: done.errStr
                ))
            }
        }
    }

    func cancelOperation(_ id: UUID) {
        cancelledOperationIDs.insert(id)
        operations.cancel(id: id)
        cancelProcess(for: id)
        if activeDownloadOperationID == id {
            activeDownloadTask?.cancel()
        }
    }

    private func cancelProcess(for operationID: UUID) {
        guard let process = operationProcesses[operationID], process.isRunning else {
            return
        }
        let pid = process.processIdentifier
        if pid > 0 {
            DispatchQueue.global(qos: .userInitiated).async {
                let killer = Process()
                killer.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
                killer.arguments = ["-TERM", "-P", "\(pid)"]
                killer.standardInput = FileHandle.nullDevice
                try? killer.run()
                killer.waitUntilExit()
            }
        }
        process.terminate()
    }

    private func runExecutableDirect(path: String, arguments: [String], extraEnv: [String: String] = [:]) async -> CLIResult {
        var env = buildCLIEnvironment()
        for (k, v) in extraEnv { env[k] = v }
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: path)
                proc.arguments = arguments
                proc.environment = env
                proc.standardInput = FileHandle.nullDevice

                let outPipe = Pipe()
                let errPipe = Pipe()
                proc.standardOutput = outPipe
                proc.standardError = errPipe

                do {
                    try proc.run()
                } catch {
                    continuation.resume(returning: CLIResult(exitCode: 1, stdout: "", stderr: error.localizedDescription))
                    return
                }

                var outData = Data()
                var errData = Data()
                let group = DispatchGroup()
                group.enter()
                DispatchQueue.global().async {
                    outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                    group.leave()
                }
                group.enter()
                DispatchQueue.global().async {
                    errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                    group.leave()
                }
                proc.waitUntilExit()
                group.wait()

                continuation.resume(returning: CLIResult(
                    exitCode: proc.terminationStatus,
                    stdout: String(data: outData, encoding: .utf8) ?? "",
                    stderr: String(data: errData, encoding: .utf8) ?? ""
                ))
            }
        }
    }

    func handleIncomingURLs(_ urls: [URL]) {
        let valid = urls.filter { url in
            let ext = url.pathExtension.lowercased()
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
                return true
            }
            return ext == "exe" || ext == "msi"
        }
        if !valid.isEmpty {
            pendingIncomingURLs.append(contentsOf: valid)
        }
    }

    func refreshAll(extraPrefixes: [String] = []) async {
        let operationID = operations.start(
            kind: .refresh,
            title: "刷新 Port86 状态",
            phase: "读取容器、引擎与诊断信息",
            cancellable: false
        )
        defer { operations.complete(id: operationID) }
        lastError = nil
        bottlesState = .loading
        prefixesState = .loading
        layersState = .loading
        doctorState = .loading
        cacheState = .loading
        steamState = .loading
        await refreshBottles()
        await refreshPrefixes(extraPrefixes: extraPrefixes)
        await refreshLayers()
        await refreshDoctor()
        await refreshCache()
        await refreshSteamStatus()
    }

    func refreshSteamStatus() async {
        let res = await runCLI(
            arguments: SteamCommand.status(prefix: managedSteamPrefixURL.path).arguments
        )
        guard res.exitCode == 0, let data = res.stdout.data(using: .utf8) else {
            steamStatus = nil
            steamState = .failed(res.stderr.isEmpty ? "Steam status failed." : res.stderr)
            return
        }
        do {
            let status = try JSONDecoder().decode(SteamStatus.self, from: data)
            steamStatus = status
            steamState = .ready(status)
        } catch {
            steamStatus = nil
            steamState = .failed(error.localizedDescription)
        }
    }

    func installSteam() async -> Bool {
        isSteamBusy = true
        defer { isSteamBusy = false }
        lastError = nil
        let res = await runCLIStreaming(
            arguments: SteamCommand.install(prefix: managedSteamPrefixURL.path).arguments,
            operation: OperationRequest(
                kind: .steamInstall,
                title: "安装 Steam",
                cancellable: true
            )
        )
        if res.exitCode != 0 {
            let stderrSummary = LogNoiseFilter.errorSummary(res.stderr)
            lastError = stderrSummary.isEmpty
                ? LogNoiseFilter.errorSummary(res.stdout)
                : stderrSummary
            return false
        }
        await refreshSteamStatus()
        return true
    }

    func patchSteamWebHelper(mode: SteamCEFMode, resumeUpdates: Bool = false) async -> Bool {
        steamMode = mode
        isSteamBusy = true
        defer { isSteamBusy = false }
        lastError = nil
        let res = await runCLIStreaming(
            arguments: SteamCommand.patchWebHelper(
                prefix: managedSteamPrefixURL.path,
                mode: mode,
                resumeUpdates: resumeUpdates
            ).arguments
        )
        if res.exitCode != 0 {
            let stderrSummary = LogNoiseFilter.errorSummary(res.stderr)
            lastError = stderrSummary.isEmpty
                ? LogNoiseFilter.errorSummary(res.stdout)
                : stderrSummary
            return false
        }
        await refreshSteamStatus()
        return true
    }

    func launchManagedSteam(
        appID: String? = nil,
        language: SteamLanguage = .simplifiedChinese
    ) async -> Bool {
        isSteamBusy = true
        defer { isSteamBusy = false }
        lastError = nil
        let res = await runCLIStreaming(
            arguments: SteamCommand.launch(
                prefix: managedSteamPrefixURL.path,
                appid: appID,
                mode: steamMode,
                language: language,
                dryRun: false
            ).arguments,
            operation: OperationRequest(
                kind: .steamLaunch,
                title: appID == nil ? "启动 Steam" : "启动 Steam 游戏 \(appID!)",
                cancellable: true
            )
        )
        if res.exitCode != 0 {
            let stderrSummary = LogNoiseFilter.errorSummary(res.stderr)
            lastError = stderrSummary.isEmpty
                ? LogNoiseFilter.errorSummary(res.stdout)
                : stderrSummary
            return false
        }
        await refreshSteamStatus()
        return true
    }

    @discardableResult
    func syncSteamLibrary(into store: LibraryStore) async -> Int {
        isSteamBusy = true
        defer { isSteamBusy = false }
        let operationID = operations.start(
            kind: .steamSync,
            title: "同步 Steam 游戏库",
            phase: "扫描 appmanifest",
            cancellable: false
        )
        let res = await runCLI(
            arguments: SteamCommand.scanGames(prefix: managedSteamPrefixURL.path).arguments
        )
        guard res.exitCode == 0, let data = res.stdout.data(using: .utf8),
              let scan = try? JSONDecoder().decode(SteamScanResponse.self, from: data) else {
            lastError = res.stderr.isEmpty ? "Steam library scan failed." : res.stderr
            operations.fail(
                id: operationID,
                error: lastError ?? "Steam library scan failed."
            )
            return 0
        }
        steamScanResponse = scan
        guard let steamRoot = steamStatus?.steamRoot ?? scan.libraries.first?.path else {
            operations.complete(id: operationID)
            return 0
        }
        let steamExe = URL(fileURLWithPath: steamRoot)
            .appendingPathComponent("steam.exe")
            .path
        let wineRoot = preferredWineRoot
        let existing = Set(
            store.items.flatMap {
                [$0.resolvedProductID, $0.customEnv["PORT86_STEAM_APPID"].map(ProductID.steamGame) ?? ""]
                    .filter { !$0.isEmpty }
            }
        )
        var added = 0
        for game in scan.apps where !existing.contains(ProductID.steamGame(game.appid)) {
            store.add(LibraryItem(
                title: game.name,
                provider: .steam,
                productID: ProductID.steamGame(game.appid),
                productKind: .game,
                containerID: ContainerID.wine(managedSteamPrefixURL.path).rawValue,
                category: .game,
                exePath: steamExe,
                workingDir: steamRoot,
                arguments: "-silent -applaunch \(game.appid)",
                runnerMode: .customWine,
                wineRoot: wineRoot,
                winePrefix: managedSteamPrefixURL.path,
                graphicsBackend: .d3dmetal,
                customEnv: [
                    "PORT86_STEAM_APPID": game.appid,
                    "PORT86_CEF_MODE": steamMode.rawValue,
                ]
            ))
            added += 1
        }
        operations.update(
            id: operationID,
            phase: "完成",
            detail: "新增 \(added) 个游戏",
            progress: 1
        )
        operations.complete(id: operationID)
        return added
    }

    func refreshBottles() async {
        let res = await runCLI(arguments: ["bottles", "--json"])
        if res.exitCode != 0 {
            lastError = res.stderr.isEmpty ? "Failed to query CrossOver bottles." : res.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            bottlesState = .failed(lastError ?? "Failed to query CrossOver bottles.")
            appendConsole("[bottles] ERROR: \(lastError ?? "")")
            return
        }
        guard let data = res.stdout.data(using: .utf8) else {
            bottlesState = .failed("Empty bottles response.")
            return
        }
        do {
            let decoded = try JSONDecoder().decode(BottlesResponse.self, from: data)
            bottlesResponse = decoded
            bottlesState = .ready(decoded)
            if let dir = decoded.runtime.runtimeDir, !dir.isEmpty {
                resolvedRuntimePath = dir
            }
            if selectedBottleName.isEmpty || !decoded.bottles.contains(where: { $0.bottle == selectedBottleName }) {
                if let first = decoded.bottles.first {
                    selectBottle(first)
                }
            } else if let current = decoded.bottles.first(where: { $0.bottle == selectedBottleName }) {
                editedOptions = current.options
            }
        } catch {
            lastError = "Failed to decode bottles JSON: \(error.localizedDescription)"
            bottlesState = .failed(lastError ?? "Failed to decode bottles JSON.")
            appendConsole("[bottles] decode error: \(error)")
        }
    }

    func selectBottle(_ info: BottleInfo) {
        selectedBottleName = info.bottle
        editedOptions = info.options
    }

    func refreshPrefixes(extraPrefixes: [String] = []) async {
        var args = ["prefix", "list", "--json"]
        let nonEmptyExtra = extraPrefixes.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        if !nonEmptyExtra.isEmpty {
            args.append("--extra-prefix")
            args.append(contentsOf: nonEmptyExtra)
        }
        let res = await runCLI(arguments: args)
        if res.exitCode != 0 {
            prefixesState = .failed(res.stderr.isEmpty ? "Prefix list failed." : res.stderr)
            appendConsole("[prefix list] ERROR: \(res.stderr)")
            return
        }
        guard let data = res.stdout.data(using: .utf8) else {
            prefixesState = .failed("Empty prefix list response.")
            return
        }
        do {
            let decoded = try JSONDecoder().decode(PrefixListResponse.self, from: data)
            prefixesDir = decoded.prefixesDir
            prefixes = decoded.prefixes
            prefixesState = .ready(decoded.prefixes)
            if selectedPrefixPath.isEmpty || !decoded.prefixes.contains(where: { $0.path == selectedPrefixPath }) {
                selectedPrefixPath = decoded.prefixes.first?.path ?? ""
            }
        } catch {
            prefixesState = .failed(error.localizedDescription)
            appendConsole("[prefix list] decode error: \(error)")
        }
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

    func createPrefix(
        name: String,
        wineRoot: String,
        cjkFonts: Bool,
        fontMode: String = "noto",
        fontSmooth: String = "rgb",
        dpi: Int,
        preset: String,
        noWinetricks: Bool = false
    ) async -> PrefixSummary? {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty else {
            lastError = "Prefix name is required."
            return nil
        }
        guard !wineRoot.isEmpty || !detectedWineEngines.isEmpty else {
            lastError = "No standalone Wine engine installed. Download open-source WineCX or import a Wine engine first."
            return nil
        }

        let safeFolder = cleanName.replacingOccurrences(of: "/", with: "_")
        let targetPath = defaultPrefixesRoot.appendingPathComponent(safeFolder).path

        lastError = nil
        var args = [
            "prefix", "init",
            "--prefix", targetPath,
            "--wine", wineRoot.isEmpty ? "auto" : wineRoot,
            "--name", cleanName,
            "--font-mode", fontMode,
            "--smooth", fontSmooth,
            "--dpi", "\(dpi)",
            "--preset", preset,
            "--json",
        ]
        if cjkFonts { args.append("--cjk-fonts") }
        if noWinetricks { args.append("--no-winetricks") }
        appendConsole("$ gptk-x86 " + args.joined(separator: " "))

        let res = await runCLIStreaming(
            arguments: args,
            operation: OperationRequest(
                kind: .containerInit,
                title: "创建容器 \(cleanName)",
                cancellable: true
            )
        )
        if operations.operations.last?.status == .cancelled {
            lastError = nil
            return nil
        }
        if res.exitCode != 0 {
            lastError = res.stderr.isEmpty ? res.stdout : res.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return nil
        }
        await refreshPrefixes()
        selectedPrefixPath = targetPath
        await refreshPrefixFonts(prefixPath: targetPath)
        return prefixes.first(where: { $0.path == targetPath })
    }

    func applyCJKFonts(
        prefixPath: String?,
        wineRoot: String?,
        crossoverBottle: String?,
        mode: String = "noto",
        smooth: String? = nil,
        dpi: Int? = nil
    ) async -> Bool {
        lastError = nil
        var args = ["prefix", "cjk-fonts", "--mode", mode, "--json"]
        if let crossoverBottle, !crossoverBottle.isEmpty {
            args += ["--crossover", crossoverBottle]
        } else if let prefixPath, !prefixPath.isEmpty {
            args += ["--prefix", prefixPath]
            if let wineRoot, !wineRoot.isEmpty {
                args += ["--wine", wineRoot]
            }
        } else {
            return false
        }
        if let smooth, !smooth.isEmpty {
            args += ["--smooth", smooth]
        }
        if let dpi {
            args += ["--dpi", "\(dpi)"]
        }
        appendConsole("$ gptk-x86 " + args.joined(separator: " "))
        let res = await runCLIStreaming(
            arguments: args,
            operation: OperationRequest(
                kind: .fontSetup,
                title: mode == "noto" ? "应用开源中/日文字库" : "更新字体映射",
                cancellable: true
            )
        )
        if res.exitCode != 0 {
            lastError = res.stderr.isEmpty ? res.stdout : res.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        await refreshPrefixes()
        if let prefixPath, !prefixPath.isEmpty, prefixPath == selectedPrefixPath {
            await refreshPrefixFonts(prefixPath: prefixPath)
        }
        return res.exitCode == 0
    }

    func applyFontSmooth(
        prefixPath: String?,
        wineRoot: String?,
        crossoverBottle: String?,
        mode: String
    ) async -> Bool {
        lastError = nil
        var args = ["prefix", "font-smooth", "--mode", mode, "--json"]
        if let crossoverBottle, !crossoverBottle.isEmpty {
            args += ["--crossover", crossoverBottle]
        } else if let prefixPath, !prefixPath.isEmpty {
            args += ["--prefix", prefixPath]
            if let wineRoot, !wineRoot.isEmpty {
                args += ["--wine", wineRoot]
            }
        } else {
            return false
        }
        appendConsole("$ gptk-x86 " + args.joined(separator: " "))
        let res = await runCLIStreaming(
            arguments: args,
            operation: OperationRequest(
                kind: .fontSetup,
                title: "配置字体平滑",
                cancellable: true
            )
        )
        if res.exitCode != 0 {
            lastError = res.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        await refreshPrefixes()
        return res.exitCode == 0
    }

    func importWindowsFontsDirectory(
        prefixPath: String?,
        wineRoot: String?,
        crossoverBottle: String?,
        directoryURL: URL,
        smooth: String? = nil
    ) async -> Bool {
        lastError = nil
        var args = ["prefix", "fonts", "--import-windows-dir", directoryURL.path, "--json"]
        if let crossoverBottle, !crossoverBottle.isEmpty {
            args += ["--crossover", crossoverBottle]
        } else if let prefixPath, !prefixPath.isEmpty {
            args += ["--prefix", prefixPath]
            if let wineRoot, !wineRoot.isEmpty {
                args += ["--wine", wineRoot]
            }
        } else {
            return false
        }
        if let smooth, !smooth.isEmpty {
            args += ["--smooth", smooth]
        }
        appendConsole("$ gptk-x86 " + args.joined(separator: " "))
        let res = await runCLIStreaming(
            arguments: args,
            operation: OperationRequest(
                kind: .fontSetup,
                title: "导入 Windows 字体",
                cancellable: true
            )
        )
        if res.exitCode != 0 {
            lastError = res.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        } else if let data = res.stdout.data(using: .utf8),
                  let decoded = try? JSONDecoder().decode(PrefixFontsResponse.self, from: data) {
            selectedPrefixFonts = decoded.fonts
        }
        await refreshPrefixes()
        return res.exitCode == 0
    }

    func refreshPrefixFonts(prefixPath: String?, crossoverBottle: String? = nil) async {
        var args = ["prefix", "fonts", "--list", "--json"]
        if let crossoverBottle, !crossoverBottle.isEmpty {
            args += ["--crossover", crossoverBottle]
        } else if let prefixPath, !prefixPath.isEmpty {
            args += ["--prefix", prefixPath]
        } else {
            selectedPrefixFonts = []
            return
        }
        let res = await runCLI(arguments: args)
        guard res.exitCode == 0, let data = res.stdout.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(PrefixFontsResponse.self, from: data) else {
            return
        }
        selectedPrefixFonts = decoded.fonts
    }

    func addCustomFonts(prefixPath: String?, crossoverBottle: String? = nil, urls: [URL]) async -> Bool {
        guard !urls.isEmpty else { return false }
        lastError = nil
        var args = ["prefix", "fonts", "--json"]
        if let crossoverBottle, !crossoverBottle.isEmpty {
            args += ["--crossover", crossoverBottle]
        } else if let prefixPath, !prefixPath.isEmpty {
            args += ["--prefix", prefixPath]
        } else {
            return false
        }
        args.append("--add")
        args.append(contentsOf: urls.map(\.path))
        appendConsole("$ gptk-x86 " + args.joined(separator: " "))
        let res = await runCLIStreaming(
            arguments: args,
            operation: OperationRequest(
                kind: .fontSetup,
                title: "导入自定义字体",
                cancellable: true
            )
        )
        if res.exitCode != 0 {
            lastError = res.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        } else if let data = res.stdout.data(using: .utf8),
                  let decoded = try? JSONDecoder().decode(PrefixFontsResponse.self, from: data) {
            selectedPrefixFonts = decoded.fonts
        }
        await refreshPrefixes()
        return res.exitCode == 0
    }

    func removeCustomFont(prefixPath: String?, crossoverBottle: String? = nil, filename: String) async -> Bool {
        lastError = nil
        var args = ["prefix", "fonts", "--json"]
        if let crossoverBottle, !crossoverBottle.isEmpty {
            args += ["--crossover", crossoverBottle]
        } else if let prefixPath, !prefixPath.isEmpty {
            args += ["--prefix", prefixPath]
        } else {
            return false
        }
        args += ["--remove", filename]
        appendConsole("$ gptk-x86 " + args.joined(separator: " "))
        let res = await runCLIStreaming(
            arguments: args,
            operation: OperationRequest(
                kind: .fontSetup,
                title: "移除自定义字体",
                cancellable: true
            )
        )
        if res.exitCode != 0 {
            lastError = res.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        } else if let data = res.stdout.data(using: .utf8),
                  let decoded = try? JSONDecoder().decode(PrefixFontsResponse.self, from: data) {
            selectedPrefixFonts = decoded.fonts
        }
        await refreshPrefixes()
        return res.exitCode == 0
    }

    func applyDPI(prefixPath: String?, wineRoot: String?, crossoverBottle: String?, dpi: Int) async -> Bool {
        lastError = nil
        var args = ["prefix", "dpi", "--dpi", "\(dpi)", "--json"]
        if let crossoverBottle, !crossoverBottle.isEmpty {
            args += ["--crossover", crossoverBottle]
        } else if let prefixPath, !prefixPath.isEmpty {
            args += ["--prefix", prefixPath]
            if let wineRoot, !wineRoot.isEmpty {
                args += ["--wine", wineRoot]
            }
        } else {
            return false
        }
        appendConsole("$ gptk-x86 " + args.joined(separator: " "))
        let res = await runCLIStreaming(
            arguments: args,
            operation: OperationRequest(
                kind: .containerConfig,
                title: "设置容器 DPI",
                cancellable: true
            )
        )
        if res.exitCode != 0 {
            lastError = res.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        await refreshPrefixes()
        return res.exitCode == 0
    }

    func applyRetinaMode(prefixPath: String?, wineRoot: String?, crossoverBottle: String?, enabled: Bool) async -> Bool {
        lastError = nil
        var args = ["prefix", "retina", "--mode", enabled ? "on" : "off", "--json"]
        if let crossoverBottle, !crossoverBottle.isEmpty {
            args += ["--crossover", crossoverBottle]
        } else if let prefixPath, !prefixPath.isEmpty {
            args += ["--prefix", prefixPath]
            if let wineRoot, !wineRoot.isEmpty {
                args += ["--wine", wineRoot]
            }
        } else {
            return false
        }
        appendConsole("$ gptk-x86 " + args.joined(separator: " "))
        let res = await runCLIStreaming(
            arguments: args,
            operation: OperationRequest(
                kind: .containerConfig,
                title: "设置 RetinaMode",
                cancellable: true
            )
        )
        if res.exitCode != 0 {
            lastError = res.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        await refreshPrefixes()
        return res.exitCode == 0
    }

    func applyWinver(
        prefixPath: String?,
        wineRoot: String?,
        crossoverBottle: String?,
        version: String
    ) async -> Bool {
        lastError = nil
        var args = ["prefix", "winver", "--version", version, "--json"]
        if let crossoverBottle, !crossoverBottle.isEmpty {
            args += ["--crossover", crossoverBottle]
        } else if let prefixPath, !prefixPath.isEmpty {
            args += ["--prefix", prefixPath]
            if let wineRoot, !wineRoot.isEmpty {
                args += ["--wine", wineRoot]
            }
        } else {
            return false
        }
        appendConsole("$ gptk-x86 " + args.joined(separator: " "))
        let res = await runCLIStreaming(
            arguments: args,
            operation: OperationRequest(
                kind: .containerConfig,
                title: "设置 Windows 版本",
                cancellable: true
            )
        )
        if res.exitCode != 0 {
            lastError = res.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        await refreshPrefixes()
        return res.exitCode == 0
    }

    func clonePrefix(sourcePath: String, newName: String) async -> Bool {
        let clean = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else {
            lastError = "Clone name cannot be empty."
            return false
        }
        lastError = nil
        let operationID = operations.start(
            kind: .containerClone,
            title: "克隆容器 \(clean)",
            phase: "APFS CoW 复制",
            cancellable: false
        )
        let args = ["prefix", "clone", "--source", sourcePath, "--name", clean, "--json"]
        appendConsole("$ gptk-x86 " + args.joined(separator: " "))
        let res = await runCLI(arguments: args)
        if !res.stdout.isEmpty { appendConsole(res.stdout) }
        if !res.stderr.isEmpty { appendConsole(res.stderr) }
        var clonedDest: String?
        if res.exitCode == 0,
           let data = res.stdout.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(PrefixCloneResponse.self, from: data) {
            clonedDest = decoded.dest
            lastClonePerformance = ClonePerformance(
                dest: decoded.dest,
                cowUsed: decoded.cowUsed,
                elapsedMs: decoded.elapsedMs
            )
            operations.update(
                id: operationID,
                phase: decoded.cowUsed ? "APFS 克隆完成" : "完整复制完成",
                detail: decoded.elapsedMs.map { "耗时 \($0) ms" } ?? "",
                progress: 1
            )
            operations.complete(id: operationID)
        } else if res.exitCode != 0 {
            lastError = res.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            operations.fail(
                id: operationID,
                error: lastError ?? "容器克隆失败。"
            )
        } else {
            operations.complete(id: operationID)
        }
        await refreshPrefixes()
        if let clonedDest, prefixes.contains(where: { $0.path == clonedDest }) {
            selectedPrefixPath = clonedDest
        }
        return res.exitCode == 0
    }

    func managePrefixDrives(
        prefixPath: String,
        setMapping: (letter: String, folderURL: URL)? = nil,
        removeLetter: String? = nil,
        zDrive: Bool? = nil
    ) async -> Bool {
        lastError = nil
        var args = ["prefix", "drives", "--prefix", prefixPath, "--json"]
        if let setMapping {
            args += ["--set", "\(setMapping.letter)=\(setMapping.folderURL.path)"]
        }
        if let removeLetter, !removeLetter.isEmpty {
            args += ["--remove", removeLetter]
        }
        if let zDrive {
            args += ["--z-drive", zDrive ? "on" : "off"]
        }
        appendConsole("$ gptk-x86 " + args.joined(separator: " "))
        let res = await runCLIStreaming(
            arguments: args,
            operation: OperationRequest(
                kind: .containerConfig,
                title: "更新盘符映射",
                cancellable: true
            )
        )
        if res.exitCode != 0 {
            lastError = res.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        await refreshPrefixes()
        return res.exitCode == 0
    }

    func runWinetricks(prefixPath: String, wineRoot: String?, preset: String?, verbs: [String], force: Bool = false) async -> Bool {
        lastError = nil
        var operationSucceeded = false
        let operationID = operations.start(
            kind: .runtimeInstall,
            title: verbs.isEmpty ? "修复容器运行库" : "安装容器运行库",
            phase: "准备 Winetricks",
            cancellable: true
        )
        defer {
            if cancelledOperationIDs.remove(operationID) != nil {
                operations.cancel(id: operationID)
            } else if operationSucceeded {
                operations.complete(id: operationID)
            } else {
                operations.fail(
                    id: operationID,
                    error: lastError?.isEmpty == false ? lastError! : "运行库安装失败。"
                )
            }
            winetricksStepIndex = 0
            winetricksStepTotal = 0
            winetricksCurrentVerb = ""
        }

        if (preset == nil || preset?.isEmpty == true) && verbs.count > 1 {
            winetricksStepTotal = verbs.count
            for (idx, verb) in verbs.enumerated() {
                winetricksStepIndex = idx + 1
                winetricksCurrentVerb = verb
                operations.update(
                    id: operationID,
                    phase: "Winetricks \(idx + 1)/\(verbs.count)",
                    detail: verb,
                    progress: Double(idx) / Double(max(1, verbs.count))
                )
                var args = ["prefix", "winetricks", "--prefix", prefixPath, "--json"]
                if let wineRoot, !wineRoot.isEmpty {
                    args += ["--wine", wineRoot]
                }
                args += ["--verbs", verb]
                if force { args.append("--force") }
                appendConsole("$ gptk-x86 " + args.joined(separator: " "))
                let res = await runCLIStreaming(
                    arguments: args,
                    existingOperationID: operationID
                )
                if !res.stdout.isEmpty { appendConsole(res.stdout) }
                if cancelledOperationIDs.contains(operationID) {
                    lastError = nil
                    await refreshPrefixes()
                    return false
                }
                if res.exitCode != 0 {
                    if let data = res.stdout.data(using: .utf8),
                       let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                       let missingDep = obj["missing_dependency"] as? String,
                       missingDep == "cabextract" {
                        let hint = (obj["install_hint"] as? String) ?? "brew install cabextract"
                        lastError = "Winetricks 缺少 cabextract 依赖。请在终端执行：\(hint)"
                    } else {
                        lastError = res.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                    await refreshPrefixes()
                    return false
                }
            }
            await refreshPrefixes()
            operationSucceeded = true
            return true
        }

        winetricksStepTotal = verbs.isEmpty ? 0 : 1
        winetricksStepIndex = verbs.isEmpty ? 0 : 1
        winetricksCurrentVerb = verbs.first ?? (preset ?? "")
        operations.update(
            id: operationID,
            phase: preset.map { "预设 \($0)" } ?? "Winetricks",
            detail: verbs.joined(separator: ", ")
        )
        var args = ["prefix", "winetricks", "--prefix", prefixPath, "--json"]
        if let wineRoot, !wineRoot.isEmpty {
            args += ["--wine", wineRoot]
        }
        if let preset, !preset.isEmpty {
            args += ["--preset", preset]
        }
        if !verbs.isEmpty {
            args.append("--verbs")
            args.append(contentsOf: verbs)
        }
        if force {
            args.append("--force")
        }
        appendConsole("$ gptk-x86 " + args.joined(separator: " "))
        let res = await runCLIStreaming(
            arguments: args,
            existingOperationID: operationID
        )
        if !res.stdout.isEmpty { appendConsole(res.stdout) }
        if cancelledOperationIDs.contains(operationID) {
            lastError = nil
            await refreshPrefixes()
            return false
        }
        if res.exitCode != 0 {
            if let data = res.stdout.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let missingDep = obj["missing_dependency"] as? String,
               missingDep == "cabextract" {
                let hint = (obj["install_hint"] as? String) ?? "brew install cabextract"
                lastError = "Winetricks 缺少 cabextract 依赖。请在终端执行：\(hint)"
            } else {
                lastError = res.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        await refreshPrefixes()
        operationSucceeded = res.exitCode == 0
        return res.exitCode == 0
    }

    func applyPrefixDLLOverrides(
        prefixPath: String,
        wineRoot: String?,
        specifications: String
    ) async -> Bool {
        let specs = specifications
            .split(separator: ";")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !specs.isEmpty else { return true }
        var args = [
            "prefix", "dll-overrides",
            "--prefix", prefixPath,
            "--json",
        ]
        if let wineRoot, !wineRoot.isEmpty {
            args.insert(contentsOf: ["--wine", wineRoot], at: 3)
        }
        for spec in specs {
            args.insert(contentsOf: ["--set", spec], at: args.count - 1)
        }
        let res = await runCLIStreaming(arguments: args)
        if res.exitCode != 0 {
            lastError = res.stderr.isEmpty ? res.stdout : res.stderr
            return false
        }
        await refreshPrefixes()
        return true
    }

    func autoFixDetectedVerbs(for item: LibraryItem?) async {
        let verbs = Array(Set(detectedMissingVerbs.map(\.verb))).sorted()
        guard !verbs.isEmpty else { return }
        let targetPrefix = item?.winePrefix.isEmpty == false ? item?.winePrefix : (selectedPrefixPath.isEmpty ? prefixes.first?.path : selectedPrefixPath)
        guard let targetPrefix, !targetPrefix.isEmpty else {
            lastError = "No standalone Wine prefix selected for winetricks auto-fix."
            return
        }
        let wine = item?.wineRoot.isEmpty == false ? item?.wineRoot : nil
        appendLiveLog("\n[Port86] Running winetricks auto-fix: \(verbs.joined(separator: ", "))\n")
        let ok = await runWinetricks(prefixPath: targetPrefix, wineRoot: wine, preset: nil, verbs: verbs, force: false)
        if ok {
            detectedMissingVerbs.removeAll()
            appendLiveLog("[Port86] Winetricks auto-fix completed.\n")
        }
    }

    func linkGreenFolder(prefixPath: String?, crossoverBottle: String?, sourceURL: URL, customName: String? = nil) async -> LinkFolderResponse? {
        var args = ["prefix", "link-folder", "--source", sourceURL.path, "--json"]
        if let crossoverBottle, !crossoverBottle.isEmpty {
            args += ["--crossover", crossoverBottle]
        } else if let prefixPath, !prefixPath.isEmpty {
            args += ["--prefix", prefixPath]
        } else {
            lastError = "No target prefix or CrossOver bottle selected."
            return nil
        }
        if let customName, !customName.isEmpty {
            args += ["--name", customName]
        }
        let res = await runCLI(arguments: args)
        if res.exitCode != 0 {
            lastError = res.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return nil
        }
        guard let data = res.stdout.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(LinkFolderResponse.self, from: data)
    }

    func scanFolderExecutables(folderURL: URL, prefixPath: String? = nil) async -> ScanExeResponse? {
        var args = ["prefix", "scan-exe", "--folder", folderURL.path, "--json"]
        if let prefixPath, !prefixPath.isEmpty {
            args += ["--prefix", prefixPath]
        }
        let res = await runCLI(arguments: args)
        if res.exitCode != 0 {
            return nil
        }
        guard let data = res.stdout.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(ScanExeResponse.self, from: data)
    }

    func scanShortcuts(prefixPath: String?, crossoverBottle: String?) async -> [DiscoveredShortcut] {
        var args = ["prefix", "scan-shortcuts", "--json"]
        if let crossoverBottle, !crossoverBottle.isEmpty {
            args += ["--crossover", crossoverBottle]
        } else if let prefixPath, !prefixPath.isEmpty {
            args += ["--prefix", prefixPath]
        } else {
            return []
        }
        let res = await runCLI(arguments: args)
        guard res.exitCode == 0,
              let data = res.stdout.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(ScanShortcutsResponse.self, from: data) else {
            return []
        }
        return decoded.shortcuts
    }

    func extractIcon(exeHostPath: String, outPngPath: String) async -> Bool {
        let res = await runCLI(arguments: ["prefix", "extract-icon", "--exe", exeHostPath, "--out", outPngPath, "--json"])
        return res.exitCode == 0 && FileManager.default.fileExists(atPath: outPngPath)
    }

    func launchPrefixTool(prefixPath: String?, wineRoot: String?, crossoverBottle: String?, tool: String) async {
        if tool == "terminal" {
            guard !cliScriptPath.isEmpty else {
                lastError = "gptk-x86 CLI script not found."
                return
            }
            let resolvedPrefix: String
            let resolvedWineRoot: String
            let resolvedBottle: String?

            if let crossoverBottle, !crossoverBottle.isEmpty {
                guard let bottle = bottlesResponse?.bottles.first(
                    where: { $0.bottle == crossoverBottle }
                ) else {
                    lastError = "CrossOver container not found: \(crossoverBottle)"
                    return
                }
                resolvedPrefix = bottle.bottlePath
                resolvedWineRoot = bottle.cxRoot
                    ?? "/Applications/CrossOver.app/Contents/SharedSupport/CrossOver"
                resolvedBottle = crossoverBottle
            } else if let prefixPath, !prefixPath.isEmpty {
                resolvedPrefix = prefixPath
                resolvedWineRoot = wineRoot
                    ?? prefixes.first(where: { $0.path == prefixPath })?.wineRoot
                    ?? preferredWineEngine?.wineRoot
                    ?? ""
                resolvedBottle = nil
            } else {
                lastError = "A Wine container or CrossOver bottle is required."
                return
            }

            guard !resolvedWineRoot.isEmpty else {
                lastError = "No Wine engine is available for this container."
                return
            }
            let launchScript = TerminalLaunchScript(
                containerName: URL(fileURLWithPath: resolvedPrefix).lastPathComponent,
                prefixPath: resolvedPrefix,
                wineRoot: resolvedWineRoot,
                runtimePath: resolvedBottle == nil ? resolvedRuntimePath : nil,
                cliPath: cliScriptPath,
                crossoverBottle: resolvedBottle
            )
            do {
                try await ContainerTerminalLauncher.open(launchScript)
            } catch {
                lastError = "Could not open Terminal.app: \(error.localizedDescription)"
            }
            return
        }

        var args = ["prefix", "tool"]
        if let crossoverBottle, !crossoverBottle.isEmpty {
            args += ["--crossover", crossoverBottle]
        } else if let prefixPath, !prefixPath.isEmpty {
            args += ["--prefix", prefixPath]
            if let wineRoot, !wineRoot.isEmpty {
                args += ["--wine", wineRoot]
            }
        } else {
            return
        }
        args.append(tool)
        appendConsole("$ gptk-x86 " + args.joined(separator: " "))
        let res = await runCLI(arguments: args)
        if !res.stdout.isEmpty { appendConsole(res.stdout) }
        if !res.stderr.isEmpty { appendConsole(res.stderr) }
    }

    func deletePrefixDirectory(path: String) async -> Bool {
        let fm = FileManager.default
        let allowedRoot = defaultPrefixesRoot.standardizedFileURL.resolvingSymlinksInPath()
        let rawTarget = URL(fileURLWithPath: path).standardizedFileURL
        if let vals = try? rawTarget.resourceValues(forKeys: [.isSymbolicLinkKey]),
           vals.isSymbolicLink == true {
            lastError = "Refusing to delete symbolic link prefix path: \(rawTarget.path)"
            return false
        }
        let resolvedTarget = rawTarget.resolvingSymlinksInPath()
        let allowedBase = allowedRoot.path.hasSuffix("/") ? allowedRoot.path : allowedRoot.path + "/"
        guard resolvedTarget.path.hasPrefix(allowedBase),
              resolvedTarget.path != allowedRoot.path,
              !resolvedTarget.path.contains("/Applications/CrossOver.app") else {
            lastError = "Refusing to delete directory outside Port86 Prefixes: \(resolvedTarget.path)"
            return false
        }

        await launchPrefixTool(prefixPath: resolvedTarget.path, wineRoot: nil, crossoverBottle: nil, tool: "kill")

        // Detach symlinks under drive_c/Port86Apps (and Program Files*) by unlinking ONLY the symlink entry itself.
        let driveC = resolvedTarget.appendingPathComponent("drive_c", isDirectory: true)
        for sub in ["Port86Apps", "Program Files", "Program Files (x86)"] {
            let parentDir = driveC.appendingPathComponent(sub, isDirectory: true)
            if let children = try? fm.contentsOfDirectory(at: parentDir, includingPropertiesForKeys: [.isSymbolicLinkKey], options: []) {
                for child in children {
                    if let rv = try? child.resourceValues(forKeys: [.isSymbolicLinkKey]), rv.isSymbolicLink == true {
                        _ = Darwin.unlink(child.path)
                    }
                }
            }
        }

        do {
            try fm.trashItem(at: resolvedTarget, resultingItemURL: nil)
            await refreshPrefixes()
            return true
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    func runInstallerApp(
        installerURL: URL,
        mode: LaunchTargetMode,
        selectedBottle: String,
        wineRoot: String,
        prefixPath: String,
        backend: GraphicsBackend,
        autoInit: Bool,
        cjkFonts: Bool,
        dpi: Int,
        preset: String,
        locale: String
    ) async -> InstallAppResponse? {
        guard !cliScriptPath.isEmpty else {
            lastError = "gptk-x86 CLI script not found."
            return nil
        }

        isInstallingApp = true
        installerCancelledByUser = false
        lastError = nil
        detectedMissingVerbs = []
        detectedLocaleEmulatorHint = false
        let operationID = operations.start(
            kind: .appInstall,
            title: "运行安装程序",
            phase: "准备安装",
            detail: installerURL.lastPathComponent,
            cancellable: true
        )
        installerOperationID = operationID

        var args = ["prefix", "install-app", "--installer", installerURL.path, "--backend", backend.rawValue]
        switch mode {
        case .crossoverBottle:
            args += ["--crossover", selectedBottle]
        case .customWine:
            args += ["--prefix", prefixPath, "--wine", wineRoot.isEmpty ? "auto" : wineRoot]
            if autoInit { args.append("--auto-init") }
            if cjkFonts { args.append("--cjk-fonts") }
            args += ["--dpi", "\(dpi)", "--preset", preset]
        }
        if !locale.isEmpty {
            args += ["--locale", locale]
        }

        liveLog = "$ gptk-x86 " + args.joined(separator: " ") + "\n"
        let script = cliScriptPath
        let env = buildCLIEnvironment()

        let result: CLIResult = await withCheckedContinuation { continuation in
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            proc.arguments = [script] + args
            proc.environment = env
            proc.standardInput = FileHandle.nullDevice

            let outPipe = Pipe()
            let errPipe = Pipe()
            proc.standardOutput = outPipe
            proc.standardError = errPipe

            let capture = StreamCaptureState()

            outPipe.fileHandleForReading.readabilityHandler = { [weak self] h in
                let d = h.availableData
                if d.isEmpty { h.readabilityHandler = nil; return }
                capture.appendOut(d)
                if let t = String(data: d, encoding: .utf8) {
                    DispatchQueue.main.async { self?.appendLiveLog(t) }
                }
            }
            errPipe.fileHandleForReading.readabilityHandler = { [weak self] h in
                let d = h.availableData
                if d.isEmpty { h.readabilityHandler = nil; return }
                capture.appendErr(d)
                if let t = String(data: d, encoding: .utf8) {
                    DispatchQueue.main.async { self?.appendLiveLog(t) }
                }
            }

            proc.terminationHandler = { [weak self] terminated in
                outPipe.fileHandleForReading.readabilityHandler = nil
                errPipe.fileHandleForReading.readabilityHandler = nil
                let remOut = outPipe.fileHandleForReading.readDataToEndOfFile()
                let remErr = errPipe.fileHandleForReading.readDataToEndOfFile()
                let done = capture.finish(remOut: remOut, remErr: remErr)

                DispatchQueue.main.async {
                    if self?.installerProcess === terminated {
                        self?.installerProcess = nil
                    }
                    if let t = String(data: remOut, encoding: .utf8), !t.isEmpty { self?.appendLiveLog(t) }
                    if let t = String(data: remErr, encoding: .utf8), !t.isEmpty { self?.appendLiveLog(t) }
                    if done.shouldResume {
                        continuation.resume(returning: CLIResult(exitCode: terminated.terminationStatus, stdout: done.outStr, stderr: done.errStr))
                    }
                }
            }

            do {
                try proc.run()
                self.installerProcess = proc
            } catch {
                outPipe.fileHandleForReading.readabilityHandler = nil
                errPipe.fileHandleForReading.readabilityHandler = nil
                if capture.claimResume() {
                    continuation.resume(returning: CLIResult(exitCode: 1, stdout: "", stderr: error.localizedDescription))
                }
            }
        }

        await refreshPrefixes()
        let wasCancelled = installerCancelledByUser
        installerCancelledByUser = false
        installerProcess = nil
        isInstallingApp = false

        let marker = "PORT86_INSTALL_RESULT_JSON:"
        for line in result.stdout.components(separatedBy: .newlines).reversed() {
            if let range = line.range(of: marker) {
                let jsonStr = String(line[range.upperBound...])
                if let data = jsonStr.data(using: .utf8),
                   let parsed = try? JSONDecoder().decode(InstallAppResponse.self, from: data) {
                    if parsed.ok {
                        operations.complete(id: operationID)
                    } else {
                        operations.fail(
                            id: operationID,
                            error: "安装程序返回失败状态。"
                        )
                    }
                    installerOperationID = nil
                    return parsed
                }
            }
        }
        if result.exitCode != 0 && !wasCancelled {
            lastError = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            operations.fail(
                id: operationID,
                error: lastError ?? "安装程序退出失败。"
            )
            installerOperationID = nil
            return InstallAppResponse(
                ok: false,
                installerExitCode: Int(result.exitCode),
                root: mode == .customWine ? prefixPath : "",
                newLnkCount: 0,
                isFallback: false,
                discoveredApps: []
            )
        }
        if wasCancelled {
            operations.cancel(id: operationID)
        } else {
            operations.complete(id: operationID)
        }
        installerOperationID = nil
        return nil
    }

    func cancelActiveInstaller(killPrefix: Bool, prefixPath: String? = nil, wineRoot: String? = nil, crossoverBottle: String? = nil) async {
        installerCancelledByUser = true
        if let proc = installerProcess, proc.isRunning {
            proc.terminate()
        }
        installerProcess = nil
        isInstallingApp = false
        if let installerOperationID {
            operations.appendLog(
                id: installerOperationID,
                text: "[Port86] Installer cancelled by user."
            )
            operations.cancel(id: installerOperationID)
            self.installerOperationID = nil
        }
        appendLiveLog(killPrefix
            ? "\n[Port86] Force stopping installer and wineserver...\n"
            : "\n[Port86] Stopped waiting on installer process.\n"
        )
        if killPrefix {
            await launchPrefixTool(prefixPath: prefixPath, wineRoot: wineRoot, crossoverBottle: crossoverBottle, tool: "kill")
        }
    }

    func finishActiveInstaller() {
        installerCancelledByUser = false
        if let proc = installerProcess, proc.isRunning {
            proc.terminate()
        }
        installerProcess = nil
        isInstallingApp = false
        if let installerOperationID {
            operations.update(
                id: installerOperationID,
                phase: "安装程序结束",
                progress: 1
            )
            operations.complete(id: installerOperationID)
            self.installerOperationID = nil
        }
    }

    func killStuckRedistributables(prefixPath: String?, wineRoot: String?, crossoverBottle: String?) async -> Bool {
        var args = ["prefix", "kill-redist", "--json"]
        if let crossoverBottle, !crossoverBottle.isEmpty {
            args += ["--crossover", crossoverBottle]
        } else if let prefixPath, !prefixPath.isEmpty {
            args += ["--prefix", prefixPath]
            if let wineRoot, !wineRoot.isEmpty {
                args += ["--wine", wineRoot]
            }
        } else {
            return false
        }
        appendLiveLog("\n$ gptk-x86 " + args.joined(separator: " ") + "\n")
        let res = await runCLI(arguments: args)
        if !res.stdout.isEmpty { appendLiveLog(res.stdout + "\n") }
        if !res.stderr.isEmpty { appendLiveLog(res.stderr + "\n") }
        return res.exitCode == 0
    }

    func scanInstallNow(prefixPath: String?, crossoverBottle: String?) async -> InstallAppResponse? {
        var args = ["prefix", "scan-install", "--json"]
        if let crossoverBottle, !crossoverBottle.isEmpty {
            args += ["--crossover", crossoverBottle]
        } else if let prefixPath, !prefixPath.isEmpty {
            args += ["--prefix", prefixPath]
        } else {
            return nil
        }
        appendLiveLog("\n$ gptk-x86 " + args.joined(separator: " ") + "\n")
        let res = await runCLI(arguments: args)
        guard res.exitCode == 0,
              let data = res.stdout.data(using: .utf8),
              let parsed = try? JSONDecoder().decode(InstallAppResponse.self, from: data) else {
            if !res.stderr.isEmpty {
                lastError = res.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return nil
        }
        return parsed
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

    private func sha256Hex(of fileURL: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: 1_048_576) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private func downloadArchiveWithFallback(
        url: URL,
        to destURL: URL,
        expectedHint: Int64,
        preferredProxy: (url: String, host: String, port: Int)?,
        progressBase: Double,
        progressSpan: Double,
        label: String,
        operationID: UUID
    ) async throws {
        let progressHandler: @Sendable (Int64, Int64) -> Void = { [weak self] written, total in
            DispatchQueue.main.async {
                guard let self else { return }
                self.downloadedBytes = written
                self.expectedBytes = total
                let localFraction = total > 0 ? min(1.0, max(0.0, Double(written) / Double(total))) : 0.0
                let combined = min(1.0, max(0.0, progressBase + localFraction * progressSpan))
                self.downloadProgress = combined
                let pct = Int(combined * 100.0)
                let wStr = formatByteCount(UInt64(max(0, written)))
                let tStr = total > 0 ? formatByteCount(UInt64(total)) : "?"
                self.downloadStatusText = "\(label) · \(pct)% · \(wStr) / \(tStr)"
                self.operations.update(
                    id: operationID,
                    phase: "下载",
                    detail: self.downloadStatusText,
                    progress: combined
                )
            }
        }
        do {
            try await downloadFileWithProgress(
                url: url,
                to: destURL,
                expectedHint: expectedHint,
                proxy: preferredProxy.map { ($0.host, $0.port) },
                onProgress: progressHandler
            )
        } catch {
            if preferredProxy != nil {
                downloadStatusText = "\(label) · 代理失败，尝试直连…"
                try await downloadFileWithProgress(
                    url: url,
                    to: destURL,
                    expectedHint: expectedHint,
                    proxy: nil,
                    onProgress: progressHandler
                )
            } else {
                throw error
            }
        }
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
    func prepareDefaultContainer() async -> PrefixSummary? {
        await createPrefix(
            name: "DefaultApps",
            wineRoot: preferredWineRoot,
            cjkFonts: true,
            dpi: 96,
            preset: "app",
            noWinetricks: false
        )
    }

    private func downloadFileWithProgress(
        url: URL,
        to destURL: URL,
        expectedHint: Int64,
        proxy: (host: String, port: Int)?,
        onProgress: (@Sendable (Int64, Int64) -> Void)? = nil
    ) async throws {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 30
        cfg.timeoutIntervalForResource = 1200
        if let proxy {
            cfg.connectionProxyDictionary = [
                "HTTPEnable": 1,
                "HTTPProxy": proxy.host,
                "HTTPPort": proxy.port,
                "HTTPSEnable": 1,
                "HTTPSProxy": proxy.host,
                "HTTPSPort": proxy.port,
            ]
        }

        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            let progressCallback: @Sendable (Int64, Int64) -> Void = onProgress ?? { [weak self] written, total in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.downloadedBytes = written
                    self.expectedBytes = total
                    self.downloadProgress = total > 0 ? min(1.0, max(0.0, Double(written) / Double(total))) : 0.0
                    let pct = Int(self.downloadProgress * 100.0)
                    let wStr = formatByteCount(UInt64(max(0, written)))
                    let tStr = total > 0 ? formatByteCount(UInt64(total)) : "?"
                    self.downloadStatusText = "\(pct)% · \(wStr) / \(tStr)"
                    if let activeDownloadOperationID = self.activeDownloadOperationID {
                        self.operations.update(
                            id: activeDownloadOperationID,
                            phase: "下载",
                            detail: self.downloadStatusText,
                            progress: self.downloadProgress
                        )
                    }
                }
            }
            let delegate = EngineDownloadDelegate(
                destinationURL: destURL,
                expectedTotalHint: expectedHint,
                onProgress: progressCallback,
                continuation: cont
            )
            let session = URLSession(configuration: cfg, delegate: delegate, delegateQueue: nil)
            let task = session.downloadTask(with: url)
            self.activeDownloadTask = task
            self.activeDownloadSession = session
            task.resume()
            session.finishTasksAndInvalidate()
        }
        activeDownloadTask = nil
        activeDownloadSession = nil
    }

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

    private func stripQuarantineAttribute(at url: URL) async {
        _ = await runExecutableDirect(path: "/usr/bin/xattr", arguments: ["-dr", "com.apple.quarantine", url.path])
    }

    private func containsValidWineBinary(in root: URL) -> Bool {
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

    func optionArguments(from opts: BottleOptions, includeClearDirs: Bool) -> [String] {
        var args: [String] = []
        args.append(opts.hud ? "--hud" : "--no-hud")
        args.append(opts.extendedHud ? "--extended-hud" : "--no-extended-hud")
        args.append(opts.metalfx ? "--metalfx" : "--no-metalfx")
        if opts.metalfxSpatial {
            let clamped = max(1.0, min(4.0, opts.metalfxSpatialFactor))
            args.append("--metalfx-spatial=\(String(format: "%.2f", clamped))")
        } else {
            args.append("--no-metalfx-spatial")
        }
        args.append(opts.msync ? "--msync" : "--no-msync")
        args.append(opts.esync ? "--esync" : "--no-esync")
        args.append(opts.dxrEnabled ? "--dxr" : "--no-dxr")
        args.append(opts.gpuErrors ? "--gpu-errors" : "--no-gpu-errors")
        args.append(opts.debugMetal ? "--debug-metal" : "--no-debug-metal")
        if includeClearDirs {
            args.append(opts.nativeVcruntime ? "--native-vcruntime" : "--no-native-vcruntime")
        }

        let cdir = opts.cacheDir.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cdir.isEmpty {
            args += ["--cache-dir", cdir]
        } else if includeClearDirs {
            args.append("--clear-cache-dir")
        }

        let ldir = opts.logDir.trimmingCharacters(in: .whitespacesAndNewlines)
        if !ldir.isEmpty {
            args += ["--log-dir", ldir]
        } else if includeClearDirs {
            args.append("--clear-log-dir")
        }
        return args
    }

    func applyPatch(bottleName: String, options: BottleOptions) async {
        lastError = nil
        var args = ["install", "--crossover", bottleName]
        args.append(contentsOf: optionArguments(from: options, includeClearDirs: true))
        appendConsole("$ gptk-x86 " + args.joined(separator: " "))
        let res = await runCLIStreaming(
            arguments: args,
            operation: OperationRequest(
                kind: .graphicsLayer,
                title: "部署 D3DMetal-x86",
                cancellable: true
            )
        )
        if res.exitCode != 0 {
            lastError = res.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        await refreshBottles()
    }

    func restoreBottle(bottleName: String) async {
        lastError = nil
        let args = ["uninstall", "--crossover", bottleName]
        appendConsole("$ gptk-x86 " + args.joined(separator: " "))
        let res = await runCLIStreaming(
            arguments: args,
            operation: OperationRequest(
                kind: .graphicsLayer,
                title: "恢复 CrossOver 容器",
                cancellable: false
            )
        )
        if res.exitCode != 0 {
            lastError = res.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        await refreshBottles()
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

    private func splitShellArgs(_ raw: String) -> [String] {
        var out: [String] = []
        var cur = ""
        var inQuote: Character? = nil
        var idx = raw.startIndex
        while idx < raw.endIndex {
            let ch = raw[idx]
            let nextIdx = raw.index(after: idx)
            let nextChar: Character? = nextIdx < raw.endIndex ? raw[nextIdx] : nil
            if ch == "\\" {
                if let q = inQuote, nextChar == q {
                    cur.append(q)
                    idx = raw.index(after: nextIdx)
                    continue
                }
                if inQuote == nil, (nextChar == "\"" || nextChar == "'") {
                    cur.append(nextChar!)
                    idx = raw.index(after: nextIdx)
                    continue
                }
                cur.append(ch)
                idx = nextIdx
                continue
            }
            if let q = inQuote {
                if ch == q {
                    inQuote = nil
                } else {
                    cur.append(ch)
                }
            } else if ch == "\"" || ch == "'" {
                inQuote = ch
            } else if ch.isWhitespace {
                if !cur.isEmpty {
                    out.append(cur)
                    cur.removeAll()
                }
            } else {
                cur.append(ch)
            }
            idx = nextIdx
        }
        if !cur.isEmpty { out.append(cur) }
        return out
    }

    func buildRunArguments(item: LibraryItem, dryRun: Bool) -> [String]? {
        let exe = item.exePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !exe.isEmpty else {
            lastError = "Executable path is empty."
            return nil
        }

        var args = ["run"]
        switch item.runnerMode {
        case .crossoverBottle:
            guard !item.selectedBottle.isEmpty else {
                lastError = "No CrossOver bottle selected."
                return nil
            }
            args += ["--crossover", item.selectedBottle]
        case .customWine:
            guard !item.winePrefix.isEmpty else {
                lastError = "Target Wine prefix is required."
                return nil
            }
            guard FileManager.default.fileExists(atPath: item.winePrefix) else {
                lastError = "目标 Wine 容器目录不存在：\(item.winePrefix)"
                return nil
            }
            if !item.wineRoot.isEmpty && item.wineRoot != "auto" && !FileManager.default.fileExists(atPath: item.wineRoot) {
                lastError = "指定的 Wine 引擎目录不存在：\(item.wineRoot)"
                return nil
            }
            args += ["--wine", item.wineRoot.isEmpty ? "auto" : item.wineRoot, "--prefix", item.winePrefix]
        }

        let backendResolution = backendResolution(for: item)
        if let warning = backendResolution.warning {
            lastError = warning
            return nil
        }
        let effectiveBackend = GraphicsBackend(rawValue: backendResolution.effective.rawValue) ?? .d3dmetal

        args += ["--backend", effectiveBackend.rawValue]
        let cwd = item.workingDir.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cwd.isEmpty {
            args += ["--cwd", cwd]
        }
        let loc = item.locale.trimmingCharacters(in: .whitespacesAndNewlines)
        if !loc.isEmpty {
            args += ["--locale", loc]
        }
        for key in item.dllOverrides.keys.sorted() {
            if let mode = item.dllOverrides[key], !key.isEmpty {
                args += ["--dll-override", "\(key)=\(mode)"]
            }
        }
        if item.virtualDesktopEnabled {
            let res = item.virtualDesktopResolution.trimmingCharacters(in: .whitespacesAndNewlines)
            if !res.isEmpty {
                args += ["--virtual-desktop", res]
            }
        }
        var mergedEnv = item.customEnv
        if effectiveBackend == .dxvk {
            if mergedEnv["MVK_CONFIG_USE_METAL_ARGUMENT_BUFFERS"] == nil {
                mergedEnv["MVK_CONFIG_USE_METAL_ARGUMENT_BUFFERS"] = item.dxvkDisableMetalArgBuffers ? "0" : "1"
            }
            let hud = item.dxvkHud.trimmingCharacters(in: .whitespacesAndNewlines)
            if !hud.isEmpty && mergedEnv["DXVK_HUD"] == nil {
                mergedEnv["DXVK_HUD"] = hud
            }
            if item.dxvkFrameRate > 0 && mergedEnv["DXVK_FRAME_RATE"] == nil {
                mergedEnv["DXVK_FRAME_RATE"] = "\(item.dxvkFrameRate)"
            }
        } else if effectiveBackend == .dxmt {
            if item.dxmtHud && mergedEnv["DXMT_HUD"] == nil {
                mergedEnv["DXMT_HUD"] = "1"
            }
        }
        for key in mergedEnv.keys.sorted() {
            if let val = mergedEnv[key], !key.isEmpty {
                args += ["--env", "\(key)=\(val)"]
            }
        }

        if dryRun { args.append("--dry-run") }
        var effectiveOpts = item.options
        if effectiveBackend == .dxmt && item.dxmtHud {
            effectiveOpts.hud = true
        }
        if item.noCache { effectiveOpts.cacheDir = "" }
        args.append(contentsOf: optionArguments(from: effectiveOpts, includeClearDirs: false))
        if item.noCache { args.append("--no-cache") }
        if item.profile { args.append("--profile") }
        args.append("--")
        args.append(exe)
        args.append(contentsOf: splitShellArgs(item.arguments))
        return args
    }

    func launchLibraryItem(_ item: LibraryItem, store: LibraryStore) {
        guard !isItemRunning(item.id) else { return }
        guard !cliScriptPath.isEmpty else {
            lastError = "gptk-x86 CLI script not found."
            return
        }
        guard let args = buildRunArguments(item: item, dryRun: false) else { return }

        lastError = nil
        detectedMissingVerbs = []
        detectedLocaleEmulatorHint = false

        let itemID = item.id
        let preCmd = item.preLaunchCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        let header = "$ gptk-x86 " + args.joined(separator: " ") + "\n"
        appSessions[itemID] = AppRunSession(
            id: itemID,
            title: item.title,
            isRunning: true,
            startedAt: Date(),
            endedAt: nil,
            exitCode: nil,
            log: header
        )
        sessionOrder.removeAll { $0 == itemID }
        sessionOrder.insert(itemID, at: 0)
        activeLogFilterID = itemID
        appendLiveLog("\n=== [\(item.title)] ===\n\(header)")
        lastLaunchedItem = item
        store.markLaunched(id: itemID)

        if preCmd.isEmpty {
            spawnWineProcess(itemID: itemID, args: args)
        } else {
            appendSessionLog(itemID: itemID, text: "[pre-launch] \(preCmd)\n")
            let cliEnv = buildCLIEnvironment()
            Task { @MainActor in
                let preRes = await runPreLaunchCommand(preCmd, env: cliEnv, itemID: itemID)
                if preRes.exitCode != 0 {
                    self.appendSessionLog(itemID: itemID, text: "\n[pre-launch exited with code \(preRes.exitCode)]\n")
                    if var s = self.appSessions[itemID] {
                        s.isRunning = false
                        s.endedAt = Date()
                        s.exitCode = preRes.exitCode
                        self.appSessions[itemID] = s
                    }
                    self.lastError = "Pre-launch command failed (exit \(preRes.exitCode))."
                    return
                }
                guard self.appSessions[itemID]?.isRunning == true else { return }
                self.spawnWineProcess(itemID: itemID, args: args)
            }
        }
    }

    private func runPreLaunchCommand(_ command: String, env: [String: String], itemID: UUID) async -> CLIResult {
        await withCheckedContinuation { cont in
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/bin/zsh")
            proc.arguments = ["-lc", command]
            proc.environment = env
            proc.standardInput = FileHandle.nullDevice

            let outPipe = Pipe()
            let errPipe = Pipe()
            proc.standardOutput = outPipe
            proc.standardError = errPipe

            let state = StreamCaptureState()
            outPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
                let data = handle.availableData
                if data.isEmpty { handle.readabilityHandler = nil; return }
                state.appendOut(data)
                if let text = String(data: data, encoding: .utf8) {
                    DispatchQueue.main.async { self?.appendSessionLog(itemID: itemID, text: text) }
                }
            }
            errPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
                let data = handle.availableData
                if data.isEmpty { handle.readabilityHandler = nil; return }
                state.appendErr(data)
                if let text = String(data: data, encoding: .utf8) {
                    DispatchQueue.main.async { self?.appendSessionLog(itemID: itemID, text: text) }
                }
            }
            proc.terminationHandler = { terminated in
                outPipe.fileHandleForReading.readabilityHandler = nil
                errPipe.fileHandleForReading.readabilityHandler = nil
                let remOut = outPipe.fileHandleForReading.readDataToEndOfFile()
                let remErr = errPipe.fileHandleForReading.readDataToEndOfFile()
                let res = state.finish(remOut: remOut, remErr: remErr)
                if res.shouldResume {
                    cont.resume(returning: CLIResult(exitCode: terminated.terminationStatus, stdout: res.outStr, stderr: res.errStr))
                }
            }
            do {
                try proc.run()
                self.sessionProcesses[itemID] = proc
            } catch {
                if state.claimResume() {
                    cont.resume(returning: CLIResult(exitCode: 127, stdout: "", stderr: error.localizedDescription))
                }
            }
        }
    }

    private func spawnWineProcess(itemID: UUID, args: [String]) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        proc.arguments = [cliScriptPath] + args
        proc.environment = buildCLIEnvironment()
        proc.standardInput = FileHandle.nullDevice

        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        outPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil; return }
            if let text = String(data: data, encoding: .utf8) {
                DispatchQueue.main.async { self?.appendSessionLog(itemID: itemID, text: text) }
            }
        }
        errPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil; return }
            if let text = String(data: data, encoding: .utf8) {
                DispatchQueue.main.async { self?.appendSessionLog(itemID: itemID, text: text) }
            }
        }

        proc.terminationHandler = { [weak self] terminated in
            outPipe.fileHandleForReading.readabilityHandler = nil
            errPipe.fileHandleForReading.readabilityHandler = nil
            DispatchQueue.main.async {
                guard let self else { return }
                self.flushSessionLogDecoder(itemID: itemID)
                self.appendSessionLog(itemID: itemID, text: "\n[process exited with code \(terminated.terminationStatus)]\n")
                if var session = self.appSessions[itemID] {
                    session.isRunning = false
                    session.endedAt = Date()
                    session.exitCode = terminated.terminationStatus
                    self.appSessions[itemID] = session
                }
                self.sessionProcesses.removeValue(forKey: itemID)
            }
        }

        do {
            try proc.run()
            sessionProcesses[itemID] = proc
        } catch {
            outPipe.fileHandleForReading.readabilityHandler = nil
            errPipe.fileHandleForReading.readabilityHandler = nil
            if var session = appSessions[itemID] {
                session.isRunning = false
                session.endedAt = Date()
                session.exitCode = 127
                appSessions[itemID] = session
            }
            sessionProcesses.removeValue(forKey: itemID)
            lastError = error.localizedDescription
            appendSessionLog(itemID: itemID, text: "Launch error: \(error.localizedDescription)\n")
        }
    }

    func forceStopLibraryItem(_ item: LibraryItem?, killWineserver: Bool = false) async {
        let targetID = item?.id
        if let targetID, let proc = sessionProcesses[targetID] {
            let pid = proc.processIdentifier
            if pid > 0 {
                _ = await runExecutableDirect(path: "/usr/bin/pkill", arguments: ["-TERM", "-P", "\(pid)"])
            }
            proc.terminate()
            if var session = appSessions[targetID] {
                session.isRunning = false
                session.endedAt = Date()
                appSessions[targetID] = session
            }
            sessionProcesses.removeValue(forKey: targetID)
        } else if item == nil {
            for (sid, proc) in sessionProcesses {
                let pid = proc.processIdentifier
                if pid > 0 {
                    _ = await runExecutableDirect(path: "/usr/bin/pkill", arguments: ["-TERM", "-P", "\(pid)"])
                }
                proc.terminate()
                if var session = appSessions[sid] {
                    session.isRunning = false
                    session.endedAt = Date()
                    appSessions[sid] = session
                }
            }
            sessionProcesses.removeAll()
        }

        if killWineserver, let item {
            switch item.runnerMode {
            case .crossoverBottle:
                await launchPrefixTool(prefixPath: nil, wineRoot: nil, crossoverBottle: item.selectedBottle, tool: "kill")
            case .customWine:
                await launchPrefixTool(prefixPath: item.winePrefix, wineRoot: item.wineRoot, crossoverBottle: nil, tool: "kill")
            }
        }
    }

    private func shellQuote(_ arg: String) -> String {
        if arg.isEmpty { return "''" }
        return "'" + arg.replacingOccurrences(of: "'", with: "'\"'\"'") + "'"
    }

    func exportAppShortcut(for item: LibraryItem, destinationAppURL: URL) async -> Result<URL, Error> {
        guard let args = buildRunArguments(item: item, dryRun: false) else {
            return .failure(NSError(domain: "Port86Export", code: 1, userInfo: [NSLocalizedDescriptionKey: lastError ?? "Invalid app configuration."]))
        }
        let fm = FileManager.default
        let targetURL = destinationAppURL.pathExtension.lowercased() == "app"
            ? destinationAppURL
            : destinationAppURL.appendingPathExtension("app")
        let contentsURL = targetURL.appendingPathComponent("Contents", isDirectory: true)
        let macOSURL = contentsURL.appendingPathComponent("MacOS", isDirectory: true)
        let resURL = contentsURL.appendingPathComponent("Resources", isDirectory: true)

        do {
            if fm.fileExists(atPath: targetURL.path) {
                try fm.removeItem(at: targetURL)
            }
            try fm.createDirectory(at: macOSURL, withIntermediateDirectories: true)
            try fm.createDirectory(at: resURL, withIntermediateDirectories: true)

            let shortID = String(item.id.uuidString.prefix(8)).lowercased()
            let cleanTitle = item.title
                .replacingOccurrences(of: "\0", with: "")
                .replacingOccurrences(of: "\r", with: " ")
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let bundleTitle = cleanTitle.isEmpty ? "Port86App" : cleanTitle
            let plist: [String: Any] = [
                "CFBundleDevelopmentRegion": "en",
                "CFBundleExecutable": "launcher",
                "CFBundleIconFile": "AppIcon",
                "CFBundleIdentifier": "com.tesget512.port86.shortcut.\(shortID)",
                "CFBundleInfoDictionaryVersion": "6.0",
                "CFBundleName": bundleTitle,
                "CFBundleDisplayName": bundleTitle,
                "CFBundlePackageType": "APPL",
                "CFBundleShortVersionString": "1.0",
                "CFBundleVersion": "1",
                "NSHighResolutionCapable": true,
            ]
            let plistData = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            try plistData.write(to: contentsURL.appendingPathComponent("Info.plist"))

            let bundledCLI = "/Applications/Port86.app/Contents/Resources/bin/gptk-x86"
            let bundledRuntime = "/Applications/Port86.app/Contents/Resources/runtime"
            let cliFallback = cliScriptPath
            let runtimeFallback = resolvedRuntimePath
            let preCmd = item.preLaunchCommand.trimmingCharacters(in: .whitespacesAndNewlines)
            let preLine = preCmd.isEmpty ? "" : "/bin/zsh -lc \(shellQuote(preCmd)) || exit $?\n"
            let argString = args.map(shellQuote).joined(separator: " ")

            let script = """
            #!/bin/zsh
            set -e
            export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin:${PATH:-}"
            CLI=""
            for cand in \(shellQuote(bundledCLI)) \(shellQuote(cliFallback)) "/usr/local/bin/gptk-x86" "/opt/homebrew/bin/gptk-x86"; do
              if [ -n "$cand" ] && [ -x "$cand" ]; then
                CLI="$cand"
                break
              fi
            done
            if [ -z "$CLI" ]; then
              /usr/bin/osascript -e 'display alert "Port86 快捷方式错误" message "未找到 gptk-x86 CLI。请确认 Port86.app 位于 /Applications/Port86.app。" as critical'
              exit 1
            fi
            for rt in \(shellQuote(bundledRuntime)) \(shellQuote(runtimeFallback)); do
              if [ -n "$rt" ] && [ -d "$rt/x86_64-windows" ]; then
                export GPTK_X86_RUNTIME_DIR="$rt"
                break
              fi
            done
            \(preLine)exec /usr/bin/python3 "$CLI" \(argString)
            """
            let launcherURL = macOSURL.appendingPathComponent("launcher")
            try script.write(to: launcherURL, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: launcherURL.path)

            let icnsDest = resURL.appendingPathComponent("AppIcon.icns")
            await generateIcnsIcon(fromPath: item.iconPath, to: icnsDest)
            if !fm.fileExists(atPath: icnsDest.path),
               let appIcon = Bundle.main.resourceURL?.appendingPathComponent("AppIcon.icns"),
               fm.fileExists(atPath: appIcon.path) {
                try? fm.copyItem(at: appIcon, to: icnsDest)
            }

            _ = await runExecutableDirect(path: "/usr/bin/codesign", arguments: ["--force", "--deep", "-s", "-", targetURL.path])
            return .success(targetURL)
        } catch {
            return .failure(error)
        }
    }

    private func generateIcnsIcon(fromPath rawPath: String, to icnsURL: URL) async {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let fm = FileManager.default
        guard !trimmed.isEmpty, fm.fileExists(atPath: trimmed) else { return }
        if trimmed.lowercased().hasSuffix(".icns") {
            try? fm.copyItem(atPath: trimmed, toPath: icnsURL.path)
            return
        }
        let tmpDir = fm.temporaryDirectory.appendingPathComponent("port86-iconset-\(UUID().uuidString)", isDirectory: true)
        let iconsetDir = tmpDir.appendingPathComponent("AppIcon.iconset", isDirectory: true)
        defer { try? fm.removeItem(at: tmpDir) }
        try? fm.createDirectory(at: iconsetDir, withIntermediateDirectories: true)

        let sizes: [(Int, String)] = [
            (16, "icon_16x16.png"),
            (32, "icon_16x16@2x.png"),
            (32, "icon_32x32.png"),
            (64, "icon_32x32@2x.png"),
            (128, "icon_128x128.png"),
            (256, "icon_128x128@2x.png"),
            (256, "icon_256x256.png"),
            (512, "icon_256x256@2x.png"),
            (512, "icon_512x512.png"),
        ]
        for (px, filename) in sizes {
            let out = iconsetDir.appendingPathComponent(filename)
            _ = await runExecutableDirect(
                path: "/usr/bin/sips",
                arguments: ["-s", "format", "png", "-z", "\(px)", "\(px)", trimmed, "--out", out.path]
            )
        }
        _ = await runExecutableDirect(
            path: "/usr/bin/iconutil",
            arguments: ["-c", "icns", iconsetDir.path, "-o", icnsURL.path]
        )
    }

    func revealItemDirectory(_ item: LibraryItem) {
        if let linked = item.linkedSourceFolder, FileManager.default.fileExists(atPath: linked) {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: linked)])
            return
        }
        if let host = resolveHostPath(forPath: item.exePath, item: item) {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: host)])
            return
        }
        if item.runnerMode == .customWine && !item.winePrefix.isEmpty {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.winePrefix)])
        } else if item.runnerMode == .crossoverBottle,
                  let bottle = bottlesResponse?.bottles.first(where: { $0.bottle == item.selectedBottle }) {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: bottle.bottlePath)])
        }
    }

    func containerDriveCURL(for item: LibraryItem) -> URL? {
        let rootPath: String
        switch item.runnerMode {
        case .customWine:
            rootPath = item.winePrefix
        case .crossoverBottle:
            rootPath = bottlesResponse?.bottles.first(where: { $0.bottle == item.selectedBottle })?.bottlePath ?? ""
        }
        guard !rootPath.isEmpty else { return nil }
        return URL(fileURLWithPath: rootPath).appendingPathComponent("drive_c", isDirectory: true)
    }

    private func relativePath(of childPath: String, inside parentPath: String) -> String? {
        let parent = parentPath.hasSuffix("/") && parentPath.count > 1 ? String(parentPath.dropLast()) : parentPath
        if childPath == parent {
            return ""
        }
        let prefix = parent == "/" ? "/" : parent + "/"
        if childPath.hasPrefix(prefix) {
            return String(childPath.dropFirst(prefix.count))
        }
        return nil
    }

    func hostPathToContainerPath(_ hostURL: URL, item: LibraryItem) -> String {
        guard let driveC = containerDriveCURL(for: item) else {
            return hostURL.path
        }
        let lexHost = hostURL.standardizedFileURL.path
        let resHost = hostURL.resolvingSymlinksInPath().path
        let lexDriveC = driveC.standardizedFileURL.path
        let resDriveC = driveC.resolvingSymlinksInPath().path

        if let rel = relativePath(of: lexHost, inside: lexDriveC) ?? relativePath(of: resHost, inside: resDriveC) {
            if rel.isEmpty {
                return "C:\\"
            }
            return "C:\\" + rel.replacingOccurrences(of: "/", with: "\\")
        }

        // Also check symlinked folders under drive_c/Port86Apps/<name>
        let port86Apps = driveC.appendingPathComponent("Port86Apps", isDirectory: true)
        if let entries = try? FileManager.default.contentsOfDirectory(
            at: port86Apps,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) {
            for entry in entries {
                let targetResolved = entry.resolvingSymlinksInPath().path
                if let rel = relativePath(of: resHost, inside: targetResolved) {
                    let baseWin = "C:\\Port86Apps\\\(entry.lastPathComponent)"
                    if rel.isEmpty {
                        return baseWin
                    }
                    return baseWin + "\\" + rel.replacingOccurrences(of: "/", with: "\\")
                }
            }
        }

        return hostURL.path
    }

    func initialDirectoryURL(for rawPath: String, item: LibraryItem) -> URL? {
        let fm = FileManager.default
        if let resolved = resolveHostPath(forPath: rawPath, item: item) {
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: resolved, isDirectory: &isDir) {
                let u = URL(fileURLWithPath: resolved)
                return isDir.boolValue ? u : u.deletingLastPathComponent()
            }
        }
        if let driveC = containerDriveCURL(for: item), fm.fileExists(atPath: driveC.path) {
            return driveC
        }
        return nil
    }

    func resolveHostPathStrict(forPath rawPath: String, item: LibraryItem) -> String? {
        let fm = FileManager.default
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if fm.fileExists(atPath: trimmed) {
            return trimmed
        }
        if trimmed.count >= 2 && trimmed[trimmed.index(after: trimmed.startIndex)] == ":" && trimmed.uppercased().hasPrefix("C") {
            let rootPath: String
            switch item.runnerMode {
            case .customWine:
                rootPath = item.winePrefix
            case .crossoverBottle:
                rootPath = bottlesResponse?.bottles.first(where: { $0.bottle == item.selectedBottle })?.bottlePath ?? ""
            }
            guard !rootPath.isEmpty else { return nil }
            let rel = String(trimmed.dropFirst(2))
                .replacingOccurrences(of: "\\", with: "/")
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let host = URL(fileURLWithPath: rootPath).appendingPathComponent("drive_c").appendingPathComponent(rel).path
            return fm.fileExists(atPath: host) ? host : nil
        }
        return nil
    }

    func itemHealthIssue(_ item: LibraryItem) -> LibraryItemIssue? {
        let fm = FileManager.default
        switch item.runnerMode {
        case .customWine:
            if item.winePrefix.isEmpty || !fm.fileExists(atPath: item.winePrefix) {
                return .missingPrefix
            }
        case .crossoverBottle:
            if let bottles = bottlesResponse?.bottles,
               !bottles.contains(where: { $0.bottle == item.selectedBottle }) {
                return .missingBottle
            }
        }
        if resolveHostPathStrict(forPath: item.exePath, item: item) == nil {
            return .missingExecutable
        }
        return nil
    }

    func resolveHostPath(forPath rawPath: String, item: LibraryItem) -> String? {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if FileManager.default.fileExists(atPath: trimmed) {
            return trimmed
        }
        if trimmed.count >= 2 && trimmed[trimmed.index(after: trimmed.startIndex)] == ":" && trimmed.uppercased().hasPrefix("C") {
            let rootPath: String
            switch item.runnerMode {
            case .customWine:
                rootPath = item.winePrefix
            case .crossoverBottle:
                rootPath = bottlesResponse?.bottles.first(where: { $0.bottle == item.selectedBottle })?.bottlePath ?? ""
            }
            if !rootPath.isEmpty {
                let rel = String(trimmed.dropFirst(2))
                    .replacingOccurrences(of: "\\", with: "/")
                    .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                let host = URL(fileURLWithPath: rootPath).appendingPathComponent("drive_c").appendingPathComponent(rel).path
                if FileManager.default.fileExists(atPath: host) {
                    return host
                }
                return URL(fileURLWithPath: host).deletingLastPathComponent().path
            }
        }
        return nil
    }

    func revealInFinder(path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }
}
