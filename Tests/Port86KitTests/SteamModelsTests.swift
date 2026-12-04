import Foundation
import Testing
@testable import Port86Kit

@Suite struct SteamModelsTests {
    @Test func decodesScanResponse() throws {
        let json = """
        {
          "ok": true,
          "apps": [{
            "appid": "100",
            "name": "Game A",
            "installdir": "GameA",
            "library_path": "/tmp/library",
            "install_path": "/tmp/library/steamapps/common/GameA",
            "state_flags": 4,
            "installed": true,
            "manifest_path": "/tmp/library/steamapps/appmanifest_100.acf"
          }],
          "libraries": [],
          "skipped": []
        }
        """.data(using: .utf8)!
        let response = try JSONDecoder().decode(SteamScanResponse.self, from: json)
        #expect(response.apps.map(\.appid) == ["100"])
        #expect(response.apps[0].name == "Game A")
    }

    @Test func steamCommandBuilderUsesManagedPrefixAndMode() {
        #expect(SteamCEFMode.allCases.first == .inProcessDisableGPU)

        let command = SteamCommand.scanGames(
            prefix: "/tmp/Port86/Prefixes/Steam"
        ).arguments
        #expect(
            command
                == ["steam", "scan-games", "--prefix", "/tmp/Port86/Prefixes/Steam", "--json"]
        )

        let launch = SteamCommand.launch(
            prefix: "/tmp/Port86/Prefixes/Steam",
            appid: "100",
            mode: .disableGPUCompositing,
            language: .simplifiedChinese,
            dryRun: true
        ).arguments
        #expect(launch.contains("--dry-run"))
        #expect(launch.contains("disable-gpu-compositing"))
        #expect(launch.contains("--language"))
        #expect(launch.contains("schinese"))

        let combined = SteamCommand.launch(
            prefix: "/tmp/Port86/Prefixes/Steam",
            appid: nil,
            mode: .inProcessDisableGPU,
            language: .english,
            dryRun: true
        ).arguments
        #expect(combined.contains("in-process-disable-gpu"))
    }
}
