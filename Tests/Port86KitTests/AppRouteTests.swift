import Testing
@testable import Port86Kit

@Suite struct AppRouteTests {
    @Test func topLevelRoutesAreExactlyThree() {
        #expect(AppRoute.allCases == [.library, .containers, .settings])
    }

    @Test func settingsContainsOnlyGlobalSections() {
        #expect(
            SettingsSection.allCases
                == [.engines, .layers, .cache, .diagnostics]
        )
    }

    @Test func containerSelectionSeparatesPrefixAndBottleNamespaces() {
        #expect(ContainerSelection.wine("/tmp/A").id == "wine:/tmp/A")
        #expect(ContainerSelection.crossover("A").id == "crossover:A")
        #expect(ContainerSelection.wine("A").id != ContainerSelection.crossover("A").id)
    }
}
