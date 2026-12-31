import AppKit
import SwiftUI
import TaskCore

extension ImageData {
    static let maxFileSize = 50_000_000

    /// Reads an image, or with `types` nil any file, up to 50 MB. Folders are never read.
    @MainActor static func load(_ url: URL, types: Set<String>? = nil) -> ImageData? {
        guard let v = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), v.isRegularFile == true, v.fileSize ?? 0 <= maxFileSize else { return nil }
        let ext = url.pathExtension.lowercased(), convert = ["heic", "tiff", "tif", "bmp"].contains(ext)
        guard types?.contains(ext) != false || convert || TaskStore.imageTypes.contains(ext), let data = try? Data(contentsOf: url) else { return nil }
        if TaskStore.imageTypes.contains(ext) { return ImageData(data: data, ext: ext) }
        if convert, let image = png(data) { return image }
        return ImageData(data: data, ext: ext, name: url.lastPathComponent)
    }

    /// Images and documents on a pasteboard, from a screenshot, a browser, or Finder. Empty when it holds text.
    @MainActor static func read(_ board: NSPasteboard) -> [ImageData] {
        let files = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        if !files.isEmpty {
            return files.compactMap { load($0, types: TaskStore.documentTypes) }
        }
        // Word and Excel put a picture of the text beside the text itself; the text is what people want.
        if board.string(forType: .string)?.isEmpty == false { return [] }
        if let data = board.data(forType: .png) { return [ImageData(data: data, ext: "png")] }
        return board.data(forType: .tiff).flatMap(png).map { [$0] } ?? []
    }

    private static func png(_ data: Data) -> ImageData? {
        NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:]).map { ImageData(data: $0, ext: "png") }
    }
}

/// A plain-text view that hands over pasted or dropped images and documents instead of ignoring them.
final class PasteTextView: NSTextView {
    var onImages: (([ImageData]) -> Void)?

    static func make() -> (NSScrollView, PasteTextView) {
        let scroll = NSScrollView(), view = PasteTextView(frame: .zero)
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        view.textContainer?.widthTracksTextView = true
        view.isRichText = false
        view.allowsUndo = true
        scroll.documentView = view
        scroll.hasVerticalScroller = true
        return (scroll, view)
    }

    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] { super.readablePasteboardTypes + [.fileURL, .png, .tiff] }

    @discardableResult
    private func take(_ board: NSPasteboard) -> Bool {
        let images = ImageData.read(board)
        guard !images.isEmpty, let onImages else { return false }
        onImages(images)
        return true
    }

    override func paste(_ sender: Any?) { if !take(.general) { pasteAsPlainText(sender) } }

    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(paste(_:)), isEditable, onImages != nil, NSPasteboard.general.availableType(from: [.fileURL, .png, .tiff]) != nil { return true }
        return super.validateUserInterfaceItem(item)
    }

    override func readSelection(from board: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        if take(board) { return true }
        if type == .fileURL, let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            insertText(urls.map(\.path).joined(separator: "\n"), replacementRange: selectedRange())
            return true
        }
        return super.readSelection(from: board, type: type)
    }
}

/// Small previews with a remove button, shown while writing.
struct ImageStrip: View {
    @Binding var images: [ImageData]
    var body: some View {
        FlowLayout(spacing: 8) {
            ForEach(Array(images.enumerated()), id: \.element.id) { i, image in
                ZStack(alignment: .topTrailing) {
                    if let name = image.name {
                        VStack(spacing: 5) {
                            Image(systemName: "doc").font(.system(size: 18)).foregroundStyle(.secondary)
                            Text(name).font(.caption2).lineLimit(1).truncationMode(.middle)
                        }
                        .padding(.horizontal, 8).frame(width: 120, height: 64)
                        .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(Color.primary.opacity(0.15)) }
                        .help(name).accessibilityElement(children: .ignore).accessibilityLabel(name)
                    } else {
                        Image(nsImage: NSImage(data: image.data) ?? NSImage()).resizable().scaledToFill()
                            .frame(width: 64, height: 64).clipShape(RoundedRectangle(cornerRadius: 9))
                            .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(Color.primary.opacity(0.15)) }
                            .accessibilityLabel("Image \(i + 1)")
                    }
                    Button { images.removeAll { $0.id == image.id } } label: {
                        Image(systemName: "xmark.circle.fill").symbolRenderingMode(.palette).foregroundStyle(.white, .black.opacity(0.65))
                    }.buttonStyle(.plain).padding(3).help("Remove").accessibilityLabel("Remove \(image.name ?? "image \(i + 1)")")
                }
            }
        }
    }
}
