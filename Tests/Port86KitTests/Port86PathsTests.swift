import Foundation
import XCTest
@testable import Port86Kit

final class Port86PathsTests: XCTestCase {
    func testUsesExplicitDataDirectoryWhenPresent() {
        let support = URL(fileURLWithPath: "/tmp/Port86 E2E")
        let result = Port86Paths.supportDirectory(
            environment: ["PORT86_DATA_DIR": support.path],
            applicationSupport: URL(fileURLWithPath: "/Users/example/Library/Application Support")
        )
        XCTAssertEqual(
            result.standardizedFileURL.path,
            support.standardizedFileURL.path
        )
    }

    func testFallsBackToApplicationSupportPort86() {
        let appSupport = URL(fileURLWithPath: "/tmp/Application Support")
        let result = Port86Paths.supportDirectory(
            environment: [:],
            applicationSupport: appSupport
        )
        XCTAssertEqual(
            result.path,
            appSupport.appendingPathComponent("Port86").path
        )
    }

    func testBlankOverrideDoesNotChangeDefaultRoot() {
        let appSupport = URL(fileURLWithPath: "/tmp/Application Support")
        let result = Port86Paths.supportDirectory(
            environment: ["PORT86_DATA_DIR": "   "],
            applicationSupport: appSupport
        )
        XCTAssertEqual(
            result.path,
            appSupport.appendingPathComponent("Port86").path
        )
    }
}
