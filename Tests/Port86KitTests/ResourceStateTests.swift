import Testing
@testable import Port86Kit

@Suite struct ResourceStateTests {
    @Test func loadingHasNoStaleValueOrError() {
        let state = ResourceState<Int>.loading
        #expect(state.isLoading)
        #expect(state.value == nil)
        #expect(state.error == nil)
    }

    @Test func readyCarriesValue() {
        let state = ResourceState<Int>.ready(42)
        #expect(!state.isLoading)
        #expect(state.value == 42)
        #expect(state.error == nil)
    }

    @Test func failedCarriesRecoverableMessage() {
        let state = ResourceState<Int>.failed("network unavailable")
        #expect(!state.isLoading)
        #expect(state.value == nil)
        #expect(state.error == "network unavailable")
    }
}
