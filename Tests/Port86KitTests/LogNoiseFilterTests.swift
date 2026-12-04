import Testing
@testable import Port86Kit

@Suite struct LogNoiseFilterTests {
    @Test func suppressesMacOSTasksetCpusetWarning() {
        let line = "winetricks: warning: taskset/cpuset not available on your platform!"
        #expect(LogNoiseFilter.shouldSuppress(line: line))
    }

    @Test func suppressionIsCaseInsensitive() {
        let line = "Winetricks: WARNING: Taskset/Cpuset Not Available On Your Platform!"
        #expect(LogNoiseFilter.shouldSuppress(line: line))
    }

    @Test func preservesActionableWinetricksErrors() {
        let line = "winetricks: error: failed to download corefonts"
        #expect(!LogNoiseFilter.shouldSuppress(line: line))
    }
}
