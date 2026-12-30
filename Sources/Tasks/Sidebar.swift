import SwiftUI
import TaskCore

struct Sidebar: View {
    @Bindable var model: AppModel
    @FocusState private var searching: Bool

    var body: some View {
        let groups = model.groups
        List(selection: Binding(get: { model.selection }, set: { model.select($0) })) {
            ForEach(groups) { group in
                Section(isExpanded: Binding(
                    get: { !model.collapsed.contains(group.id) || !model.search.isEmpty },
                    set: { if $0 { model.collapsed.remove(group.id) } else { model.collapsed.insert(group.id) } }
                )) {
                    ForEach(group.tasks) { TaskRow(model: model, task: $0).tag($0.id) }
                } header: { header(group) }
            }
        }
        .listStyle(.sidebar)
        .overlay { if groups.isEmpty && !model.isSearchingNotes { empty } }
        .safeAreaInset(edge: .top, spacing: 0) { filters }
        .onChange(of: model.focusSearch) { if model.focusSearch { searching = true; model.focusSearch = false } }
    }

    private func header(_ group: ProjectGroup) -> some View {
        HStack(spacing: 6) {
            if group.needsYou {
                Text(group.title).foregroundStyle(TaskStatus.needsYou.color)
                Text("\(group.tasks.count)").foregroundStyle(.tertiary).monospacedDigit()
                Spacer()
            } else {
            Button { model.compose(in: group.name) } label: {
                HStack(spacing: 6) {
                    Text(group.title).lineLimit(1)
                    Text("\(group.tasks.count)").foregroundStyle(.tertiary).monospacedDigit()
                    Spacer()
                }.contentShape(Rectangle())
            }
            .buttonStyle(.plain).help("Open \(group.title)")
            Button { model.compose(in: group.name) } label: { Image(systemName: "plus").frame(width: 18, height: 18).contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .help("New task in \(group.title)")
                .accessibilityLabel("New task in \(group.title)")
            }
        }
        .contentShape(Rectangle())
        .contextMenu {
            if !group.needsYou { Button("Show Only This Project") { model.projectFilter = group.name } }
            if !group.name.isEmpty { 
                Button("Edit Project…") { model.editProject(group.name) }
                Divider()
                Button("Delete Project…", role: .destructive) { model.askToDeleteProject(group.name) }
            }
        }
    }

    private var filters: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(spacing: 2) {
                action("New task", "square.and.pencil", on: model.selection == nil) { model.compose(in: model.selected?.project ?? model.composeProject) }
                action("New project", "folder.badge.plus") { model.projectForm = Project(name: "") }
            }
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search tasks, #tags, notes", text: $model.search).textFieldStyle(.plain).focused($searching)
                    .onExitCommand { model.search = "" }
                if !model.search.isEmpty {
                    Button { model.search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                        .buttonStyle(.plain).accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(Color.primary.opacity(0.07), in: Capsule())
            HStack(spacing: 6) {
                Menu {
                    Picker("Project", selection: $model.projectFilter) {
                        Text("All projects").tag(String?.none)
                        ForEach(model.projects, id: \.self) { Text($0).tag(String?.some($0)) }
                        Text("No project").tag(String?.some(""))
                    }.pickerStyle(.inline).labelsHidden()
                } label: { pill(model.projectFilter.map { $0.isEmpty ? "No project" : $0 } ?? "All projects", on: model.projectFilter != nil) }
                Menu {
                    Picker("Status", selection: $model.statusFilter) {
                        ForEach(StatusFilter.options, id: \.self) { Text($0.label).tag($0) }
                    }.pickerStyle(.inline).labelsHidden()
                } label: { pill(model.statusFilter.label, on: model.statusFilter != .all) }
                Menu {
                    if model.allTags.isEmpty { Text("No tags yet") }
                    ForEach(model.allTags, id: \.self) { tag in
                        Toggle("#\(tag)", isOn: Binding(get: { model.tagFilter.contains(tag) }, set: { on in toggle(tag, on) }))
                    }
                } label: { pill("Tags", on: !model.tagFilter.isEmpty) }
                    .help("Filter by tag").accessibilityLabel("Filter by tag")
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
            if model.isFiltering {
                FlowLayout {
                    ForEach(model.tagFilter.sorted(), id: \.self) { tag in
                        Button { toggle(tag, false) } label: { TagPill(tag: tag, selected: true) }.buttonStyle(.plain).help("Remove tag filter")
                    }
                    Button("Clear filters") { model.clearFilters() }.buttonStyle(.link).font(.caption)
                }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func action(_ title: String, _ symbol: String, on: Bool = false, run: @escaping () -> Void) -> some View {
        Button(action: run) {
            HStack(spacing: 8) { Image(systemName: symbol).frame(width: 18); Text(title); Spacer() }
                .padding(.horizontal, 8).padding(.vertical, 6)
                .background(on ? Color.primary.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func pill(_ text: String, on: Bool) -> some View {
        HStack(spacing: 4) { Text(text).lineLimit(1); Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold)) }
            .font(.caption.weight(.medium))
            .foregroundStyle(on ? Color.accentColor : Color.secondary)
            .padding(.horizontal, 9).padding(.vertical, 4)
            .background(on ? Color.accentColor.opacity(0.15) : Color.primary.opacity(0.06), in: Capsule())
    }

    private func toggle(_ tag: String, _ on: Bool) { if on { model.tagFilter.insert(tag) } else { model.tagFilter.remove(tag) } }

    @ViewBuilder private var empty: some View {
        if model.isFiltering {
            ContentUnavailableView("No matching tasks", systemImage: "magnifyingglass", description: Text("Try a different search or clear the filters."))
        } else {
            ContentUnavailableView("No tasks yet", systemImage: "checklist", description: Text("Press ⌘N to create one."))
        }
    }
}

struct TaskRow: View {
    let model: AppModel
    let task: TaskItem
    @Local private var hovering = false
    @Environment(\.backgroundProminence) private var prominence

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: task.status.symbol)
                .foregroundStyle(prominence == .increased ? Color.white : task.status.color)
                .font(.system(size: 12))
                .padding(.top, 2)
                .help(task.status.label).accessibilityLabel(task.status.label)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(task.title).lineLimit(1).foregroundStyle(task.status == .done ? .secondary : .primary)
                    if model.dirty.contains(task.id) {
                        Circle().fill(Color.accentColor).frame(width: 6, height: 6).help("This task's notes have changes that are not committed yet").accessibilityLabel("Uncommitted changes")
                    }
                    if let problem = task.problem {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow).help(problem).accessibilityLabel(problem)
                    }
                }
                HStack(spacing: 5) {
                    Text(task.id).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    if task.priority == .p0 || task.priority == .p1 { PriorityBadge(priority: task.priority) }
                    ForEach(task.tags.prefix(2), id: \.self) { TagPill(tag: $0) }
                    if task.tags.count > 2 { Text("+\(task.tags.count - 2)").font(.caption).foregroundStyle(.tertiary) }
                }
                if model.noteMatches[task.id] == nil, task.isNamed, task.status != .done, task.progress.total > 0 {
                    HStack(spacing: 5) {
                        Text("\(task.progress.done)/\(task.progress.total)").monospacedDigit().fontWeight(.medium)
                            .accessibilityLabel("\(task.progress.done) of \(task.progress.total) steps done")
                        Text(task.progress.next).lineLimit(1)
                    }.font(.caption).foregroundStyle(.secondary).help(task.progress.next)
                }
                if let match = model.noteMatches[task.id] {
                    Text("\(match.file): \(match.line)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            CopyButton(help: "Copy task name") { task.name }.opacity(hovering ? 1 : 0)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .contextMenu { TaskActions(model: model, task: task) }
    }
}
