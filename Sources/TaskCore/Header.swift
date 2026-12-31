import Foundation

public enum TaskStatus: String, CaseIterable, Sendable {
    case needsYou = "needs_you", ready, active, paused, blocked, done

    /// Accepts small variations such as "Needs you".
    init?(loose s: String) {
        self.init(rawValue: s.trimmingCharacters(in: .whitespaces).lowercased().replacingOccurrences(of: " ", with: "_").replacingOccurrences(of: "-", with: "_"))
    }
}

public enum TaskPriority: String, CaseIterable, Sendable {
    case p0 = "P0", p1 = "P1", p2 = "P2", p3 = "P3"
}

public struct TaskError: LocalizedError {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// The `---` block at the top of PROGRESS.md. Edits touch only the lines they
/// change, so comments and unknown keys written by people or agents survive.
public struct Header {
    private var lines: [String]
    private let range: Range<Int>
    private let newline: String

    public init?(_ text: String) {
        newline = text.contains("\r\n") ? "\r\n" : "\n"
        lines = text.components(separatedBy: newline)
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---",
              let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" })
        else { return nil }
        range = 1..<end
    }

    public var text: String { lines.joined(separator: newline) }

    /// Everything after the closing `---`.
    public var body: String {
        get { lines[(range.upperBound + 1)...].joined(separator: newline) }
        set { lines = Array(lines[...range.upperBound]) + newValue.components(separatedBy: newline) }
    }

    private func index(of key: String) -> Int? {
        range.first { lines[$0].hasPrefix(key + ":") }
    }

    /// Splits "value  # comment", ignoring `#` inside quotes.
    private static func split(_ raw: String) -> (value: String, comment: String) {
        var quote: Character?
        var escaped = false
        var previous: Character = " "
        for i in raw.indices {
            let c = raw[i]
            if escaped { escaped = false; previous = c; continue }
            if let q = quote {
                if c == "\\" && q == "\"" { escaped = true } else if c == q { quote = nil }
            } else if (c == "\"" || c == "'") && (previous == " " || previous == "[" || previous == ",") {
                quote = c
            } else if c == "#" && previous == " " {
                return (raw[..<i].trimmingCharacters(in: .whitespaces), String(raw[i...]))
            }
            previous = c
        }
        return (raw.trimmingCharacters(in: .whitespaces), "")
    }

    private static func unquote(_ s: String) -> String {
        if s.count >= 2, s.hasPrefix("\""), s.hasSuffix("\"") {
            return (try? JSONDecoder().decode(String.self, from: Data(s.utf8))) ?? String(s.dropFirst().dropLast())
        }
        if s.count >= 2, s.hasPrefix("'"), s.hasSuffix("'") {
            return s.dropFirst().dropLast().replacingOccurrences(of: "''", with: "'")
        }
        return s
    }

    private static func quote(_ s: String) -> String {
        let special = CharacterSet(charactersIn: "\"'#:[]{},&*!|>%@`\\\n\r\t")
        let reserved = ["true", "false", "null", "yes", "no", "~"]
        if !s.isEmpty, s.rangeOfCharacter(from: special) == nil, !s.hasPrefix("-"), !s.hasPrefix("?"),
           !reserved.contains(s.lowercased()), Double(s) == nil { return s }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        return (try? encoder.encode(s)).map { String(decoding: $0, as: UTF8.self) } ?? "\"\""
    }

    public subscript(key: String) -> String? {
        index(of: key).map { Self.unquote(Self.split(String(lines[$0].dropFirst(key.count + 1))).value) }
    }

    /// Reads `[a, b]`, a plain comma list, or an indented `- a` list.
    public func list(_ key: String) -> [String] {
        guard let i = index(of: key) else { return [] }
        var body = Self.split(String(lines[i].dropFirst(key.count + 1))).value
        if body.isEmpty {
            return lines[(i + 1)..<range.upperBound]
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .prefix { $0.hasPrefix("- ") }
                .map { Self.unquote(Self.split(String($0.dropFirst(2))).value) }
        }
        if body.hasPrefix("["), body.hasSuffix("]") { body = String(body.dropFirst().dropLast()) }
        var items: [String] = [], current = "", inQuote: Character?
        for c in body {
            if let q = inQuote { current.append(c); if c == q { inQuote = nil } }
            else if c == "," { items.append(current); current = "" }
            else { if c == "\"" || c == "'" { inQuote = c }; current.append(c) }
        }
        items.append(current)
        return items.map { Self.unquote($0.trimmingCharacters(in: .whitespaces)) }.filter { !$0.isEmpty }
    }

    public mutating func set(_ key: String, _ value: String) { setRaw(key, value.isEmpty ? "" : Self.quote(value)) }

    public mutating func set(_ key: String, _ value: Bool) { setRaw(key, value ? "true" : "false") }

    public mutating func set(_ key: String, list: [String]) {
        setRaw(key, "[" + list.map(Self.quote).joined(separator: ", ") + "]")
    }

    private mutating func setRaw(_ key: String, _ value: String) {
        var edited = lines
        if let i = index(of: key) {
            let comment = Self.split(String(lines[i].dropFirst(key.count + 1))).comment
            edited[i] = "\(key): \(value)".trimmingCharacters(in: .whitespaces)
            if !comment.isEmpty { edited[i] = edited[i].padding(toLength: max(edited[i].count + 1, 26), withPad: " ", startingAt: 0) + comment }
            var end = i + 1
            while end < range.upperBound, edited[end].trimmingCharacters(in: .whitespaces).hasPrefix("- ") { end += 1 }
            edited.removeSubrange((i + 1)..<end)
        } else {
            edited.insert("\(key): \(value)".trimmingCharacters(in: .whitespaces), at: range.upperBound)
        }
        if let updated = Header(edited.joined(separator: newline)) { self = updated }
    }
}
