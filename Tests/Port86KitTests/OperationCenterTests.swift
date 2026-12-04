import Foundation
import Testing
@testable import Port86Kit

@Suite struct OperationCenterTests {
    @Test @MainActor func tracksProgressUntilCompletion() {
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
        #expect(center.active.count == 1)
        #expect(center.operations[0].progress == 0.4)
        center.complete(id: id)
        #expect(center.active.isEmpty)
        #expect(center.operations[0].status == .completed)
        #expect(center.operations[0].progress == 1.0)
    }

    @Test @MainActor func recordsFailureAndAllowsDismissal() {
        let center = OperationCenter()
        let id = center.start(kind: .containerInit, title: "Create Container")
        center.fail(id: id, error: "wineboot failed")
        #expect(center.operations[0].status == .failed("wineboot failed"))
        center.dismiss(id: id)
        #expect(center.operations.isEmpty)
    }

    @Test @MainActor func cancellationStopsActiveOperation() {
        let center = OperationCenter()
        let id = center.start(
            kind: .graphicsLayer,
            title: "Install DXVK",
            cancellable: true
        )
        center.cancel(id: id)
        #expect(center.operations[0].status == .cancelled)
        #expect(center.operations[0].isCancellable == false)
    }
}
