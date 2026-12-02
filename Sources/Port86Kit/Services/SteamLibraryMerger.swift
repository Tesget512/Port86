import Foundation

public struct LibraryMergeRecord: Equatable, Sendable {
    public let appID: String
    public let name: String
    public let executablePath: String

    public init(appID: String, name: String, executablePath: String) {
        self.appID = appID
        self.name = name
        self.executablePath = executablePath
    }
}

public enum SteamLibraryMerger {
    public static func merge(
        existing: [LibraryMergeRecord],
        incoming: [SteamGame]
    ) -> [LibraryMergeRecord] {
        let existingIDs = Set(existing.map(\.appID))
        var seen = existingIDs
        return incoming.compactMap { game in
            guard game.installed, !seen.contains(game.appid) else { return nil }
            seen.insert(game.appid)
            return LibraryMergeRecord(
                appID: game.appid,
                name: game.name,
                executablePath: game.installPath
            )
        }
    }
}
