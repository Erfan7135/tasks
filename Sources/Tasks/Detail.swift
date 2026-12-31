import SwiftUI
import TaskCore

struct TaskDetail: View {
    @Bindable var model: AppModel
    let task: TaskItem

    var body: some View {
        VStack(spacing: 0) {
            TaskHeader(model: model, task: task)
            if task.status == .needsYou, task.problem == nil { NeedsYouBar(model: model, task: task).id(task.id) }
            Divider()
            HSplitView {
                SidePanel(model: model, task: task).frame(minWidth: 190, idealWidth: 270, maxWidth: 330, maxHeight: .infinity)
                content.frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu { PromptButtons(model: model, task: task) } label: { Label("Copy Agent Prompt", systemImage: "sparkles") } primaryAction: { model.copyPrompt(task) }
                    .help("Copy the “\(model.store.roles(for: task)[0].label(for: task))” prompt (⇧⌘C). Use the arrow for other roles.")
            }
        }
    }

    @ViewBuilder private var content: some View {
        if case .change(let path) = model.pane {
            VStack(spacing: 0) {
                bar(path, "Not committed yet")
                DiffView(files: model.changes.filter { $0.path == path })
            }
        } else if case .commit(let c) = model.pane {
            VStack(spacing: 0) {
                bar(c.subject, "\(c.hash) · \(c.author)" + (c.date.map { " · " + $0.formatted(date: .abbreviated, time: .shortened) } ?? ""))
                if let files = model.commitFiles { DiffView(files: files) } else { ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity) }
            }
        } else if let d = model.document {
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Text(d.url.lastPathComponent).font(.callout.weight(.medium)).lineLimit(1)
                    if d.isDirty { Text("Edited").font(.caption).foregroundStyle(.secondary) }
                    Spacer()
                    if isMarkdown(d) {
                        Picker("View", selection: $model.preview) { Text("Preview").tag(true); Text("Edit").tag(false) }
                            .pickerStyle(.segmented).labelsHidden().fixedSize().controlSize(.small).help("Switch between preview and editing (⇧⌘V)")
                    }
                    if d.isDirty || !showsPreview(d) { Button("Save") { model.save() }.controlSize(.small).disabled(!d.isDirty).help("Save (⌘S)") }
                }
                .padding(.horizontal, 16).padding(.vertical, 7)
                Divider()
                if d.conflict != nil { conflict(d) }
                if TaskStore.imageTypes.contains(d.url.pathExtension.lowercased()), let image = NSImage(contentsOf: d.url) {
                    Image(nsImage: image).resizable().scaledToFit().frame(maxWidth: image.size.width, maxHeight: image.size.height)
                        .padding(16).frame(maxWidth: .infinity, maxHeight: .infinity).accessibilityLabel(d.url.lastPathComponent)
                } else if let problem = d.problem { ContentUnavailableView(problem, systemImage: "doc.questionmark") }
                else if showsPreview(d) { MarkdownView(model: model, text: d.text, file: d.url).id(d.url) }
                else { EditorView(document: d) { model.attach($0, to: d) } }
            }
        } else { ContentUnavailableView("Select a file", systemImage: "doc.text") }
    }

    private func isMarkdown(_ d: Document) -> Bool { d.problem == nil && d.url.pathExtension.lowercased() == "md" }
    /// An empty file opens in the editor, since there is nothing to preview.
    private func showsPreview(_ d: Document) -> Bool { model.preview && isMarkdown(d) && !(d.saved.isEmpty && !d.isDirty) }

    private func bar(_ title: String, _ detail: String) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(title).font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle).help(title)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
            }.padding(.horizontal, 16).padding(.vertical, 8)
            Divider()
        }
    }

    private func conflict(_ d: Document) -> some View {
        HStack {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
            Text("This file changed on disk while you were editing.")
            Spacer()
            Button("Use Disk Version") { if let s = d.conflict { d.replace(s) } }
            Button("Keep Mine") { model.save(overwrite: true) }
        }
        .controlSize(.small)
        .padding(.horizontal, 16).padding(.vertical, 8)
        .background(Color.yellow.opacity(0.12))
    }
}

struct TaskHeader: View {
    let model: AppModel
    let task: TaskItem
    @Local private var addingTag = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(task.title).font(.title2.weight(.semibold)).lineLimit(2).textSelection(.enabled)
                CopyButton(help: "Copy task name") { task.name }
                Spacer()
                Menu { TaskActions(model: model, task: task) } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .help("More actions").accessibilityLabel("More actions")
            }
            FlowLayout(spacing: 8) {
                Text(task.id).font(.callout.monospacedDigit()).foregroundStyle(.secondary).padding(.vertical, 3)
                chip(task.status.label, task.status.symbol, task.status.color) {
                    Picker("Status", selection: Binding(get: { task.status }, set: { model.setStatus($0, task) })) {
                        ForEach(TaskStatus.allCases, id: \.self) { Label($0.label, systemImage: $0.symbol).tag($0) }
                    }.pickerStyle(.inline).labelsHidden()
                }
                chip(task.priority.rawValue, "flag.fill", task.priority.color) {
                    Picker("Priority", selection: Binding(get: { task.priority }, set: { model.setPriority($0, task) })) {
                        ForEach(TaskPriority.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.inline).labelsHidden()
                }
                chip(task.project.isEmpty ? "No project" : task.project, "folder", .secondary) {
                    Picker("Project", selection: Binding(get: { task.project }, set: { model.setProject($0, task) })) {
                        Text("No project").tag("")
                        ForEach(model.projects, id: \.self) { Text($0).tag($0) }
                    }.pickerStyle(.inline).labelsHidden()
                }
                ForEach(task.tags, id: \.self) { tag in
                    Button { if model.tagFilter.contains(tag) { model.tagFilter.remove(tag) } else { model.tagFilter.insert(tag) } } label: {
                        TagPill(tag: tag, selected: model.tagFilter.contains(tag)).padding(.vertical, 3)
                    }
                    .buttonStyle(.plain)
                    .help("Filter by #\(tag). Right-click to remove.")
                    .contextMenu { Button("Remove Tag") { model.removeTag(tag, task) } }
                }
                Button { addingTag = true } label: { Label("Tag", systemImage: "plus").font(.caption).foregroundStyle(.secondary).padding(.vertical, 5) }
                    .buttonStyle(.plain)
                    .help("Add or remove tags")
                    .popover(isPresented: $addingTag, arrowEdge: .bottom) { TagForm(model: model, id: task.id) }
            }
            if task.isNamed, task.progress.total > 0 {
                HStack(spacing: 10) {
                    ProgressView(value: Double(task.progress.done), total: Double(task.progress.total)).frame(width: 130).tint(task.status.color)
                        .accessibilityLabel("Steps done")
                    Text("\(task.progress.done) of \(task.progress.total)").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                    if task.status != .done, !task.progress.next.isEmpty {
                        Text("Next: \(task.progress.next)").font(.callout).lineLimit(1).truncationMode(.tail).help(task.progress.next)
                    }
                }
            }
            if !task.isNamed && task.problem == nil && task.status != .needsYou {
                HStack(spacing: 10) {
                    Image(systemName: "sparkles").foregroundStyle(Color.accentColor)
                    Text("An agent will name this task and fill in the details when it starts.").font(.callout)
                    Spacer(minLength: 8)
                    Button("Copy Agent Prompt") { model.copyPrompt(task) }.controlSize(.small)
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            }
            if task.status == .ready, task.problem == nil {
                HStack(spacing: 10) {
                    Image(systemName: TaskStatus.ready.symbol).foregroundStyle(TaskStatus.ready.color)
                    Text("The plan is approved. Hand it to an agent to build.").font(.callout)
                    Spacer(minLength: 8)
                    Button("Copy Implement Prompt") { model.copyPrompt(task, .work) }.controlSize(.small)
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(TaskStatus.ready.color.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            }
            if let problem = task.problem {
                Label("\(problem). Fix it in the editor; the app won't change this file.", systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(.orange)
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 14)
    }

    private func chip<M: View>(_ text: String, _ symbol: String, _ color: Color, @ViewBuilder menu: () -> M) -> some View {
        Menu(content: menu) {
            HStack(spacing: 5) { Image(systemName: symbol).foregroundStyle(color).font(.caption); Text(text).font(.callout) }
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .padding(.horizontal, 9).padding(.vertical, 3)
        .background(Color.primary.opacity(0.06), in: Capsule())
        .fixedSize()
        .disabled(task.problem != nil)
    }
}

/// Shown when an agent is waiting: approve a plan, answer, or finish a review.
struct NeedsYouBar: View {
    let model: AppModel
    let task: TaskItem
    @Local private var text = ""
    @Local private var height: CGFloat = 20
    @Local private var images: [ImageData] = []

    var body: some View {
        let hasPlan = task.waiting == .plan && model.store.hasPlan(task)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "hand.raised.fill").foregroundStyle(TaskStatus.needsYou.color)
                Text(title(hasPlan)).font(.callout.weight(.medium))
                Spacer(minLength: 8)
                switch task.waiting {
                case .plan:
                    if hasPlan {
                        Button("Open Plan") { model.openPlan(task) }
                        Button("Approve Plan") { model.approvePlan(task) }.buttonStyle(.borderedProminent)
                    }
                case .review: Button("Mark Done") { model.setStatus(.done, task) }.buttonStyle(.borderedProminent)
                default: Button("Open Blockers") { model.openFile(task.folder.appendingPathComponent("BLOCKERS.md")) }
                }
            }
            if !images.isEmpty { ImageStrip(images: $images) }
            HStack(alignment: .bottom, spacing: 8) {
                ComposerText(text: $text, height: $height, size: 13, focus: false, label: prompt, addImages: { images += $0 }, send: send)
                    .frame(height: min(max(height, 20), 110)).padding(.vertical, 2)
                    .overlay(alignment: .topLeading) {
                        if text.isEmpty { Text(prompt).font(.system(size: 13)).foregroundStyle(.tertiary).padding(.top, 2).allowsHitTesting(false).accessibilityHidden(true) }
                    }
                Button(action: send) { Image(systemName: "arrow.up").font(.system(size: 11, weight: .bold)).foregroundStyle(.white).frame(width: 22, height: 22).background(Color.accentColor.opacity(empty ? 0.35 : 1), in: Circle()) }
                    .buttonStyle(.plain).disabled(empty).help("Save reply and copy the agent prompt").accessibilityLabel("Send reply")
            }
            .padding(.leading, 12).padding(.trailing, 6).padding(.vertical, 5)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.12)) }
        }
        .controlSize(.small)
        .padding(12)
        .background(TaskStatus.needsYou.color.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal, 20).padding(.bottom, 14)
    }

    private var empty: Bool { images.isEmpty && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var prompt: String { task.waiting == .plan ? "Ask for changes or answer its questions" : task.waiting == .review ? "Ask for changes" : "Write your answer" }
    private func title(_ hasPlan: Bool) -> String {
        switch task.waiting {
        case .plan: hasPlan ? "The plan is ready for your approval." : "The agent is waiting on a plan, but there is no PLAN.md yet."
        case .review: "The work is ready for your review."
        case .answer: "The agent has a question for you."
        case nil: "The agent needs something from you."
        }
    }
    private func send() { if !empty, model.reply(text, images: images, to: task) { text = ""; images = [] } }
}

struct TagForm: View {
    let model: AppModel
    let id: String
    @Local private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        if let task = model.tasks.first(where: { $0.id == id }) {
            let suggestions = model.allTags.filter { !task.tags.contains($0) && (text.isEmpty || $0.contains(TaskStore.cleanTag(text))) }.prefix(12)
            VStack(alignment: .leading, spacing: 10) {
                TextField("Add a tag and press Return", text: $text)
                    .textFieldStyle(.roundedBorder).focused($focused)
                    .onSubmit { model.addTag(text, task); text = ""; focused = true }
                if !task.tags.isEmpty {
                    FlowLayout {
                        ForEach(task.tags, id: \.self) { tag in
                            Button { model.removeTag(tag, task) } label: {
                                HStack(spacing: 3) { TagPill(tag: tag, selected: true); Image(systemName: "xmark").font(.caption2).foregroundStyle(.secondary) }
                            }.buttonStyle(.plain).accessibilityLabel("Remove tag \(tag)")
                        }
                    }
                }
                if !suggestions.isEmpty {
                    Text("Used in other tasks").font(.caption).foregroundStyle(.secondary)
                    FlowLayout { ForEach(suggestions, id: \.self) { tag in Button { model.addTag(tag, task); text = "" } label: { TagPill(tag: tag) }.buttonStyle(.plain) } }
                }
            }
            .padding(14).frame(width: 260).onAppear { focused = true }
        }
    }
}
