import Foundation
import Port86Kit

@MainActor
final class LibraryStore: ObservableObject {
    @Published var items: [LibraryItem] = []
    @Published var loadRecoveryWarning: String? = nil

    let supportDir: URL
    let libraryURL: URL
    let iconsDir: URL

    init() {
        self.supportDir = Port86Paths.supportDirectory()
        self.libraryURL = supportDir.appendingPathComponent("library.json")
        self.iconsDir = supportDir.appendingPathComponent("Icons", isDirectory: true)
        load()
    }

    func load() {
        let fm = FileManager.default
        guard fm.fileExists(atPath: libraryURL.path) else {
            items = []
            return
        }
        do {
            let data = try Data(contentsOf: libraryURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            var decoded = try decoder.decode([LibraryItem].self, from: data)
            var dirty = false
            for idx in decoded.indices {
                if decoded[idx].productID.isEmpty {
                    decoded[idx].productID = decoded[idx].resolvedProductID
                    dirty = true
                }
                if decoded[idx].containerID.isEmpty {
                    decoded[idx].containerID = decoded[idx].resolvedContainerID.rawValue
                    dirty = true
                }
                if decoded[idx].arguments.contains("\0") {
                    decoded[idx].arguments = decoded[idx].arguments.replacingOccurrences(of: "\0", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
                    dirty = true
                }
                if decoded[idx].workingDir.contains("\0") {
                    decoded[idx].workingDir = decoded[idx].workingDir.replacingOccurrences(of: "\0", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
                    dirty = true
                }
                if decoded[idx].exePath.contains("\0") {
                    decoded[idx].exePath = decoded[idx].exePath.replacingOccurrences(of: "\0", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
                    dirty = true
                }
            }
            items = decoded
            if dirty {
                save()
            }
        } catch {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyyMMdd-HHmmss"
            let stamp = formatter.string(from: Date())
            let backupURL = supportDir.appendingPathComponent("library.corrupt.\(stamp).json")
            var backedUp = false
            do {
                if fm.fileExists(atPath: backupURL.path) {
                    try fm.removeItem(at: backupURL)
                }
                try fm.copyItem(at: libraryURL, to: backupURL)
                backedUp = true
            } catch {
                backedUp = false
            }
            loadRecoveryWarning = backedUp
                ? "library.json 损坏，原文件已备份至 \(backupURL.lastPathComponent)（\(error.localizedDescription)）"
                : "library.json 损坏且无法读取（\(error.localizedDescription)）"
            items = []
        }
    }

    func save() {
        let fm = FileManager.default
        try? fm.createDirectory(at: supportDir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(items) {
            try? data.write(to: libraryURL, options: .atomic)
        }
    }

    func iconDestinationPath(for id: UUID) -> String {
        try? FileManager.default.createDirectory(at: iconsDir, withIntermediateDirectories: true)
        return iconsDir.appendingPathComponent("\(id.uuidString).png").path
    }

    func add(_ item: LibraryItem) {
        var normalized = item
        normalizeIdentity(&normalized)
        items.insert(normalized, at: 0)
        save()
    }

    func update(_ item: LibraryItem) {
        var normalized = item
        normalizeIdentity(&normalized)
        if let idx = items.firstIndex(where: { $0.id == normalized.id }) {
            items[idx] = normalized
        } else {
            items.insert(normalized, at: 0)
        }
        save()
    }

    func delete(id: UUID) {
        if let item = items.first(where: { $0.id == id }),
           !item.iconPath.isEmpty,
           item.iconPath.hasPrefix(iconsDir.path) {
            try? FileManager.default.removeItem(atPath: item.iconPath)
        }
        items.removeAll { $0.id == id }
        save()
    }

    private func normalizedPath(_ raw: String) -> String {
        URL(fileURLWithPath: raw).standardizedFileURL.resolvingSymlinksInPath().path
    }

    func items(forPrefixPath prefixPath: String) -> [LibraryItem] {
        let target = normalizedPath(prefixPath)
        return items.filter {
            $0.runnerMode == .customWine && !$0.winePrefix.isEmpty && normalizedPath($0.winePrefix) == target
        }
    }

    @discardableResult
    func deleteItems(forPrefixPath prefixPath: String) -> Int {
        let matched = Set(items(forPrefixPath: prefixPath).map(\.id))
        guard !matched.isEmpty else { return 0 }
        deleteItems(ids: matched)
        return matched.count
    }

    func deleteItems(ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        for item in items where ids.contains(item.id) {
            if !item.iconPath.isEmpty && item.iconPath.hasPrefix(iconsDir.path) {
                try? FileManager.default.removeItem(atPath: item.iconPath)
            }
        }
        items.removeAll { ids.contains($0.id) }
        save()
    }

    func markLaunched(id: UUID) {
        if let idx = items.firstIndex(where: { $0.id == id }) {
            items[idx].lastLaunchedAt = Date()
            save()
        }
    }

    @discardableResult
    func duplicate(id: UUID) -> LibraryItem? {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return nil }
        let orig = items[idx]
        let newID = UUID()
        var copy = orig
        copy.id = newID
        copy.title = "\(orig.title) (Copy)"
        copy.productID = "\(orig.resolvedProductID):copy:\(newID.uuidString)"
        copy.containerID = orig.resolvedContainerID.rawValue
        copy.createdAt = Date()
        copy.lastLaunchedAt = nil

        if !orig.iconPath.isEmpty, FileManager.default.fileExists(atPath: orig.iconPath) {
            let newIconPath = iconDestinationPath(for: newID)
            if (try? FileManager.default.copyItem(atPath: orig.iconPath, toPath: newIconPath)) != nil {
                copy.iconPath = newIconPath
            }
        }
        items.insert(copy, at: idx + 1)
        save()
        return copy
    }

    private func normalizeIdentity(_ item: inout LibraryItem) {
        if item.productID.isEmpty {
            item.productID = item.resolvedProductID
        }
        if item.containerID.isEmpty {
            item.containerID = item.resolvedContainerID.rawValue
        }
    }
}
