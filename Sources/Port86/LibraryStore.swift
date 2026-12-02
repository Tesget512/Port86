import Foundation

@MainActor
final class LibraryStore: ObservableObject {
    @Published var items: [LibraryItem] = []

    let supportDir: URL
    let libraryURL: URL
    let iconsDir: URL

    init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        self.supportDir = appSupport.appendingPathComponent("Port86", isDirectory: true)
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
            items = try decoder.decode([LibraryItem].self, from: data)
        } catch {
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
        items.insert(item, at: 0)
        save()
    }

    func update(_ item: LibraryItem) {
        if let idx = items.firstIndex(where: { $0.id == item.id }) {
            items[idx] = item
        } else {
            items.insert(item, at: 0)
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
}
