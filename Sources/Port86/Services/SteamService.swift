import AppKit
import Foundation
import Port86Kit

// MARK: - Steam Domain Service

@MainActor
extension BackendService {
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

}
