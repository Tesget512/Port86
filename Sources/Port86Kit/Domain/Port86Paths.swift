import Foundation

public enum Port86Paths {
    public static func supportDirectory(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        applicationSupport: URL? = nil
    ) -> URL {
        if let raw = environment["PORT86_DATA_DIR"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty {
            return URL(fileURLWithPath: raw, isDirectory: true).standardizedFileURL
        }

        let base = applicationSupport
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("Port86", isDirectory: true)
    }
}
