public enum LogNoiseFilter {
    public static func shouldSuppress(line: String) -> Bool {
        let normalized = line.lowercased()
        return normalized.contains("winetricks")
            && normalized.contains("taskset/cpuset")
            && normalized.contains("not available")
    }
}
