import XCTest
@testable import Port86Kit

final class WinetricksAndFontCatalogTests: XCTestCase {
    func testWinetricksCatalogCoversAllFiveCategoriesAndPresets() {
        for category in WinetricksCategory.allCases {
            XCTAssertFalse(WinetricksCatalog.items(in: category).isEmpty, "Category \(category.rawValue) should not be empty")
        }
        let presetIDs = Set(WinetricksCatalog.presets.map(\.id))
        XCTAssertTrue(presetIDs.isSuperset(of: ["standard", "game", "galgame", "app", "media"]))
        let installed = WinetricksCatalog.installedSet(from: [" VCRUN2022 ", "d3dcompiler_47", ""])
        XCTAssertTrue(installed.contains("vcrun2022"))
        XCTAssertTrue(installed.contains("d3dcompiler_47"))
        XCTAssertEqual(installed.count, 2)
    }

    func testFontCatalogDefinesFourScriptsAndValidatesMagicBytes() throws {
        let ids = FontCatalog.scriptPacks.map(\.id)
        XCTAssertEqual(ids, ["sc", "tc", "jp", "kr"])
        XCTAssertFalse(FontCatalog.scriptPacks.first(where: { $0.id == "kr" })?.bundledByDefault ?? true)

        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("port86-font-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let ttf = tmp.appendingPathComponent("good.ttf")
        try Data([0x00, 0x01, 0x00, 0x00] + Array(repeating: UInt8(0), count: 32)).write(to: ttf)
        XCTAssertTrue(FontCatalog.validateFontFile(at: ttf).isValid)

        let otf = tmp.appendingPathComponent("good.otf")
        try Data([0x4F, 0x54, 0x54, 0x4F] + Array(repeating: UInt8(0), count: 32)).write(to: otf)
        XCTAssertTrue(FontCatalog.validateFontFile(at: otf).isValid)

        let bad = tmp.appendingPathComponent("corrupt.ttf")
        try Data("not a real font".utf8).write(to: bad)
        XCTAssertFalse(FontCatalog.validateFontFile(at: bad).isValid)

        let wrongExt = tmp.appendingPathComponent("note.txt")
        try Data([0x00, 0x01, 0x00, 0x00] + Array(repeating: UInt8(0), count: 32)).write(to: wrongExt)
        XCTAssertFalse(FontCatalog.validateFontFile(at: wrongExt).isValid)
    }
}
