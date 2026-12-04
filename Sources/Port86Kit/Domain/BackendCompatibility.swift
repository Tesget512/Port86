public struct BackendResolution: Equatable, Sendable {
    public let requested: GraphicsBackendKind
    public let effective: GraphicsBackendKind
    public let allowed: [GraphicsBackendKind]
    public let warning: String?

    public init(
        requested: GraphicsBackendKind,
        effective: GraphicsBackendKind,
        allowed: [GraphicsBackendKind],
        warning: String?
    ) {
        self.requested = requested
        self.effective = effective
        self.allowed = allowed
        self.warning = warning
    }
}

public enum BackendCompatibility {
    public static func resolve(
        containerKind: ContainerRecord.Kind,
        requested rawRequested: String,
        installedLayers: Set<String>
    ) -> BackendResolution {
        let requested = GraphicsBackendKind(rawValue: rawRequested) ?? .d3dmetal

        if containerKind == .crossover {
            return BackendResolution(
                requested: requested,
                effective: .wine,
                allowed: [.wine],
                warning: requested == .wine
                    ? nil
                    : "CrossOver containers keep their bottle backend."
            )
        }

        var allowed: [GraphicsBackendKind] = [.d3dmetal, .wine]
        if installedLayers.contains(GraphicsBackendKind.dxvk.rawValue) {
            allowed.append(.dxvk)
        }
        if installedLayers.contains(GraphicsBackendKind.dxmt.rawValue) {
            allowed.append(.dxmt)
        }
        if allowed.contains(requested) {
            return BackendResolution(
                requested: requested,
                effective: requested,
                allowed: allowed,
                warning: nil
            )
        }
        return BackendResolution(
            requested: requested,
            effective: .d3dmetal,
            allowed: allowed,
            warning: "The selected translation layer is not installed for this Wine container."
        )
    }
}
