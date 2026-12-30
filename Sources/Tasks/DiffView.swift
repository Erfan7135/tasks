import AppKit
import SwiftUI
import TaskCore

enum DiffRow {
    case file(DiffFile)
    case line(DiffLine)
    case message(String)

    static func rows(_ files: [DiffFile]) -> [DiffRow] {
        files.flatMap { f -> [DiffRow] in
            var rows = [DiffRow.file(f)] + f.lines.prefix(20_000).map(DiffRow.line)
            if f.lines.count > 20_000 { rows.append(.message("\(f.lines.count - 20_000) more lines not shown")) }
            if f.lines.isEmpty { rows.append(.message("No text changes")) }
            return rows
        }
    }
}

/// A virtualized table, so very long diffs scroll smoothly.
struct DiffView: NSViewRepresentable {
    let files: [DiffFile]

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let table = NSTableView(), column = NSTableColumn(identifier: .init("diff"))
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .plain
        table.selectionHighlightStyle = .none
        table.intercellSpacing = .zero
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        table.backgroundColor = .textBackgroundColor
        table.dataSource = context.coordinator
        table.delegate = context.coordinator
        table.setAccessibilityLabel("Changes")
        context.coordinator.table = table
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coordinator.resized), name: NSView.frameDidChangeNotification, object: scroll)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let c = context.coordinator
        guard c.files != files else { return }
        c.files = files; c.rows = DiffRow.rows(files); c.table?.reloadData()
    }

    @MainActor final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        weak var table: NSTableView?
        var files: [DiffFile]?
        var rows: [DiffRow] = []
        private var width: CGFloat = 0

        @objc func resized() {
            guard let table, abs(table.bounds.width - width) > 1 else { return }
            width = table.bounds.width
            NSAnimationContext.runAnimationGroup { $0.duration = 0; table.noteHeightOfRows(withIndexesChanged: IndexSet(integersIn: 0..<rows.count)) }
        }

        func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
        func tableView(_ t: NSTableView, heightOfRow row: Int) -> CGFloat { DiffCell.height(rows[row], width: t.bounds.width) }
        func tableView(_ t: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
            let id = NSUserInterfaceItemIdentifier("cell")
            let cell = t.makeView(withIdentifier: id, owner: nil) as? DiffCell ?? DiffCell()
            cell.identifier = id
            cell.row = rows[row]
            return cell
        }
    }
}

final class DiffCell: NSView {
    var row = DiffRow.message("") {
        didSet {
            needsDisplay = true
            setAccessibilityElement(true); setAccessibilityRole(.staticText); setAccessibilityLabel(spoken)
        }
    }
    override var isFlipped: Bool { true }

    static let gutter: CGFloat = 96
    static let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
    static let small = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
    static let advance = NSAttributedString(string: "0", attributes: [.font: font]).size().width

    static func height(_ row: DiffRow, width: CGFloat) -> CGFloat {
        switch row {
        case .file: return 34
        case .message: return 26
        case .line(let l):
            let space = max(width - gutter - 16, 100)
            // Measuring is slow, so only do it for lines that might wrap.
            if CGFloat(l.text.utf16.count) * advance < space * 0.8 { return 20 }
            let box = NSAttributedString(string: l.text, attributes: [.font: font])
                .boundingRect(with: NSSize(width: space, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading])
            return max(20, ceil(box.height) + 5)
        }
    }

    private var spoken: String {
        switch row {
        case .file(let f): return "File \(f.path), \(f.additions) added, \(f.deletions) removed"
        case .message(let s): return s
        case .line(let l): return (l.kind == .added ? "Added: " : l.kind == .removed ? "Removed: " : "") + l.text
        }
    }

    private func draw(_ s: String, _ rect: NSRect, _ font: NSFont, _ color: NSColor, right: Bool = false, wrap: Bool = false) {
        let p = NSMutableParagraphStyle()
        p.alignment = right ? .right : .left
        p.lineBreakMode = wrap ? .byWordWrapping : .byTruncatingTail
        NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: p])
            .draw(with: rect, options: [.usesLineFragmentOrigin, .usesFontLeading])
    }

    override func draw(_ dirty: NSRect) {
        let w = bounds.width
        switch row {
        case .file(let f):
            NSColor.quaternarySystemFill.setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 8, dy: 3), xRadius: 7, yRadius: 7).fill()
            draw(f.path, NSRect(x: 18, y: 9, width: w - 150, height: 18), .systemFont(ofSize: 12, weight: .medium), .labelColor)
            draw("+\(f.additions)", NSRect(x: w - 116, y: 9, width: 46, height: 18), Self.small, .systemGreen, right: true)
            draw("−\(f.deletions)", NSRect(x: w - 66, y: 9, width: 46, height: 18), Self.small, .systemRed, right: true)
        case .message(let s):
            draw(s, NSRect(x: Self.gutter, y: 5, width: w - Self.gutter, height: 18), .systemFont(ofSize: 11), .secondaryLabelColor)
        case .line(let l):
            let tint: NSColor? = switch l.kind { case .added: .systemGreen; case .removed: .systemRed; default: nil }
            if let tint { tint.withAlphaComponent(0.12).setFill(); bounds.fill() }
            if let n = l.old { draw("\(n)", NSRect(x: 4, y: 3, width: 32, height: 15), Self.small, .tertiaryLabelColor, right: true) }
            if let n = l.new { draw("\(n)", NSRect(x: 40, y: 3, width: 32, height: 15), Self.small, .tertiaryLabelColor, right: true) }
            if let tint { draw(l.kind == .added ? "+" : "−", NSRect(x: 80, y: 2, width: 12, height: 18), Self.font, tint) }
            let muted = l.kind == .hunk || l.kind == .note
            draw(l.text, NSRect(x: Self.gutter, y: 2, width: w - Self.gutter - 16, height: bounds.height), Self.font, muted ? .secondaryLabelColor : .labelColor, wrap: true)
        }
    }
}
