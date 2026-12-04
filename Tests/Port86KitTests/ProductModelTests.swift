import XCTest
@testable import Port86Kit

final class ProductModelTests: XCTestCase {
    func testStableProductIdentifiersDoNotDependOnRandomUUID() {
        XCTAssertEqual(ProductID.steamClient, "steam:client")
        XCTAssertEqual(ProductID.steamGame("570"), "steam:570")
        XCTAssertEqual(
            ProductID.manual(path: "/tmp/Game/Game.exe"),
            "manual:/tmp/Game/Game.exe"
        )
    }

    func testContainerIdentifiersSeparateWineAndBottles() {
        XCTAssertEqual(
            ContainerID.wine("/tmp/Prefix").rawValue,
            "wine:/tmp/Prefix"
        )
        XCTAssertEqual(
            ContainerID.crossover("Steam").rawValue,
            "crossover:Steam"
        )
    }

    func testContainerRecordRetainsKindAndReadiness() {
        let record = ContainerRecord(
            id: ContainerID.wine("/tmp/Prefix"),
            name: "DefaultApps",
            path: "/tmp/Prefix",
            kind: .wine,
            ready: true,
            backend: .d3dmetal
        )
        XCTAssertEqual(record.kind, .wine)
        XCTAssertTrue(record.ready)
        XCTAssertEqual(record.backend, .d3dmetal)
    }
}
