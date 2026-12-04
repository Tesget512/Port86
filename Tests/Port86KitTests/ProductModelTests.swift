import Testing
@testable import Port86Kit

@Suite struct ProductModelTests {
    @Test func stableProductIdentifiersDoNotDependOnRandomUUID() {
        #expect(ProductID.steamClient == "steam:client")
        #expect(ProductID.steamGame("570") == "steam:570")
        #expect(ProductID.manual(path: "/tmp/Game/Game.exe") == "manual:/tmp/Game/Game.exe")
    }

    @Test func containerIdentifiersSeparateWineAndBottles() {
        #expect(ContainerID.wine("/tmp/Prefix").rawValue == "wine:/tmp/Prefix")
        #expect(ContainerID.crossover("Steam").rawValue == "crossover:Steam")
    }

    @Test func containerRecordRetainsKindAndReadiness() {
        let record = ContainerRecord(
            id: ContainerID.wine("/tmp/Prefix"),
            name: "DefaultApps",
            path: "/tmp/Prefix",
            kind: .wine,
            ready: true,
            backend: .d3dmetal
        )
        #expect(record.kind == .wine)
        #expect(record.ready)
        #expect(record.backend == .d3dmetal)
    }
}
