import AppKit
import SwiftUI
import TaskCore

extension Project: Identifiable { public var id: String { file?.path ?? name } }

/// The chat-style page for starting a task: pick a project, describe the work, press Return.
struct StartPage: View {
    @Bindable var model: AppModel

    var body: some View {
        let name = model.composeProject
        let stored = model.storedProjects.first { $0.name == name }
        let recent = model.tasks.filter { !$0.archived && (name.isEmpty || $0.project == name) }.sorted { $0.id > $1.id }.prefix(8)
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(name.isEmpty ? "What are you working on?" : name).font(.system(size: 30, weight: .medium, design: .serif)).lineLimit(2)
                        Spacer()
                        if !name.isEmpty {
                            Button("Edit Project") { model.editProject(name) }.controlSize(.small)
                            Menu { Button("Delete Project…", role: .destructive) { model.askToDeleteProject(name) } } label: { Image(systemName: "ellipsis") }
                                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("More actions").accessibilityLabel("More actions")
                        }
                    }
                    if let details = stored?.details, !details.isEmpty { Text(details).foregroundStyle(.secondary).lineLimit(4) }
                }
                Composer(model: model)
                if !recent.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name.isEmpty ? "Recent tasks" : "Tasks").font(.callout.weight(.medium)).foregroundStyle(.secondary).padding(.bottom, 6)
                        ForEach(recent) { RecentRow(model: model, task: $0) }
                    }.padding(.top, 12)
                }
            }
            .frame(maxWidth: 680)
            .padding(.horizontal, 32).padding(.top, 90).padding(.bottom, 40)
            .frame(maxWidth: .infinity)
        }
        .background(Color(nsColor: .textBackgroundColor))
    }
}

struct RecentRow: View {
    let model: AppModel
    let task: TaskItem
    @Local private var hovering = false
    var body: some View {
        Button { model.select(task.id) } label: {
            HStack(spacing: 10) {
                Image(systemName: task.status.symbol).foregroundStyle(task.status.color).font(.system(size: 12)).accessibilityLabel(task.status.label)
                Text(task.title).lineLimit(1)
                Spacer()
                Text(task.id).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10).padding(.vertical, 9)
            .background(hovering ? Color.primary.opacity(0.05) : .clear, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).padding(.horizontal, -10)
        .onHover { hovering = $0 }
    }
}

struct Composer: View {
    @Bindable var model: AppModel
    @Local private var height: CGFloat = 66

    var body: some View {
        let ready = !model.composeImages.isEmpty || !model.composeText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        VStack(alignment: .leading, spacing: 10) {
            if !model.composeImages.isEmpty { ImageStrip(images: $model.composeImages) }
            ComposerText(text: $model.composeText, height: $height, addImages: { model.composeImages += $0 }) { model.send() }
                .frame(height: min(max(height, 66), 280))
                .overlay(alignment: .topLeading) {
                    if model.composeText.isEmpty {
                        Text("Describe the task. An agent will name it and work out the details.")
                            .font(.system(size: 15)).foregroundStyle(.tertiary).allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
            if !model.composeFolders.isEmpty {
                FlowLayout {
                    ForEach(model.composeFolders, id: \.self) { path in
                        Button { model.composeFolders.removeAll { $0 == path } } label: {
                            HStack(spacing: 5) { Image(systemName: "folder"); Text((path as NSString).lastPathComponent); Image(systemName: "xmark").font(.caption2) }
                                .font(.caption).padding(.horizontal, 9).padding(.vertical, 5)
                                .background(Color.primary.opacity(0.06), in: Capsule())
                        }.buttonStyle(.plain).help("Remove \(path)")
                    }
                }
            }
            HStack(spacing: 8) {
                Menu {
                    Button("Attach Files…") { model.attachToNewTask(chooseFiles()) }
                    Button("Add Code Folder…") { model.composeFolders += chooseFolders().filter { !model.composeFolders.contains($0) } }
                } label: {
                    Image(systemName: "plus").font(.system(size: 14, weight: .medium)).frame(width: 28, height: 28).background(Color.primary.opacity(0.06), in: Circle()).contentShape(Circle())
                }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help("Attach files or add a code folder").accessibilityLabel("Attach files or add a code folder")
                Menu {
                    Picker("Project", selection: Binding(get: { model.composeProject }, set: { model.setComposeProject($0) })) {
                        Text("No project").tag("")
                        ForEach(model.projects, id: \.self) { Text($0).tag($0) }
                    }.pickerStyle(.inline).labelsHidden()
                    Button("New Project…") { model.projectForm = Project(name: "") }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "folder"); Text(model.composeProject.isEmpty ? "No project" : model.composeProject).lineLimit(1)
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                    }
                    .font(.callout).padding(.horizontal, 11).frame(height: 28).background(Color.primary.opacity(0.06), in: Capsule())
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help("Choose a project")
                Menu {
                    Picker("Planning", selection: $model.composeMode) {
                        ForEach(PlanMode.allCases, id: \.self) { m in VStack { Text(m.label); Text(m.help) }.tag(m) }
                    }.pickerStyle(.inline).labelsHidden()
                } label: {
                    HStack(spacing: 6) {
                        Text(model.composeMode.label); Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                    }
                    .font(.callout).foregroundStyle(.secondary).padding(.horizontal, 8).frame(height: 28)
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help(model.composeMode.help)
                Spacer()
                Button { model.send() } label: {
                    Image(systemName: "arrow.up").font(.system(size: 14, weight: .bold)).foregroundStyle(.white).frame(width: 30, height: 30)
                        .background(Color.accentColor.opacity(ready ? 1 : 0.35), in: Circle())
                }.buttonStyle(.plain).disabled(!ready).help("Create task (Return)").accessibilityLabel("Create task")
            }
        }
        .padding(14)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 20))
        .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(Color.primary.opacity(0.14)) }
        .shadow(color: .black.opacity(0.07), radius: 12, y: 4)
    }
}

@MainActor func chooseFiles() -> [URL] {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = false; panel.canChooseFiles = true; panel.allowsMultipleSelection = true; panel.prompt = "Attach"
    return panel.runModal() == .OK ? panel.urls : []
}

@MainActor func chooseFolders() -> [String] {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = true; panel.prompt = "Add"
    return panel.runModal() == .OK ? panel.urls.map(\.path) : []
}

/// A growing text box. Return sends and Shift-Return adds a line; Return while composing Bangla only confirms the word.
struct ComposerText: NSViewRepresentable {
    @Binding var text: String
    @Binding var height: CGFloat
    var size: CGFloat = 15
    var focus = true
    var label = "Describe the task"
    var addImages: ([ImageData]) -> Void = { _ in }
    let send: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let (scroll, view) = PasteTextView.make()
        scroll.drawsBackground = false; scroll.autohidesScrollers = true
        view.drawsBackground = false
        view.font = .systemFont(ofSize: size)
        view.textContainerInset = .zero; view.textContainer?.lineFragmentPadding = 0
        view.delegate = context.coordinator
        view.string = text
        view.setAccessibilityLabel(label)
        let coordinator = context.coordinator
        view.onImages = { coordinator.parent.addImages($0) }
        DispatchQueue.main.async { if focus { view.window?.makeFirstResponder(view) }; context.coordinator.measure(view) }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        let view = scroll.documentView as! NSTextView
        if view.string != text, !view.hasMarkedText() {
            view.string = text
            DispatchQueue.main.async { context.coordinator.measure(view) }
        }
    }

    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ComposerText
        init(_ p: ComposerText) { parent = p }

        func measure(_ view: NSTextView) {
            guard let layout = view.layoutManager, let box = view.textContainer else { return }
            layout.ensureLayout(for: box)
            let h = ceil(layout.usedRect(for: box).height) + 4
            if abs(h - parent.height) > 0.5 { parent.height = h }
        }
        func textDidChange(_ n: Notification) {
            guard let view = n.object as? NSTextView else { return }
            parent.text = view.string
            measure(view)
        }
        func textView(_ view: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard selector == #selector(NSResponder.insertNewline(_:)) else { return false }
            if NSApp.currentEvent?.modifierFlags.contains(.shift) == true { view.insertNewlineIgnoringFieldEditor(nil) } else { parent.send() }
            return true
        }
    }
}

struct ProjectForm: View {
    let model: AppModel
    private let old: String
    @Local private var project: Project
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss

    init(model: AppModel, project: Project) { self.model = model; old = project.name; _project = Local(wrappedValue: project) }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(old.isEmpty ? "Create a project" : "Edit project").font(.system(size: 24, weight: .medium, design: .serif))
            field("What are you working on?") {
                TextField("Name your project", text: $project.name).focused($focused).onSubmit(save)
            }
            field("What are you trying to achieve?") {
                TextField("Goals, background, and anything agents should know (optional)", text: $project.details, axis: .vertical).lineLimit(4...8)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("Code folders").font(.callout.weight(.medium)).foregroundStyle(.secondary)
                ForEach(project.folders, id: \.self) { path in
                    HStack {
                        Image(systemName: "folder").foregroundStyle(.secondary)
                        Text((path as NSString).abbreviatingWithTildeInPath).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button { project.folders.removeAll { $0 == path } } label: { Image(systemName: "xmark").foregroundStyle(.secondary) }.buttonStyle(.plain).accessibilityLabel("Remove \(path)")
                    }
                }
                Button("Add Folder…") { project.folders += chooseFolders().filter { !project.folders.contains($0) } }
                Text("Every new task in this project links to these.").font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(old.isEmpty ? "Create Project" : "Save", action: save).buttonStyle(.borderedProminent)
                    .disabled(project.name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(26).frame(width: 500)
        .onAppear { focused = true }
    }

    private func field<V: View>(_ label: String, @ViewBuilder content: () -> V) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(label).font(.callout.weight(.medium)).foregroundStyle(.secondary)
            content().textFieldStyle(.plain).font(.system(size: 14)).padding(11)
                .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.18)) }
                .accessibilityLabel(label)
        }
    }
    private func save() { if !project.name.trimmingCharacters(in: .whitespaces).isEmpty, model.saveProject(project, old: old) { dismiss() } }
}
