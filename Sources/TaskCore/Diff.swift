import Foundation

public struct DiffLine: Equatable, Sendable {
    public enum Kind: Sendable { case hunk, added, removed, context, note }
    public let kind: Kind
    public let text: String
    public let old, new: Int?
}

public struct DiffFile: Equatable, Sendable {
    public enum Change: String, Sendable { case added = "A", deleted = "D", modified = "M", renamed = "R" }
    public var path: String
    public var change: Change = .modified
    public var lines: [DiffLine] = []
    public var additions = 0, deletions = 0

    public static func parse(_ text: String) -> [DiffFile] {
        var files: [DiffFile] = []
        var oldLeft = 0, newLeft = 0, old = 0, new = 0
        func clean(_ p: Substring) -> String {
            var s = String(p)
            if s.hasSuffix("\t") { s.removeLast() }
            if s.hasPrefix("\""), s.hasSuffix("\""), s.count > 1 { s = String(s.dropFirst().dropLast()) }
            return s.hasPrefix("a/") || s.hasPrefix("b/") ? String(s.dropFirst(2)) : s
        }
        // Split on "\n" only: Swift treats "\r\n" as one character, so work on scalars.
        for sub in text.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false) {
            var line = String(sub)
            if line.unicodeScalars.last == "\r" { line = String(String.UnicodeScalarView(line.unicodeScalars.dropLast())) }
            if oldLeft > 0 || newLeft > 0 { // Inside a hunk, "--- x" is content, not a file header.
                let mark = line.unicodeScalars.first ?? " "
                let body = String(String.UnicodeScalarView(line.unicodeScalars.dropFirst()))
                switch mark {
                case "+":
                    files[files.count - 1].lines.append(.init(kind: .added, text: body, old: nil, new: new))
                    files[files.count - 1].additions += 1; new += 1; newLeft -= 1
                case "-":
                    files[files.count - 1].lines.append(.init(kind: .removed, text: body, old: old, new: nil))
                    files[files.count - 1].deletions += 1; old += 1; oldLeft -= 1
                case "\\":
                    files[files.count - 1].lines.append(.init(kind: .note, text: body.trimmingCharacters(in: .whitespaces), old: nil, new: nil))
                default:
                    files[files.count - 1].lines.append(.init(kind: .context, text: body, old: old, new: new))
                    old += 1; new += 1; oldLeft -= 1; newLeft -= 1
                }
                continue
            }
            if line.hasPrefix("diff --git ") {
                let rest = line.dropFirst(11)
                files.append(DiffFile(path: rest.range(of: " b/", options: .backwards).map { String(rest[$0.upperBound...]) } ?? String(rest)))
            } else if files.isEmpty { continue
            } else if line.hasPrefix("@@ ") {
                let parts = line.split(separator: " ")
                func span(_ s: Substring) -> (Int, Int) {
                    let n = s.dropFirst().split(separator: ",").compactMap { Int($0) }
                    return (n.first ?? 0, n.count > 1 ? n[1] : 1)
                }
                guard parts.count > 2 else { continue }
                (old, oldLeft) = span(parts[1]); (new, newLeft) = span(parts[2])
                files[files.count - 1].lines.append(.init(kind: .hunk, text: line, old: nil, new: nil))
            } else if line.hasPrefix("new file") { files[files.count - 1].change = .added
            } else if line.hasPrefix("deleted file") { files[files.count - 1].change = .deleted
            } else if line.hasPrefix("rename to ") {
                files[files.count - 1].change = .renamed
                files[files.count - 1].path = clean(line.dropFirst(10))
            } else if line.hasPrefix("--- "), !line.hasSuffix("/dev/null") { files[files.count - 1].path = clean(line.dropFirst(4))
            } else if line.hasPrefix("+++ "), !line.hasSuffix("/dev/null") { files[files.count - 1].path = clean(line.dropFirst(4))
            } else if line.hasPrefix("Binary files") {
                files[files.count - 1].lines.append(.init(kind: .note, text: "Binary file changed", old: nil, new: nil))
            } else if line.hasPrefix("\\") {
                files[files.count - 1].lines.append(.init(kind: .note, text: "No newline at end of file", old: nil, new: nil))
            }
        }
        return files
    }
}
