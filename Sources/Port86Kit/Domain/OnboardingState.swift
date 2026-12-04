public enum OnboardingState: Equatable, Sendable {
    case loading
    case needsEngine
    case needsContainer
    case ready
    case failed(String)

    public static func derive(
        loading: Bool,
        engineCount: Int,
        containerCount: Int,
        failure: String? = nil
    ) -> OnboardingState {
        if let failure, !failure.isEmpty {
            return .failed(failure)
        }
        if loading {
            return .loading
        }
        if engineCount <= 0 {
            return .needsEngine
        }
        if containerCount <= 0 {
            return .needsContainer
        }
        return .ready
    }
}
