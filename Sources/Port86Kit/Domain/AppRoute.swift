import Foundation

public enum AppRoute: String, CaseIterable, Identifiable, Sendable {
    case library
    case containers
    case settings

    public var id: String { rawValue }

    public var systemImage: String {
        switch self {
        case .library: "square.grid.2x2"
        case .containers: "shippingbox"
        case .settings: "gearshape"
        }
    }
}

public enum SettingsSection: String, CaseIterable, Identifiable, Sendable {
    case patches
    case cache
    case diagnostics
    case engineLayers

    public var id: String { rawValue }
}
