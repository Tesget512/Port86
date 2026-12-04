import Foundation

public struct StreamingLineDecoder: Sendable {
    private var buffer = ""

    public init() {}

    public mutating func append(_ text: String) -> [String] {
        buffer += text.replacingOccurrences(of: "\r\n", with: "\n")
        var lines: [String] = []
        while let newline = buffer.firstIndex(of: "\n") {
            let line = String(buffer[..<newline])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !line.isEmpty {
                lines.append(line)
            }
            buffer = String(buffer[buffer.index(after: newline)...])
        }
        return lines
    }

    public mutating func finish() -> [String] {
        let line = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        buffer = ""
        return line.isEmpty ? [] : [line]
    }
}
