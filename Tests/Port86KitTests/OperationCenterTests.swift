import Foundation
import XCTest
@testable import Port86Kit

@MainActor
final class OperationCenterTests: XCTestCase {
    func testTracksProgressUntilCompletion() {
        let center = OperationCenter()
        let id = center.start(
            kind: .steamInstall,
            title: "Install Steam",
            cancellable: true
        )
        center.update(
            id: id,
            phase: "Downloading",
            detail: "SteamSetup.exe",
            progress: 0.4
        )
        XCTAssertEqual(center.active.count, 1)
        XCTAssertEqual(center.operations[0].progress, 0.4)
        center.complete(id: id)
        XCTAssertTrue(center.active.isEmpty)
        XCTAssertEqual(center.operations[0].status, .completed)
        XCTAssertEqual(center.operations[0].progress, 1.0)
    }

    func testRecordsFailureAndAllowsDismissal() {
        let center = OperationCenter()
        let id = center.start(kind: .containerInit, title: "Create Container")
        center.fail(id: id, error: "wineboot failed")
        XCTAssertEqual(
            center.operations[0].status,
            .failed("wineboot failed")
        )
        center.dismiss(id: id)
        XCTAssertTrue(center.operations.isEmpty)
    }

    func testCancellationStopsActiveOperation() {
        let center = OperationCenter()
        let id = center.start(
            kind: .graphicsLayer,
            title: "Install DXVK",
            cancellable: true
        )
        center.cancel(id: id)
        XCTAssertEqual(center.operations[0].status, .cancelled)
        XCTAssertFalse(center.operations[0].isCancellable)
    }
}
