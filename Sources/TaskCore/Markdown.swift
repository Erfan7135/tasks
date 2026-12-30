import Foundation

/// One visual block of a Markdown file, in reading order.
public struct MarkdownBlock: Identifiable, Sendable {
    public enum Kind: Equatable, Sendable {
        case heading(Int), paragraph, code, rule, image(String)
        case table([[AttributedString]]) // The first row is the header.
    }
    public enum Marker: Equatable, Sendable { case bullet, number(Int), checkbox(Bool) }

    public let id: Int
    public var kind: Kind
    public var text = AttributedString()
    public var marker: Marker?
    /// How many lists contain this block; 0 means none.
    public var depth = 0
    public var quoted = false

    /// Removes the `---` header block, which the app shows elsewhere.
    public static func body(of source: String) -> (text: String, hadHeader: Bool) {
        Header(source).map { ($0.body, true) } ?? (source, false)
    }

    /// `keepLineBreaks` shows single newlines as typed, for text written by a person rather than wrapped by a tool.
    public static func parse(_ source: String, keepLineBreaks: Bool = false) -> [MarkdownBlock] {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .full, failurePolicy: .returnPartiallyParsedIfPossible)
        guard let all = try? AttributedString(markdown: source, options: options) else {
            return [MarkdownBlock(id: 0, kind: .paragraph, text: AttributedString(source))]
        }
        var blocks: [MarkdownBlock] = [], tableID: Int?, seenItems = Set<Int>()

        for (intent, range) in all.runs[\.presentationIntent] {
            let parts = intent?.components ?? []
            var block = MarkdownBlock(id: blocks.count, kind: .paragraph)
            var images: [String] = []

            for part in parts {
                switch part.kind {
                case .header(let level): block.kind = .heading(level)
                case .codeBlock: block.kind = .code
                case .thematicBreak: block.kind = .rule
                case .blockQuote: block.quoted = true
                case .orderedList, .unorderedList: block.depth += 1
                default: break
                }
            }
            for run in all[range].runs {
                if let url = run.imageURL { images.append(url.relativeString.removingPercentEncoding ?? url.relativeString); continue }
                var piece = AttributedString(all[run.range])
                piece.presentationIntent = nil
                if run.inlinePresentationIntent?.contains(.softBreak) == true { piece = AttributedString(keepLineBreaks ? "\n" : " ") }
                block.text += piece
            }

            // Cells of one table arrive one by one; empty cells are left out, so place them by column.
            if let table = parts.first(where: { if case .table = $0.kind { true } else { false } }), case .table(let columns) = table.kind {
                var column = 0, row = 0
                for part in parts {
                    if case .tableCell(let c) = part.kind { column = c }
                    if case .tableRow(let r) = part.kind { row = r }
                }
                if tableID != table.identity { tableID = table.identity; block.kind = .table([]); blocks.append(block) }
                guard case .table(var rows) = blocks[blocks.count - 1].kind else { continue }
                while rows.count <= row { rows.append(Array(repeating: AttributedString(), count: columns.count)) }
                if column < rows[row].count { rows[row][column] = block.text }
                blocks[blocks.count - 1].kind = .table(rows)
                continue
            }
            tableID = nil

            // The innermost list decides the marker, and only an item's first block shows it.
            if let i = parts.firstIndex(where: { if case .listItem = $0.kind { true } else { false } }), case .listItem(let number) = parts[i].kind,
               seenItems.insert(parts[i].identity).inserted {
                block.marker = i + 1 < parts.count && parts[i + 1].kind == .orderedList ? .number(number) : .bullet
                let start = String(block.text.characters.prefix(4)).lowercased()
                if start.hasPrefix("[ ] ") || start.hasPrefix("[x] ") {
                    block.marker = .checkbox(start.hasPrefix("[x]"))
                    block.text.characters.removeFirst(4)
                }
            }
            if images.isEmpty || block.text.characters.contains(where: { !$0.isWhitespace }) { blocks.append(block) }
            for path in images {
                var picture = MarkdownBlock(id: blocks.count, kind: .image(path)); picture.depth = block.depth; picture.quoted = block.quoted
                blocks.append(picture)
            }
        }
        return blocks
    }
}
