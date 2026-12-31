import SwiftUI
import TaskCore

struct CopyButton: View {
    let help: String
    let text: () -> String
    @Local private var copied = false

    var body: some View {
        Button {
            copyText(text())
            copied = true
            Task { try? await Task.sleep(for: .seconds(1.2)); copied = false }
        } label: {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                .foregroundStyle(copied ? Color.green : Color.secondary)
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(copied ? "Copied" : help)
        .accessibilityLabel(copied ? "Copied" : help)
    }
}

struct TagPill: View {
    let tag: String
    var selected = false
    var body: some View {
        Text("#\(tag)")
            .font(.caption)
            .lineLimit(1)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .foregroundStyle(selected ? Color.white : Color.secondary)
            .background(selected ? Color.accentColor : Color.primary.opacity(0.07), in: Capsule())
    }
}

struct PriorityBadge: View {
    let priority: TaskPriority
    var body: some View {
        Text(priority.rawValue)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 5).padding(.vertical, 1.5)
            .foregroundStyle(priority.color)
            .background(priority.color.opacity(0.13), in: RoundedRectangle(cornerRadius: 4))
    }
}

/// Lays children out left to right and wraps to new lines.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    private func place(_ width: CGFloat, _ views: Subviews) -> (points: [CGPoint], size: CGSize) {
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, widest: CGFloat = 0, points: [CGPoint] = []
        for v in views {
            let s = v.sizeThatFits(.unspecified)
            if x > 0, x + s.width > width { x = 0; y += row + spacing; row = 0 }
            points.append(CGPoint(x: x, y: y))
            x += s.width + spacing; row = max(row, s.height); widest = max(widest, x - spacing)
        }
        return (points, CGSize(width: widest, height: y + row))
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { place(proposal.width ?? .infinity, subviews).size }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (v, p) in zip(subviews, place(b.width, subviews).points) { v.place(at: CGPoint(x: b.minX + p.x, y: b.minY + p.y), proposal: .unspecified) }
    }
}

/// Everything you can do to a task, shared by the row's right-click menu and the header.
struct TaskActions: View {
    let model: AppModel
    let task: TaskItem

    var body: some View {
        Button("Copy Task Name") { copyText(task.name) }
        Button("Copy ID and Path") { copyText("\(task.id) (\(task.folder.path))") }
        PromptMenu(model: model, task: task)
        Divider()
        Picker("Status", selection: Binding(get: { task.status }, set: { model.setStatus($0, task) })) {
            ForEach(TaskStatus.allCases, id: \.self) { Text($0.label).tag($0) }
        }
        Picker("Priority", selection: Binding(get: { task.priority }, set: { model.setPriority($0, task) })) {
            ForEach(TaskPriority.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
        ProjectPicker(model: model, task: task)
        Picker("Planning", selection: Binding(get: { task.mode }, set: { model.setMode($0, task) })) {
            ForEach(PlanMode.allCases, id: \.self) { Text($0.label).tag($0) }
        }
        Divider()
        Button("Rename…") { model.renameTask(task) }
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([task.folder]) }
        Button(task.archived ? "Unarchive" : "Archive") { model.setArchived(!task.archived, task) }
        Divider()
        Button("Delete Task…", role: .destructive) { model.askToDelete(task) }
    }
}

/// One prompt for each role that fits the task now, likeliest first.
struct PromptButtons: View {
    let model: AppModel
    let task: TaskItem
    var body: some View {
        ForEach(model.store.roles(for: task), id: \.self) { role in Button(role.label(for: task)) { model.copyPrompt(task, role) } }
    }
}

struct PromptMenu: View {
    let model: AppModel
    let task: TaskItem
    var body: some View { Menu("Copy Agent Prompt") { PromptButtons(model: model, task: task) } }
}

struct ProjectPicker: View {
    let model: AppModel
    let task: TaskItem
    var body: some View {
        Menu("Project") {
            Picker("Project", selection: Binding(get: { task.project }, set: { model.setProject($0, task) })) {
                Text("No project").tag("")
                ForEach(model.projects, id: \.self) { Text($0).tag($0) }
            }.pickerStyle(.inline).labelsHidden()
        }
    }
}
