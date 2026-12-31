import AppKit
import CoreServices
import SwiftUI
import TaskCore

/// Stand-in for `@State`, whose macro plugin ships only with full Xcode.
@propertyWrapper
struct Local<Value>: DynamicProperty {
    private var state: State<Value>
    init(wrappedValue: Value) { state = State(initialValue: wrappedValue) }
    var wrappedValue: Value {
        get { state.wrappedValue }
        nonmutating set { state.wrappedValue = newValue }
    }
    var projectedValue: Binding<Value> { state.projectedValue }
}

/// Reports changed paths anywhere under a folder.
final class Watcher {
    private var stream: FSEventStreamRef?
    private let changed: ([String]) -> Void

    init(_ folder: URL, changed: @escaping ([String]) -> Void) {
        self.changed = changed
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, _, paths, _, _ in
            let list = unsafeBitCast(paths, to: NSArray.self) as? [String] ?? []
            Unmanaged<Watcher>.fromOpaque(info!).takeUnretainedValue().changed(list)
        }
        stream = FSEventStreamCreate(nil, callback, &context, [folder.path] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.25,
                                     FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents))
        if let stream { FSEventStreamSetDispatchQueue(stream, .main); FSEventStreamStart(stream) }
    }
    deinit {
        if let stream { FSEventStreamStop(stream); FSEventStreamInvalidate(stream); FSEventStreamRelease(stream) }
    }
}

func copyText(_ s: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(s, forType: .string)
}

@MainActor func askText(_ title: String, value: String = "", button: String = "OK") -> String? {
    let alert = NSAlert()
    alert.messageText = title
    alert.addButton(withTitle: button)
    alert.addButton(withTitle: "Cancel")
    let field = NSTextField(string: value)
    field.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
    alert.accessoryView = field
    alert.window.initialFirstResponder = field
    guard alert.runModal() == .alertFirstButtonReturn else { return nil }
    let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    return text.isEmpty ? nil : text
}

extension TaskStatus {
    var label: String { switch self { case .needsYou: "Needs You"; case .ready: "Ready to Implement"; default: rawValue.capitalized } }
    var color: Color {
        switch self { case .needsYou: .purple; case .ready: .blue; case .active: .green; case .paused: .orange; case .blocked: .red; case .done: .secondary }
    }
    var symbol: String {
        switch self {
        case .needsYou: "hand.raised.fill"
        case .ready: "play.circle.fill"
        case .active: "circle.inset.filled"
        case .paused: "pause.circle.fill"
        case .blocked: "exclamationmark.octagon.fill"
        case .done: "checkmark.circle.fill"
        }
    }
    var order: Int { switch self { case .needsYou: 0; case .ready: 1; case .active: 2; case .blocked: 3; case .paused: 4; case .done: 5 } }
}

extension PromptRole {
    func label(for t: TaskItem) -> String {
        switch self { case .work: t.planApproved ? "Implement" : "Start or Continue"; case .reviewPlan: "Review Plan"; case .reviewCode: "Review Code" }
    }
}

extension PlanMode {
    var label: String { switch self { case .auto: "Auto"; case .plan: "Plan first"; case .go: "Just do it" } }
    var help: String {
        switch self {
        case .auto: "Simple tasks run straight through. Bigger ones stop for your approval."
        case .plan: "The agent always proposes a plan and waits for you."
        case .go: "The agent works without stopping for a plan."
        }
    }
}

extension TaskPriority {
    var color: Color { switch self { case .p0: .red; case .p1: .orange; case .p2: .blue; case .p3: .secondary } }
}
