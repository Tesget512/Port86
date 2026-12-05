import Foundation

public struct FontScriptPack: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let zhTitle: String
    public let enTitle: String
    public let sampleText: String
    public let windowsFamilies: [String]
    public let bundledByDefault: Bool

    public init(
        id: String,
        zhTitle: String,
        enTitle: String,
        sampleText: String,
        windowsFamilies: [String],
        bundledByDefault: Bool
    ) {
        self.id = id
        self.zhTitle = zhTitle
        self.enTitle = enTitle
        self.sampleText = sampleText
        self.windowsFamilies = windowsFamilies
        self.bundledByDefault = bundledByDefault
    }
}

public enum FontValidationResult: Equatable, Sendable {
    case valid(format: String, sizeBytes: Int)
    case invalid(reason: String)

    public var isValid: Bool {
        if case .valid = self { return true }
        return false
    }
}

public enum FontCatalog {
    public static let supportedExtensions: Set<String> = ["ttf", "otf", "ttc"]

    public static let scriptPacks: [FontScriptPack] = [
        FontScriptPack(
            id: "sc",
            zhTitle: "简体中文 (SC)",
            enTitle: "Simplified Chinese (SC)",
            sampleText: "简体中文界面与游戏字幕渲染正常 0123456789",
            windowsFamilies: ["Microsoft YaHei", "SimSun", "SimHei", "KaiTi", "FangSong"],
            bundledByDefault: true
        ),
        FontScriptPack(
            id: "tc",
            zhTitle: "繁體中文 (TC)",
            enTitle: "Traditional Chinese (TC)",
            sampleText: "繁體中文介面與遊戲字幕渲染正常 0123456789",
            windowsFamilies: ["Microsoft JhengHei", "MingLiU", "PMingLiU"],
            bundledByDefault: true
        ),
        FontScriptPack(
            id: "jp",
            zhTitle: "日本語 (JP)",
            enTitle: "Japanese (JP)",
            sampleText: "日本語メニューとテキスト表示テスト 0123456789",
            windowsFamilies: ["Meiryo", "Yu Gothic", "MS Gothic", "MS Mincho"],
            bundledByDefault: true
        ),
        FontScriptPack(
            id: "kr",
            zhTitle: "한국어 (KR · 可选)",
            enTitle: "Korean (KR · Optional)",
            sampleText: "한국어 인터페이스 및 자막 표시 테스트 0123456789",
            windowsFamilies: ["Malgun Gothic", "Gulim", "Dotum", "Batang"],
            bundledByDefault: false
        ),
    ]

    public static func validateFontFile(at url: URL) -> FontValidationResult {
        let ext = url.pathExtension.lowercased()
        guard supportedExtensions.contains(ext) else {
            return .invalid(reason: "Unsupported extension .\(ext); expected .ttf, .otf, or .ttc")
        }
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return .invalid(reason: "Cannot open font file \(url.lastPathComponent)")
        }
        defer { try? handle.close() }
        let attrs = (try? FileManager.default.attributesOfItem(atPath: url.path)) ?? [:]
        let size = (attrs[.size] as? NSNumber)?.intValue ?? 0
        guard size >= 12 else {
            return .invalid(reason: "Font file \(url.lastPathComponent) is too small (\(size) bytes)")
        }
        let header = (try? handle.read(upToCount: 4)) ?? Data()
        let bytes = [UInt8](header)
        guard bytes.count == 4 else {
            return .invalid(reason: "Font file \(url.lastPathComponent) header is truncated")
        }
        if bytes == [0x00, 0x01, 0x00, 0x00] || bytes == [0x74, 0x72, 0x75, 0x65] {
            return .valid(format: "TrueType", sizeBytes: size)
        }
        if bytes == [0x4F, 0x54, 0x54, 0x4F] {
            return .valid(format: "OpenType", sizeBytes: size)
        }
        if bytes == [0x74, 0x74, 0x63, 0x66] {
            return .valid(format: "TrueType Collection", sizeBytes: size)
        }
        return .invalid(reason: "\(url.lastPathComponent) is not a valid TrueType/OpenType/TTC font binary")
    }
}
