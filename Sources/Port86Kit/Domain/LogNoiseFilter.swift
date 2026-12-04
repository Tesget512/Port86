import Foundation

public enum LogNoiseFilter {
    public static func shouldSuppress(line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        if trimmed.lowercased().hasPrefix("port86_progress:") {
            return false
        }

        let normalized = trimmed.lowercased()
        if normalized.contains("taskset/cpuset")
            && normalized.contains("not available") {
            return true
        }
        if normalized.contains("% total")
            && (normalized.contains("dload") || normalized.contains("% xferd")) {
            return true
        }
        if normalized.contains("dload")
            && normalized.contains("upload")
            && normalized.contains("total") {
            return true
        }
        if normalized.hasPrefix("the following ")
            && normalized.contains("vulkan extensions are supported") {
            return true
        }
        if normalized.hasPrefix("vk_") {
            let fields = normalized.split(whereSeparator: \.isWhitespace)
            if fields.count == 2,
               fields[1].first == "v",
               fields[1].dropFirst().allSatisfy(\.isNumber) {
                return true
            }
        }

        let fields = trimmed.split(whereSeparator: \.isWhitespace)
        if fields.count >= 8,
           fields[0].allSatisfy(\.isNumber),
           trimmed.contains(":") {
            return true
        }
        if normalized.contains("%[")
            && (normalized.contains("=>") || normalized.contains("<=>")) {
            return true
        }
        if normalized.contains("..........")
            && fields.first?.lowercased().hasSuffix("k") == true {
            return true
        }
        return false
    }

    public static func filteredText(_ text: String) -> String {
        text.components(separatedBy: .newlines)
            .filter { !shouldSuppress(line: $0) }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func isActionableDiagnostic(line: String) -> Bool {
        let normalized = line.lowercased()
        if normalized.contains("fixme:") || normalized.contains("trace:") {
            return false
        }
        return normalized.contains("error")
            || normalized.contains("failed")
            || normalized.contains("failure")
            || normalized.contains("denied")
            || normalized.contains("timeout")
            || normalized.contains("not found")
    }

    public static func errorSummary(_ text: String, limit: Int = 1_200) -> String {
        let lines = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !shouldSuppress(line: $0) }
        let actionable = lines.filter { line in
            let normalized = line.lowercased()
            return normalized.contains("error")
                || normalized.contains("failed")
                || normalized.contains("failure")
                || normalized.contains("denied")
                || normalized.contains("timeout")
                || normalized.contains("not found")
        }
        let selected = actionable.isEmpty ? Array(lines.suffix(12)) : Array(actionable.suffix(12))
        let joined = selected.joined(separator: "\n")
        return String(joined.suffix(max(0, limit)))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

public enum LogBuffer {
    public static func clampedTail(
        _ text: String,
        limit: Int,
        keeping: Int
    ) -> String {
        guard text.count > limit else { return text }
        return String(text.suffix(max(0, keeping)))
    }
}
