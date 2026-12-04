import XCTest
@testable import Port86Kit

final class ContainerPresentationTests: XCTestCase {
    func testLibraryDefaultsKeepDeveloperFeaturesOff() {
        XCTAssertFalse(LibraryItemDefaultOptions.standard.extendedHUD)
        XCTAssertFalse(LibraryItemDefaultOptions.standard.dxrRaytracing)
        XCTAssertFalse(LibraryItemDefaultOptions.standard.mtlDebugLayer)
        XCTAssertFalse(LibraryItemDefaultOptions.standard.amdGPUErrors)
        XCTAssertFalse(LibraryItemDefaultOptions.standard.profile)
    }

    func testOpenSourceCJKInventoryRequiresNotoModeAndBuiltinFiles() {
        let active = ContainerFontInventory(
            mode: "noto",
            smooth: "rgb",
            builtinFiles: ["LXGWNeoXiHeiPlus.ttf"],
            customFiles: ["Custom.ttf"]
        )
        XCTAssertTrue(active.usesOpenSourceCJK)
        XCTAssertEqual(active.builtinCount, 1)
        XCTAssertEqual(active.customCount, 1)

        let missingFiles = ContainerFontInventory(
            mode: "noto",
            smooth: "rgb",
            builtinFiles: [],
            customFiles: ["Custom.ttf"]
        )
        XCTAssertFalse(missingFiles.usesOpenSourceCJK)
    }

    func testResetFontInventoryReportsWindowsNativeMode() {
        let inventory = ContainerFontInventory(
            mode: "reset",
            smooth: "gray",
            builtinFiles: [],
            customFiles: []
        )
        XCTAssertTrue(inventory.usesWindowsNativeFonts)
    }

    func testHostExecutionModeDoesNotCallNativeExecutionRosetta() {
        XCTAssertEqual(HostExecutionMode(procTranslated: 0), .native)
        XCTAssertEqual(HostExecutionMode(procTranslated: 1), .translated)
    }
}
