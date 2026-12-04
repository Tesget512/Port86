import Testing
@testable import Port86Kit

@Suite struct OnboardingStateTests {
    @Test func loadingTakesPrecedence() {
        #expect(
            OnboardingState.derive(
                loading: true,
                engineCount: 0,
                containerCount: 0
            ) == .loading
        )
    }

    @Test func missingEngineRequiresEngineStep() {
        #expect(
            OnboardingState.derive(
                loading: false,
                engineCount: 0,
                containerCount: 0
            ) == .needsEngine
        )
    }

    @Test func missingContainerRequiresContainerStep() {
        #expect(
            OnboardingState.derive(
                loading: false,
                engineCount: 1,
                containerCount: 0
            ) == .needsContainer
        )
    }

    @Test func readyWhenCoreResourcesExist() {
        #expect(
            OnboardingState.derive(
                loading: false,
                engineCount: 1,
                containerCount: 1
            ) == .ready
        )
    }

    @Test func failureIsRecoverableAndVisible() {
        #expect(
            OnboardingState.derive(
                loading: false,
                engineCount: 0,
                containerCount: 0,
                failure: "gptk-x86 missing"
            ) == .failed("gptk-x86 missing")
        )
    }
}
