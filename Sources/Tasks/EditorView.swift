import AppKit
import SwiftUI
import TaskCore

/// Plain-text editor built on NSTextView, which handles Bangla input and carets correctly.
struct EditorView: NSViewRepresentable {
    let document: Document
    let attach: ([ImageData]) -> String?

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let (scroll, view) = PasteTextView.make()
        view.usesFindBar = true
        view.isIncrementalSearchingEnabled = true
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.textContainerInset = NSSize(width: 16, height: 16)
        view.typingAttributes = Coordinator.base
        view.delegate = context.coordinator
        view.setAccessibilityLabel("File editor")
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let c = context.coordinator, view = scroll.documentView as! PasteTextView
        view.onImages = { [weak view] images in
            if let view, let text = attach(images) { view.insertText(text, replacementRange: view.selectedRange()) }
        }
        guard c.document !== document || c.revision != document.revision else { return }
        let sameFile = c.document === document
        let caret = view.selectedRange(), origin = scroll.contentView.bounds.origin
        c.document = document; c.revision = document.revision
        view.string = document.text
        view.undoManager?.removeAllActions()
        c.style(view, NSRange(location: 0, length: (view.string as NSString).length))
        let length = (view.string as NSString).length
        view.setSelectedRange(NSRange(location: sameFile ? min(caret.location, length) : 0, length: 0))
        if sameFile { scroll.contentView.scroll(to: origin) } else { view.scrollToBeginningOfDocument(nil) }
    }

    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        weak var document: Document?
        var revision = -1

        static let base: [NSAttributedString.Key: Any] = {
            let p = NSMutableParagraphStyle(); p.lineSpacing = 4
            return [.font: NSFont.monospacedSystemFont(ofSize: 13, weight: .regular), .foregroundColor: NSColor.labelColor, .paragraphStyle: p]
        }()
        private static let rules: [(NSRegularExpression, [NSAttributedString.Key: Any])] = [
            (#"^#{1,6} .*$"#, [.font: NSFont.monospacedSystemFont(ofSize: 13, weight: .bold), .foregroundColor: NSColor.controlAccentColor]),
            (#"\*\*[^*\n]+\*\*"#, [.font: NSFont.monospacedSystemFont(ofSize: 13, weight: .semibold)]),
            (#"`[^`\n]+`"#, [.foregroundColor: NSColor.systemPurple]),
            (#"^\s*[-*] \[[xX]\] .*$"#, [.foregroundColor: NSColor.secondaryLabelColor]),
            (#"^(\||---$|>).*$"#, [.foregroundColor: NSColor.secondaryLabelColor]),
        ].map { (try! NSRegularExpression(pattern: $0.0, options: .anchorsMatchLines), $0.1) }

        func textDidChange(_ n: Notification) {
            guard let view = n.object as? NSTextView else { return }
            document?.edited(view.string)
            if !view.hasMarkedText() { style(view, (view.string as NSString).paragraphRange(for: view.selectedRange())) }
            view.typingAttributes = Self.base
        }

        func style(_ view: NSTextView, _ range: NSRange) {
            guard let storage = view.textStorage, range.length > 0 else { return }
            storage.beginEditing()
            storage.setAttributes(Self.base, range: range)
            if range.length < 200_000, ["md", "txt"].contains(document?.url.pathExtension.lowercased() ?? "") {
                for (regex, attributes) in Self.rules {
                    regex.enumerateMatches(in: storage.string, range: range) { m, _, _ in
                        if let r = m?.range { storage.addAttributes(attributes, range: r) }
                    }
                }
            }
            storage.fixAttributes(in: range)
            storage.endEditing()
        }
    }
}
