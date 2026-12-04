import Foundation
import Testing
@testable import Port86Kit

@Suite struct Port86PathsTests {
    @Test func usesExplicitDataDirectoryWhenPresent() {
        let support = URL(fileURLWithPath: "/tmp/Port86 E2E")
        let result = Port86Paths.supportDirectory(
            environment: ["PORT86_DATA_DIR": support.path],
            applicationSupport: URL(fileURLWithPath: "/Users/example/Library/Application Support")
        )
        #expect(result.standardizedFileURL.path == support.standardizedFileURL.path)
    }

    @Test func fallsBackToApplicationSupportPort86() {
        let appSupport = URL(fileURLWithPath: "/tmp/Application Support")
        let result = Port86Paths.supportDirectory(
            environment: [:],
            applicationSupport: appSupport
        )
        #expect(result.path == appSupport.appendingPathComponent("Port86").path)
    }

    @Test func blankOverrideDoesNotChangeDefaultRoot() {
        let appSupport = URL(fileURLWithPath: "/tmp/Application Support")
        let result = Port86Paths.supportDirectory(
            environment: ["PORT86_DATA_DIR": "   "],
            applicationSupport: appSupport
        )
        #expect(result.path == appSupport.appendingPathComponent("Port86").path)
    }
}
