import Foundation

public enum WineEngineFlavor: String, Codable, CaseIterable, Equatable, Sendable {
    case winecx
    case gcenx
    case custom
}

public struct CuratedWineEngineRelease: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let flavor: WineEngineFlavor
    public let name: String
    public let version: String
    public let tagName: String
    public let license: String
    public let archiveUrl: String
    public let archiveSha256: String
    public let archiveSize: UInt64
    public let frameworksUrl: String?
    public let frameworksSha256: String?
    public let frameworksSize: UInt64
    public let frameworksSubpath: String?
    public let frameworksStripComponents: Int
    public let recommended: Bool

    public init(
        id: String,
        flavor: WineEngineFlavor,
        name: String,
        version: String,
        tagName: String,
        license: String,
        archiveUrl: String,
        archiveSha256: String,
        archiveSize: UInt64,
        frameworksUrl: String?,
        frameworksSha256: String?,
        frameworksSize: UInt64,
        frameworksSubpath: String?,
        frameworksStripComponents: Int,
        recommended: Bool
    ) {
        self.id = id
        self.flavor = flavor
        self.name = name
        self.version = version
        self.tagName = tagName
        self.license = license
        self.archiveUrl = archiveUrl
        self.archiveSha256 = archiveSha256
        self.archiveSize = archiveSize
        self.frameworksUrl = frameworksUrl
        self.frameworksSha256 = frameworksSha256
        self.frameworksSize = frameworksSize
        self.frameworksSubpath = frameworksSubpath
        self.frameworksStripComponents = frameworksStripComponents
        self.recommended = recommended
    }

    public var totalDownloadSize: UInt64 {
        archiveSize + frameworksSize
    }
}

public enum WineEngineCatalog {
    public static let curatedWineCX: [CuratedWineEngineRelease] = [
        CuratedWineEngineRelease(
            id: "winecx-26.3-r35",
            flavor: .winecx,
            name: "WineCX 26.3 (CrossOver-FOSS)",
            version: "11.0-cx26.3-r35",
            tagName: "engine-wine-11.0-20261114T185735Z-fiber-mirror-switch",
            license: "LGPL-2.1+",
            archiveUrl: "https://github.com/gauthierpiarrette/highball-engine/releases/download/engine-wine-11.0-20261114T185735Z-fiber-mirror-switch/engine-wine-11.0-20261114T185735Z-fiber-mirror-switch.tar.gz",
            archiveSha256: "ee1609f037b77d9a1896f3444c7d939ce91f39c81ffa729fdf4d6bdddb34af89",
            archiveSize: 335_457_194,
            frameworksUrl: "https://github.com/Sikarugir-App/Template/releases/download/v1.0/Template-1.0.11.tar.xz",
            frameworksSha256: "9fa15479e7ff6abd99c1d07be285fb95f41fc6991586502427152b1f7d6ccb8a",
            frameworksSize: 84_533_420,
            frameworksSubpath: "Template-1.0.11.app/Contents/Frameworks",
            frameworksStripComponents: 3,
            recommended: true
        ),
    ]

    public static var recommendedWineCX: CuratedWineEngineRelease {
        curatedWineCX[0]
    }

    public static func classifyFlavor(
        explicit: String?,
        name: String,
        wineRoot: String,
        appPath: String?
    ) -> WineEngineFlavor {
        if let raw = explicit?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           let parsed = WineEngineFlavor(rawValue: raw) {
            return parsed
        }
        let haystack = [name, wineRoot, appPath ?? ""].joined(separator: " ").lowercased()
        if haystack.contains("winecx")
            || haystack.contains("crossover-foss")
            || haystack.contains("crossover26")
            || haystack.contains("ws12winecx")
            || haystack.contains("ws11winecx") {
            return .winecx
        }
        if haystack.contains("wine staging")
            || haystack.contains("wine devel")
            || haystack.contains("wine stable")
            || haystack.contains("gcenx")
            || haystack.contains("wine-staging")
            || haystack.contains("wine-devel") {
            return .gcenx
        }
        if let appPath, appPath.lowercased().hasSuffix(".app") {
            return .gcenx
        }
        return .custom
    }

    public static func selectPreferredWineRoot(
        engines: [(wineRoot: String, flavor: WineEngineFlavor, isDefault: Bool)],
        savedDefault: String?
    ) -> String? {
        if let saved = savedDefault?.trimmingCharacters(in: .whitespacesAndNewlines),
           !saved.isEmpty,
           let matched = engines.first(where: { $0.wineRoot == saved }) {
            return matched.wineRoot
        }
        if let explicitDefault = engines.first(where: { $0.isDefault }) {
            return explicitDefault.wineRoot
        }
        if let recommended = engines.first(where: { $0.flavor == .winecx }) {
            return recommended.wineRoot
        }
        return engines.first?.wineRoot
    }
}
