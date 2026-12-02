import Testing
@testable import Port86Kit

@Suite struct AppRouteTests {
    @Test func topLevelRoutesAreExactlyThree() {
        #expect(AppRoute.allCases == [.library, .containers, .settings])
    }

    @Test func settingsContainsFourFocusedSections() {
        #expect(
            SettingsSection.allCases
                == [.patches, .cache, .diagnostics, .engineLayers]
        )
    }
}
