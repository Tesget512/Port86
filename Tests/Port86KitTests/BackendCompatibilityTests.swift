import Testing
@testable import Port86Kit

@Suite struct BackendCompatibilityTests {
    @Test func crossoverRejectsExternalPort86Layers() {
        let resolution = BackendCompatibility.resolve(
            containerKind: .crossover,
            requested: "dxvk",
            installedLayers: ["dxvk", "dxmt"]
        )
        #expect(resolution.effective == .wine)
        #expect(resolution.allowed == [.wine])
        #expect(resolution.warning != nil)
    }

    @Test func wineKeepsAvailableRequestedLayer() {
        let resolution = BackendCompatibility.resolve(
            containerKind: .wine,
            requested: "dxvk",
            installedLayers: ["dxvk"]
        )
        #expect(resolution.effective == .dxvk)
        #expect(resolution.warning == nil)
    }

    @Test func wineFallsBackWhenRequestedLayerIsMissing() {
        let resolution = BackendCompatibility.resolve(
            containerKind: .wine,
            requested: "dxmt",
            installedLayers: []
        )
        #expect(resolution.effective == .d3dmetal)
        #expect(resolution.warning != nil)
    }
}
