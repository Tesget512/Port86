import Port86Kit
import XCTest

final class WineEngineCatalogTests: XCTestCase {
    func testRecommendedWineCXEntryHasPinnedOpenSourceChecksums() {
        let entry = WineEngineCatalog.recommendedWineCX
        XCTAssertEqual(entry.flavor, .winecx)
        XCTAssertEqual(entry.license, "LGPL-2.1+")
        XCTAssertTrue(entry.recommended)
        XCTAssertEqual(entry.archiveSha256.count, 64)
        XCTAssertEqual(entry.frameworksSha256?.count, 64)
        XCTAssertFalse(entry.archiveUrl.contains("/Applications/CrossOver.app"))
        XCTAssertTrue(entry.archiveUrl.hasPrefix("https://github.com/"))
        XCTAssertGreaterThan(entry.totalDownloadSize, entry.archiveSize)
    }

    func testFlavorClassificationDistinguishesWineCXAndGcenx() {
        XCTAssertEqual(
            WineEngineCatalog.classifyFlavor(
                explicit: "winecx",
                name: "Any",
                wineRoot: "/tmp/any",
                appPath: nil
            ),
            .winecx
        )
        XCTAssertEqual(
            WineEngineCatalog.classifyFlavor(
                explicit: nil,
                name: "WineCX 26.3 (CrossOver-FOSS)",
                wineRoot: "/Users/me/Engines/winecx-26.3-r35/engine",
                appPath: nil
            ),
            .winecx
        )
        XCTAssertEqual(
            WineEngineCatalog.classifyFlavor(
                explicit: nil,
                name: "11.21 (Wine Devel)",
                wineRoot: "/Users/me/Engines/11.21/Wine Devel.app/Contents/Resources/wine",
                appPath: "/Users/me/Engines/11.21/Wine Devel.app"
            ),
            .gcenx
        )
        XCTAssertEqual(
            WineEngineCatalog.classifyFlavor(
                explicit: nil,
                name: "my-build",
                wineRoot: "/opt/custom-wine",
                appPath: nil
            ),
            .custom
        )
    }

    func testPreferredWineSelectionPrioritizesExplicitDefaultThenWineCX() {
        let engines: [(wineRoot: String, flavor: WineEngineFlavor, isDefault: Bool)] = [
            ("/Engines/11.21/wine", .gcenx, false),
            ("/Engines/winecx-26.3-r35/engine", .winecx, false),
        ]
        XCTAssertEqual(
            WineEngineCatalog.selectPreferredWineRoot(engines: engines, savedDefault: nil),
            "/Engines/winecx-26.3-r35/engine"
        )
        XCTAssertEqual(
            WineEngineCatalog.selectPreferredWineRoot(engines: engines, savedDefault: "/Engines/11.21/wine"),
            "/Engines/11.21/wine"
        )
        let explicitDefaultEngines: [(wineRoot: String, flavor: WineEngineFlavor, isDefault: Bool)] = [
            ("/Engines/11.21/wine", .gcenx, true),
            ("/Engines/winecx-26.3-r35/engine", .winecx, false),
        ]
        XCTAssertEqual(
            WineEngineCatalog.selectPreferredWineRoot(engines: explicitDefaultEngines, savedDefault: nil),
            "/Engines/11.21/wine"
        )
    }
}
