import SwiftUI
import TaskCore

/// A formatted, read-only view of a Markdown file.
struct MarkdownView: View {
    let model: AppModel
    let text: String
    let file: URL

    var body: some View {
        let source = MarkdownBlock.body(of: text)
        // README.md holds the person's own words, so keep the lines as typed.
        let blocks = MarkdownBlock.parse(source.text, keepLineBreaks: file.lastPathComponent == "README.md")
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(blocks) { block in
                    BlockView(block: block, model: model, file: file)
                        .padding(.leading, CGFloat(max(block.depth - 1, 0)) * 22)
                        .padding(.top, space(before: block, in: blocks))
                }
                if source.hadHeader {
                    Text("This file also has a settings header. Switch to Edit to see it.").font(.caption).foregroundStyle(.tertiary).padding(.top, 28)
                }
            }
            .frame(maxWidth: 780, alignment: .leading)
            .padding(.horizontal, 28).padding(.vertical, 24)
            .frame(maxWidth: .infinity)
        }
        .background(Color(nsColor: .textBackgroundColor))
        .environment(\.openURL, OpenURLAction { url in model.openLink(url, from: file); return .handled })
    }

    private func space(before b: MarkdownBlock, in all: [MarkdownBlock]) -> CGFloat {
        guard b.id > 0 else { return 0 }
        switch b.kind {
        case .heading(let level): return level <= 2 ? 26 : 20
        default: return b.depth > 0 && all[b.id - 1].depth > 0 ? 6 : 12
        }
    }
}

private struct BlockView: View {
    let block: MarkdownBlock
    let model: AppModel
    let file: URL

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if block.depth > 0 { marker.frame(width: 18, alignment: .trailing) }
            content.frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, block.quoted ? 14 : 0)
        .overlay(alignment: .leading) { if block.quoted { RoundedRectangle(cornerRadius: 1.5).fill(Color.primary.opacity(0.2)).frame(width: 3) } }
        .foregroundStyle(block.quoted ? .secondary : .primary)
    }

    @ViewBuilder private var marker: some View {
        switch block.marker {
        case .bullet: Text("•").foregroundStyle(.secondary).accessibilityHidden(true)
        case .number(let n): Text("\(n).").monospacedDigit().foregroundStyle(.secondary)
        case .checkbox(let done):
            Image(systemName: done ? "checkmark.square.fill" : "square").foregroundStyle(done ? Color.accentColor : Color.secondary)
                .accessibilityLabel(done ? "Done" : "Not done")
        case nil: Color.clear.frame(height: 1)
        }
    }

    @ViewBuilder private var content: some View {
        switch block.kind {
        case .heading(let level):
            VStack(alignment: .leading, spacing: 7) {
                Text(styled(block.text)).font(.system(size: [26, 20, 16.5, 14.5][min(level, 4) - 1], weight: .semibold)).textSelection(.enabled)
                if level <= 2 { Divider() }
            }.accessibilityAddTraits(.isHeader)
        case .paragraph:
            Text(styled(block.text)).font(.system(size: 14)).lineSpacing(4).textSelection(.enabled)
        case .code:
            ScrollView(.horizontal, showsIndicators: false) {
                Text(String(block.text.characters).trimmingCharacters(in: .newlines)).font(.system(size: 12.5, design: .monospaced)).lineSpacing(3).textSelection(.enabled).padding(12)
            }
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
        case .rule: Divider().padding(.vertical, 6)
        case .image(let path): picture(path)
        case .table(let rows): table(rows)
        }
    }

    /// Gives inline code a tinted background.
    private func styled(_ text: AttributedString) -> AttributedString {
        var out = text
        for run in text.runs where run.inlinePresentationIntent?.contains(.code) == true { out[run.range].backgroundColor = Color.primary.opacity(0.07) }
        return out
    }

    /// Shows only images stored in the task, so opening a note never contacts a server.
    @ViewBuilder private func picture(_ path: String) -> some View {
        let url = file.deletingLastPathComponent().appendingPathComponent(path).standardizedFileURL
        if let root = model.selected?.folder.standardizedFileURL.path, !path.contains("://"), url.path.hasPrefix(root + "/"), let image = NSImage(contentsOf: url) {
            Button { model.openLink(URL(fileURLWithPath: url.path), from: file) } label: {
                Image(nsImage: image).resizable().scaledToFit().frame(maxWidth: min(image.size.width, 720), maxHeight: min(image.size.height, 460), alignment: .leading)
                    .clipShape(RoundedRectangle(cornerRadius: 8)).overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.12)) }
            }.buttonStyle(.plain).help("Open \(url.lastPathComponent)").accessibilityLabel(url.lastPathComponent)
        } else { Label(path, systemImage: "photo").foregroundStyle(.secondary) }
    }

    private func table(_ rows: [[AttributedString]]) -> some View {
        Grid(alignment: .topLeading, horizontalSpacing: 0, verticalSpacing: 0) {
            ForEach(rows.indices, id: \.self) { r in
                GridRow {
                    ForEach(rows[r].indices, id: \.self) { c in
                        Text(styled(rows[r][c])).font(.system(size: 13, weight: r == 0 ? .semibold : .regular)).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 10).padding(.vertical, 7)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .background(Color.primary.opacity(r == 0 ? 0.06 : 0))
                if r < rows.count - 1 { Divider() }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.13)) }
    }
}
