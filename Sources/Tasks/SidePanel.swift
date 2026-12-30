import SwiftUI
import TaskCore

/// The middle column: Explorer, Changes, and History, each collapsible.
struct SidePanel: View {
    @Bindable var model: AppModel
    let task: TaskItem
    @FocusState private var writing: Bool

    /// Heights when the current drag began.
    @Local private var dragStart: [PanelSection: CGFloat]?

    var body: some View {
        GeometryReader { space in
            let open = PanelLayout.order.filter(isOpen)
            let heights = PanelLayout.heights(open: open, chosen: model.sectionHeights, automatic: automatic, available: space.size.height - 3 * 32 - 2)
            VStack(spacing: 0) {
                header(.explorer) {
                    Menu {
                        Button("New File…") { model.newFile(in: task.folder, isFolder: false) }
                        Button("New Folder…") { model.newFile(in: task.folder, isFolder: true) }
                    } label: { Image(systemName: "plus") }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("New file or folder").accessibilityLabel("New file or folder")
                }
                if let h = heights[.explorer] { FileList(model: model).frame(height: h) }
                divider(above: .changes, open, heights)
                header(.changes, count: model.changes.count) { EmptyView() }
                if let h = heights[.changes] { changes.frame(height: h, alignment: .top).clipped() }
                divider(above: .history, open, heights)
                header(.history) { EmptyView() }
                if let h = heights[.history] { history.frame(height: h) }
                Spacer(minLength: 0)
            }
        }
        .onChange(of: model.focusCommit, initial: true) { if model.focusCommit { writing = true; model.focusCommit = false } }
    }

    /// Heights that fit the content, used until a divider is dragged.
    private var automatic: [PanelSection: CGFloat] {
        let row = PanelRow<EmptyView>.height
        return [.changes: 84 + (model.changes.isEmpty ? 26 : min(CGFloat(model.changes.count) * row, 180) + 10),
                .history: CGFloat(model.history.count) * row + (model.hasMoreHistory ? 44 : 14)]
    }

    @ViewBuilder private func divider(above section: PanelSection, _ open: [PanelSection], _ heights: [PanelSection: CGFloat]) -> some View {
        let sides = PanelLayout.neighbors(of: section, open: open)
        Divider().overlay {
            if let sides {
                Color.clear.frame(height: 11).contentShape(Rectangle())
                    .pointerStyle(.rowResize)
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                        .onChanged { g in
                            let start = dragStart ?? heights
                            if dragStart == nil { dragStart = start }
                            model.resizeSections(PanelLayout.drag(start, above: sides.above, below: sides.below, by: g.translation.height))
                        }
                        .onEnded { _ in dragStart = nil; model.saveSectionHeights() })
                    .simultaneousGesture(TapGesture(count: 2).onEnded { model.resetSectionHeights() })
                    .help("Drag to resize. Double-click to reset.")
                    .accessibilityHidden(true)
            }
        }
        .zIndex(1)
    }

    private func isOpen(_ s: PanelSection) -> Bool { !model.closedSections.contains(s.rawValue) }

    private func header<V: View>(_ s: PanelSection, count: Int = 0, @ViewBuilder trailing: () -> V) -> some View {
        HStack(spacing: 6) {
            Button {
                if isOpen(s) { model.closedSections.insert(s.rawValue) } else { model.closedSections.remove(s.rawValue) }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isOpen(s) ? 90 : 0)).frame(width: 12)
                    Text(s.rawValue).font(.callout.weight(.semibold))
                    Spacer(minLength: 0)
                    if count > 0 {
                        Text("\(count)").font(.caption2.weight(.semibold).monospacedDigit()).padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Color.primary.opacity(0.1), in: Capsule())
                    }
                }.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(s.rawValue), \(isOpen(s) ? "expanded" : "collapsed")")
            trailing()
        }
        .padding(.horizontal, 10).frame(height: 32)
    }

    // MARK: Changes

    private var canCommit: Bool { !model.changes.isEmpty || model.document?.isDirty == true }

    private var changes: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Message (optional)", text: $model.commitMessage).textFieldStyle(.plain).focused($writing)
                .onSubmit { if canCommit { model.commit() } }
                .padding(.horizontal, 9).padding(.vertical, 6)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 7))
                .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(writing ? Color.accentColor : Color.primary.opacity(0.15)) }
                .padding(.horizontal, 10)
            Button { model.commit() } label: { Label("Commit", systemImage: "checkmark").frame(maxWidth: .infinity) }
                .buttonStyle(.borderedProminent).disabled(!canCommit).padding(.horizontal, 10)
                .help("Commit all changes in this task's notes. Your code repos are not touched.")
            if model.changes.isEmpty {
                Text("Everything is committed.").font(.caption).foregroundStyle(.secondary).padding(.horizontal, 12)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(model.changes, id: \.path) { f in
                            PanelRow(selected: model.pane == .change(f.path)) { model.showChange(f.path) } content: {
                                let path = f.path as NSString
                                Text(path.lastPathComponent).strikethrough(f.change == .deleted).lineLimit(1)
                                Text(path.deletingLastPathComponent).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                                Spacer(minLength: 4)
                                ChangeMark(change: f.change)
                            }.help(f.path)
                        }
                    }
                }
            }
        }
        .padding(.bottom, 10)
    }

    // MARK: History

    private var history: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(model.history) { c in
                    PanelRow(selected: model.pane == .commit(c)) { model.showCommit(c) } content: {
                        ZStack {
                            Rectangle().fill(Color.accentColor.opacity(0.35)).frame(width: 1.5)
                                .padding(.top, c.id == model.history.first?.id ? PanelRow<EmptyView>.height / 2 : 0)
                                .padding(.bottom, c.id == model.history.last?.id && !model.hasMoreHistory ? PanelRow<EmptyView>.height / 2 : 0)
                            Circle().fill(c.id == model.history.first?.id ? Color(nsColor: .textBackgroundColor) : Color.accentColor)
                                .overlay { Circle().strokeBorder(Color.accentColor, lineWidth: 2) }.frame(width: 9, height: 9)
                        }.frame(width: 12)
                        Text(c.subject).lineLimit(1)
                        Spacer(minLength: 4)
                        if let date = c.date { Text(date, format: .relative(presentation: .numeric, unitsStyle: .narrow)).font(.caption).foregroundStyle(.secondary).lineLimit(1).layoutPriority(1) }
                    }
                    .help("\(c.subject)\n\(c.hash) · \(c.author)")
                    .contextMenu { Button("Copy Commit Hash") { copyText(c.id) }; Button("Copy Message") { copyText(c.subject) } }
                }
                if model.hasMoreHistory { Button("Show older commits") { model.loadMoreHistory() }.buttonStyle(.link).font(.caption).padding(8) }
            }.padding(.bottom, 6)
        }
    }
}

struct PanelRow<Content: View>: View {
    static var height: CGFloat { 25 }
    let selected: Bool
    let action: () -> Void
    @ViewBuilder let content: () -> Content
    @Local private var hovering = false

    init(selected: Bool, action: @escaping () -> Void, @ViewBuilder content: @escaping () -> Content) {
        self.selected = selected; self.action = action; self.content = content
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6, content: content)
                .padding(.horizontal, 8).frame(height: Self.height)
                .background(Color.primary.opacity(selected ? 0.12 : hovering ? 0.05 : 0), in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).padding(.horizontal, 6)
        .onHover { hovering = $0 }
    }
}

struct FileList: View {
    let model: AppModel

    var body: some View {
        let changed = Dictionary(model.changes.map { ($0.path, $0.change) }, uniquingKeysWith: { a, _ in a })
        List(selection: Binding(get: { model.pane == .file ? model.document?.url.path : nil }, set: { path in
            if let path, let node = find(path, model.files), node.children == nil { model.openFile(node.url) }
        })) {
            OutlineGroup(model.files, children: \.children) { node in
                row(node, changed).tag(node.id).listRowSeparator(.hidden).contextMenu { menu(node) }
            }
        }
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
    }

    private func find(_ path: String, _ nodes: [FileNode]) -> FileNode? {
        for n in nodes { if n.id == path { return n }; if let c = n.children, let f = find(path, c) { return f } }
        return nil
    }

    private func row(_ node: FileNode, _ changed: [String: DiffFile.Change]) -> some View {
        let name = node.url.lastPathComponent, state = changed[String(node.url.path.dropFirst((model.selected?.folder.path.count ?? 0) + 1))]
        return HStack(spacing: 6) {
            Image(systemName: node.children != nil ? "folder.fill" : name.hasSuffix(".md") ? "doc.text" : TaskStore.imageTypes.contains(node.url.pathExtension.lowercased()) ? "photo" : "doc")
                .foregroundStyle(node.children != nil ? Color.accentColor : Color.secondary).frame(width: 16)
            Text(name).lineLimit(1).foregroundStyle(name.hasPrefix(".") ? .secondary : .primary)
            Spacer(minLength: 0)
            if let state { ChangeMark(change: state) }
        }
    }

    @ViewBuilder private func menu(_ node: FileNode) -> some View {
        if node.children != nil {
            Button("New File…") { model.newFile(in: node.url, isFolder: false) }
            Button("New Folder…") { model.newFile(in: node.url, isFolder: true) }
            Divider()
        }
        Button("Copy Path") { copyText(node.url.path) }
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([node.url]) }
        Divider()
        Button("Rename…") { model.rename(node) }
        Button("Move to Trash…") { model.trash(node) }
    }
}

struct ChangeMark: View {
    let change: DiffFile.Change
    private var word: String { switch change { case .added: "New"; case .deleted: "Deleted"; case .renamed: "Renamed"; case .modified: "Changed" } }
    var body: some View {
        Text(change.rawValue).font(.caption.weight(.semibold).monospaced())
            .foregroundStyle(change == .added ? Color.green : change == .deleted ? Color.red : Color.orange)
            .help(word).accessibilityLabel(word)
    }
}
