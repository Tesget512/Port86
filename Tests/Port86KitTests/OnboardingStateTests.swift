import XCTest
@testable import Port86Kit

final class OnboardingStateTests: XCTestCase {
    func testLoadingTakesPrecedence() {
        XCTAssertEqual(
            OnboardingState.derive(
                loading: true,
                engineCount: 0,
                containerCount: 0
            ),
            .loading
        )
    }

    func testMissingEngineRequiresEngineStep() {
        XCTAssertEqual(
            OnboardingState.derive(
                loading: false,
                engineCount: 0,
                containerCount: 0
            ),
            .needsEngine
        )
        XCTAssertEqual(
            OnboardingState.derive(
                loading: false,
                engineCount: 0,
                containerCount: 1
            ),
            .needsEngine
        )
    }

    func testMissingContainerRequiresContainerStep() {
        XCTAssertEqual(
            OnboardingState.derive(
                loading: false,
                engineCount: 1,
                containerCount: 0
            ),
            .needsContainer
        )
    }

    func testReadyWhenCoreResourcesExist() {
        XCTAssertEqual(
            OnboardingState.derive(
                loading: false,
                engineCount: 1,
                containerCount: 1
            ),
            .ready
        )
    }

    func testFailureIsRecoverableAndVisible() {
        XCTAssertEqual(
            OnboardingState.derive(
                loading: false,
                engineCount: 0,
                containerCount: 0,
                failure: "gptk-x86 missing"
            ),
            .failed("gptk-x86 missing")
        )
    }
}
