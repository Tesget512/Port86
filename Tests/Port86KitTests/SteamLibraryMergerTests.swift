import XCTest
@testable import Port86Kit

final class SteamLibraryMergerTests: XCTestCase {
    func testMergesNewGamesAndSkipsExistingAppID() {
        let existing = [
            LibraryMergeRecord(appID: "100", name: "Existing", executablePath: "/old")
        ]
        let incoming = [
            SteamGame(
                appid: "100", name: "Game A", installdir: "GameA",
                libraryPath: "/lib", installPath: "/lib/GameA",
                stateFlags: 4, installed: true,
                manifestPath: "/lib/appmanifest_100.acf"
            ),
            SteamGame(
                appid: "200", name: "Game B", installdir: "GameB",
                libraryPath: "/lib", installPath: "/lib/GameB",
                stateFlags: 4, installed: true,
                manifestPath: "/lib/appmanifest_200.acf"
            ),
        ]
        let result = SteamLibraryMerger.merge(existing: existing, incoming: incoming)
        XCTAssertEqual(result.map(\.appID), ["200"])
    }
}
