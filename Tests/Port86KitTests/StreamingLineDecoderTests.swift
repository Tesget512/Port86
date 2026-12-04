import XCTest
@testable import Port86Kit

final class StreamingLineDecoderTests: XCTestCase {
    func testReassemblesProgressLineSplitAcrossChunks() {
        var decoder = StreamingLineDecoder()

        XCTAssertEqual(decoder.append("PORT86_PROGR"), [])
        XCTAssertEqual(
            decoder.append("ESS:1/6:container: init\nnext"),
            ["PORT86_PROGRESS:1/6:container: init"]
        )
        XCTAssertEqual(decoder.finish(), ["next"])
    }

    func testIgnoresEmptyLinesAndNormalizesCarriageReturns() {
        var decoder = StreamingLineDecoder()

        XCTAssertEqual(
            decoder.append("first\r\n\r\nsecond\n"),
            ["first", "second"]
        )
        XCTAssertEqual(decoder.finish(), [])
    }
}
