import AppKit
import Observation
import SwiftUI
import TaskCore

@MainActor @Observable
final class Document {
    let url: URL
    private(set) var text: String
    private(set) var saved: String
    private(set) var isDirty = false
    /// Newer text on disk that clashes with unsaved edits here.
    var conflict: String?
    /// Goes up whenever `text` is replaced from outside the editor.
    private(set) var revision = 0
    let problem: String?

    init(_ url: URL) {
        self.url = url
        let result = Self.read(url)
        text = result.text ?? ""; saved = result.text ?? ""; problem = result.problem
    }

    static func read(_ url: URL) -> (text: String?, problem: String?) {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        if size > 3_000_000 { return (nil, "This file is too large to edit here.") }
        guard let data = try? Data(contentsOf: url) else { return (nil, "This file can't be read.") }
        guard let s = String(data: data, encoding: .utf8), !data.contains(0) else { return (nil, "This isn't a text file.") }
        return (s, nil)
    }

    func edited(_ s: String) { text = s; isDirty = s != saved }
    func replace(_ s: String) { text = s; saved = s; isDirty = false; conflict = nil; revision += 1 }
    func markSaved() { saved = text; isDirty = false; conflict = nil }

    func diskChanged() {
        guard problem == nil, let disk = Self.read(url).text, disk != saved else { return }
        if disk == text { markSaved() } else if isDirty { conflict = disk } else { replace(disk) }
    }
}

struct ProjectGroup: Identifiable {
    let name: String
    let tasks: [TaskItem]
    /// The group at the top holding tasks from any project that wait for the person.
    var needsYou = false
    var id: String { needsYou ? "\u{0}needs-you" : name }
    var title: String { needsYou ? "Needs you" : name.isEmpty ? "No project" : name }
}

enum StatusFilter: Hashable {
    case all, status(TaskStatus), archived
    static let options: [StatusFilter] = [.all] + TaskStatus.allCases.map(StatusFilter.status) + [.archived]
    var label: String {
        switch self { case .all: "All statuses"; case .status(let s): s.label; case .archived: "Archived" }
    }
}

/// What the large area on the right shows.
enum Pane: Equatable { case file, change(String), commit(Commit) }

/// The three collapsible parts of the middle column.
enum PanelSection: String { case explorer = "Explorer", changes = "Changes", history = "History" }

@MainActor @Observable
final class AppModel {
    private(set) var store: TaskStore
    private(set) var tasks: [TaskItem] = []
    private(set) var storedProjects: [Project] = []
    /// The project shown on the start page, and where the next task goes. Empty = no project.
    private(set) var composeProject = ""
    var composeText = ""
    var composeFolders: [String] = []
    var composeMode = PlanMode.auto
    var composeImages: [ImageData] = []
    /// A short confirmation shown at the bottom of the window.
    private(set) var notice: String?
    var projectForm: Project?
    private(set) var dirty: Set<String> = []
    private(set) var selection: String?
    private(set) var files: [FileNode] = []
    private(set) var document: Document?
    private(set) var pane = Pane.file
    /// Uncommitted files in the selected task.
    private(set) var changes: [DiffFile] = []
    private(set) var history: [Commit] = []
    private(set) var hasMoreHistory = false
    /// The files of the commit on show; nil while loading.
    private(set) var commitFiles: [DiffFile]?
    var closedSections: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "closedSections") ?? []) {
        didSet { UserDefaults.standard.set(Array(closedSections), forKey: "closedSections") }
    }
    /// Heights chosen by dragging the dividers.
    private(set) var sectionHeights: [PanelSection: CGFloat] = {
        let saved = UserDefaults.standard.dictionary(forKey: "sectionHeights") as? [String: Double] ?? [:]
        return Dictionary(uniqueKeysWithValues: saved.compactMap { k, v in PanelSection(rawValue: k).map { ($0, CGFloat(v)) } })
    }()
    func resizeSections(_ h: [PanelSection: CGFloat]) { sectionHeights.merge(h) { $1 } }
    func saveSectionHeights() {
        UserDefaults.standard.set(Dictionary(uniqueKeysWithValues: sectionHeights.map { ($0.key.rawValue, Double($0.value)) }), forKey: "sectionHeights")
    }
    func resetSectionHeights() { sectionHeights = [:]; UserDefaults.standard.removeObject(forKey: "sectionHeights") }
    /// Shows Markdown formatted instead of as an editor.
    var preview = UserDefaults.standard.object(forKey: "preview") as? Bool ?? true {
        didSet { UserDefaults.standard.set(preview, forKey: "preview") }
    }
    var commitMessage = ""
    var focusCommit = false
    private(set) var noteMatches: [String: NoteMatch] = [:]
    private(set) var isSearchingNotes = false
    var search = "" { didSet { if search != oldValue { searchNotes() } } }
    var statusFilter = StatusFilter.all
    var projectFilter: String?
    var tagFilter: Set<String> = []
    var collapsed: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "collapsed") ?? []) {
        didSet { UserDefaults.standard.set(Array(collapsed), forKey: "collapsed") }
    }
    var error: String?
    var focusSearch = false

    /// Replaced in tests, so they never touch the real Trash.
    @ObservationIgnored var moveToTrash: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }
    @ObservationIgnored private var watcher: Watcher?
    @ObservationIgnored private var searchJob: Task<Void, Never>?
    @ObservationIgnored private var changeJob: Task<Void, Never>?
    @ObservationIgnored private var commitJob: Task<Void, Never>?
    @ObservationIgnored private var historyLimit = 50

    init(root: URL? = nil) {
        let path = ProcessInfo.processInfo.environment["TASKS_ROOT"] ?? UserDefaults.standard.string(forKey: "root")
        store = TaskStore(root: root ?? path.map { URL(fileURLWithPath: $0) } ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Tasks"))
        open()
    }

    private func open() {
        attempt { try store.prepare() }
        tasks = (try? store.load()) ?? []
        storedProjects = store.loadProjects()
        dirty = []; clearSelection()
        let root = store.root.resolvingSymlinksInPath().path
        // FSEvents reports real paths, e.g. /private/var instead of /var.
        let real = realpath(root, nil).map { p in defer { free(p) }; return String(cString: p) } ?? root
        watcher = Watcher(URL(fileURLWithPath: real)) { [weak self] paths in
            MainActor.assumeIsolated { self?.diskChanged(paths, root: real) }
        }
        refreshDirty(tasks)
        let last = UserDefaults.standard.string(forKey: "selection")
        if let t = tasks.first(where: { $0.id == last && !$0.archived }) ?? groups.first(where: { !$0.tasks.isEmpty })?.tasks.first { select(t.id) }
    }

    func chooseRoot() {
        guard confirmLeave() else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.canCreateDirectories = true
        panel.directoryURL = store.root; panel.prompt = "Use Folder"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        UserDefaults.standard.set(url.path, forKey: "root")
        store = TaskStore(root: url)
        open()
    }

    @discardableResult
    private func attempt(_ work: () throws -> Void) -> Bool {
        do { try work(); return true } catch { self.error = error.localizedDescription; return false }
    }

    // MARK: Lists

    var selected: TaskItem? { tasks.first { $0.id == selection } }
    var projects: [String] { Set(tasks.map(\.project) + storedProjects.map(\.name)).subtracting([""]).sorted { $0.localizedStandardCompare($1) == .orderedAscending } }
    var allTags: [String] { Set(tasks.flatMap(\.tags)).sorted() }
    var isFiltering: Bool { !search.isEmpty || statusFilter != .all || projectFilter != nil || !tagFilter.isEmpty }

    func clearFilters() { search = ""; statusFilter = .all; projectFilter = nil; tagFilter = [] }

    var visible: [TaskItem] {
        tasks.filter { t in
            switch statusFilter {
            case .all: if t.archived { return false }
            case .status(let s): if t.archived || t.status != s { return false }
            case .archived: if !t.archived { return false }
            }
            if let projectFilter, t.project != projectFilter { return false }
            guard tagFilter.isSubset(of: t.tags) else { return false }
            return TaskStore.matches(t, search) || noteMatches[t.id] != nil
        }
    }

    var groups: [ProjectGroup] {
        let shown = visible, waiting = shown.filter { $0.status == .needsYou }.sorted { ($0.priority.rawValue, $0.id) < ($1.priority.rawValue, $1.id) }
        var byProject = Dictionary(grouping: shown.filter { $0.status != .needsYou }, by: \.project)
        if !isFiltering { for t in waiting where !t.project.isEmpty && byProject[t.project] == nil { byProject[t.project] = [] } }
        if !isFiltering { for p in storedProjects where byProject[p.name] == nil { byProject[p.name] = [] } }
        let top = waiting.isEmpty ? [] : [ProjectGroup(name: "", tasks: waiting, needsYou: true)]
        return top + byProject.map { name, items in
            ProjectGroup(name: name, tasks: items.sorted {
                ($0.status.order, $0.priority.rawValue, $0.id) < ($1.status.order, $1.priority.rawValue, $1.id)
            })
        }.sorted { a, b in
            a.name.isEmpty != b.name.isEmpty ? b.name.isEmpty : a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }

    private func searchNotes() {
        searchJob?.cancel()
        let query = search, store = store, tasks = tasks
        guard query.trimmingCharacters(in: .whitespaces).count >= 2 else { noteMatches = [:]; isSearchingNotes = false; return }
        isSearchingNotes = true
        searchJob = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            if Task.isCancelled { return }
            let found = await Task.detached {
                Dictionary(uniqueKeysWithValues: tasks.compactMap { t in store.searchNotes(t, query).map { (t.id, $0) } })
            }.value
            if !Task.isCancelled { self?.noteMatches = found; self?.isSearchingNotes = false }
        }
    }

    // MARK: Selection and files

    private func clearSelection() {
        changeJob?.cancel(); commitJob?.cancel()
        selection = nil; document = nil; files = []; pane = .file
        changes = []; history = []; hasMoreHistory = false; commitFiles = nil; commitMessage = ""; historyLimit = 50
    }

    func showChange(_ path: String) { pane = .change(path) }

    func showCommit(_ c: Commit) {
        guard pane != .commit(c), let t = selected else { return }
        pane = .commit(c); commitFiles = nil
        commitJob?.cancel()
        commitJob = Task { [weak self] in
            let result = await Git(t.folder).background { try $0.files(in: c) }
            guard !Task.isCancelled, let self, pane == .commit(c) else { return }
            switch result {
            case .success(let f): commitFiles = f
            case .failure(let e): pane = .file; error = e.localizedDescription
            }
        }
    }

    func loadMoreHistory() { historyLimit += 100; refreshGit() }

    /// Opens a link from the preview: task files here, web pages in the browser, code in VS Code or Finder.
    func openLink(_ url: URL, from file: URL) {
        if ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") { NSWorkspace.shared.open(url); return }
        guard url.scheme == nil || url.isFileURL, let t = selected else { return }
        let path = url.path(percentEncoded: false).replacingOccurrences(of: #"(:\d+){1,2}$"#, with: "", options: .regularExpression)
        guard !path.isEmpty else { return }
        let target = (path.hasPrefix("/") ? URL(fileURLWithPath: path) : file.deletingLastPathComponent().appendingPathComponent(path)).standardizedFileURL
        guard FileManager.default.fileExists(atPath: target.path) else { error = "Can't find \(target.path)."; return }
        let isFolder = (try? target.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        if target.path.hasPrefix(t.folder.standardizedFileURL.path + "/"), !isFolder {
            openFile(t.folder.appendingPathComponent(String(target.path.dropFirst(t.folder.standardizedFileURL.path.count + 1))))
        } else if !isFolder, NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.microsoft.VSCode") != nil {
            let line = url.path(percentEncoded: false).dropFirst(path.count)
            var link = URLComponents(); link.scheme = "vscode"; link.host = "file"; link.path = target.path + line
            if let link = link.url { NSWorkspace.shared.open(link) }
        } else { NSWorkspace.shared.activateFileViewerSelecting([target]) } // Never run a file an agent linked to.
    }

    func select(_ id: String?) {
        guard id != selection, let id, confirmLeave() else { return }
        clearSelection()
        selection = id
        UserDefaults.standard.set(id, forKey: "selection")
        guard let t = selected else { return }
        files = FileNode.children(of: t.folder)
        // A new task opens on the request; a named one opens on its progress.
        let first = t.waiting == .plan && store.hasPlan(t) ? store.planFile(t) : t.folder.appendingPathComponent(t.isNamed ? "PROGRESS.md" : "README.md")
        if FileManager.default.fileExists(atPath: first.path) { document = Document(first) }
        refreshGit()
    }

    func openFile(_ url: URL) {
        pane = .file
        guard url.path != document?.url.path, confirmLeave() else { return }
        document = Document(url)
    }

    /// Asks what to do with unsaved edits. Returns false if the person cancels.
    func confirmLeave() -> Bool {
        guard let d = document, d.isDirty else { return true }
        let alert = NSAlert()
        alert.messageText = "Save changes to \(d.url.lastPathComponent)?"
        alert.informativeText = "Your unsaved edits will be lost if you don't save them."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Don't Save").hasDestructiveAction = true
        switch alert.runModal() {
        case .alertFirstButtonReturn: return save()
        case .alertThirdButtonReturn: d.replace(d.saved); return true
        default: return false
        }
    }

    @discardableResult
    func save(overwrite: Bool = false) -> Bool {
        guard let d = document, d.problem == nil, d.isDirty || overwrite else { return true }
        if !overwrite {
            d.diskChanged()
            if d.conflict != nil { error = "\(d.url.lastPathComponent) changed on disk. Choose which version to keep first."; return false }
        }
        guard attempt({ try store.write(d.text, to: d.url) }) else { return false }
        d.markSaved()
        refreshTask(at: selection)
        return true
    }

    private func validName(_ s: String) -> Bool {
        if s.contains("/") || s == "." || s == ".." || s.lowercased() == ".git" { error = "That name can't be used."; return false }
        return true
    }

    func newFile(in folder: URL, isFolder: Bool) {
        guard confirmLeave(), let name = askText(isFolder ? "New folder" : "New file", value: isFolder ? "" : "notes.md", button: "Create"), validName(name) else { return }
        let url = folder.appendingPathComponent(name)
        guard !FileManager.default.fileExists(atPath: url.path) else { error = "\(name) already exists."; return }
        attempt {
            if isFolder { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false) } else { try store.write("", to: url) }
        }
        refreshTask(at: selection)
        if !isFolder { openFile(url) }
    }

    func rename(_ node: FileNode) {
        guard confirmLeave(), let name = askText("Rename \(node.url.lastPathComponent)", value: node.url.lastPathComponent, button: "Rename"),
              validName(name), name != node.url.lastPathComponent else { return }
        let target = node.url.deletingLastPathComponent().appendingPathComponent(name)
        if attempt({ try FileManager.default.moveItem(at: node.url, to: target) }) { fileGone(node.url) }
        refreshTask(at: selection)
        if node.children == nil { openFile(target) }
    }

    func trash(_ node: FileNode) {
        let alert = NSAlert()
        alert.messageText = "Move \(node.url.lastPathComponent) to the Trash?"
        alert.addButton(withTitle: "Move to Trash"); alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        if attempt({ try FileManager.default.trashItem(at: node.url, resultingItemURL: nil) }) { fileGone(node.url) }
        refreshTask(at: selection)
    }

    private func fileGone(_ url: URL) {
        if let p = document?.url.path, p == url.path || p.hasPrefix(url.path + "/") { document = nil }
    }

    // MARK: Refreshing from disk

    private func diskChanged(_ paths: [String], root: String) {
        var ids = Set<String>(), full = false
        for p in paths {
            let first = p.dropFirst(root.count).split(separator: "/").first.map(String.init) ?? ""
            if let id = TaskStore.taskID(ofFolder: first), p.count > root.count + first.count + 1, tasks.contains(where: { $0.id == id }) { ids.insert(id) }
            else if !first.hasPrefix(".") { full = true }
        }
        if full {
            let known = store.loadProjects()
            if known != storedProjects { storedProjects = known }
            let loaded = (try? store.load()) ?? tasks
            if loaded != tasks { tasks = loaded }
            if let selection, !tasks.contains(where: { $0.id == selection }), document?.isDirty != true {
                clearSelection()
            }
            refreshDirty(tasks)
        }
        ids.forEach { refreshTask(at: $0) }
    }

    private func refreshTask(at id: String?) {
        guard let id, let i = tasks.firstIndex(where: { $0.id == id }) else { return }
        if let t = store.read(folder: tasks[i].folder), t != tasks[i] { tasks[i] = t }
        refreshDirty([tasks[i]])
        guard id == selection else { return }
        let nodes = FileNode.children(of: tasks[i].folder)
        if nodes != files { files = nodes }
        document?.diskChanged()
        refreshGit()
    }

    private func refreshDirty(_ items: [TaskItem]) {
        Task { [weak self] in
            for item in items {
                let id = item.id, isDirty = (try? await Git(item.folder).background { try $0.isDirty() }.get()) ?? false
                if isDirty { self?.dirty.insert(id) } else if self?.dirty.contains(id) == true { self?.dirty.remove(id) }
            }
        }
    }

    private func refreshGit() {
        changeJob?.cancel()
        guard let t = selected else { return }
        let limit = historyLimit
        changeJob = Task { [weak self] in
            let result = await Git(t.folder).background { (try $0.workingChanges(), try $0.history(limit: limit + 1)) }
            guard !Task.isCancelled, let self, selection == t.id else { return }
            switch result {
            case .success(let (work, log)):
                if work != changes { changes = work }
                let shown = Array(log.prefix(limit))
                if shown != history { history = shown }
                hasMoreHistory = log.count > limit
                if case .change(let path) = pane, !work.contains(where: { $0.path == path }) { pane = .file }
            case .failure(let e): changes = []; history = []; error = e.localizedDescription
            }
        }
    }

    // MARK: Task actions

    func update(_ t: TaskItem, _ edit: (inout Header) -> Void) {
        if t.id == selection, document?.url.lastPathComponent == "PROGRESS.md", document?.isDirty == true, !save() { return }
        attempt { try store.update(t, edit) }
        refreshTask(at: t.id)
    }

    func setStatus(_ s: TaskStatus, _ t: TaskItem) { update(t) { $0.set("status", s.rawValue); if s != .needsYou { $0.set("waiting_for", "") } } }
    func setMode(_ m: PlanMode, _ t: TaskItem) { update(t) { $0.set("mode", m.rawValue) } }
    func setPriority(_ p: TaskPriority, _ t: TaskItem) { update(t) { $0.set("priority", p.rawValue) } }
    func setProject(_ p: String, _ t: TaskItem) { update(t) { $0.set("project", p) } }
    func setArchived(_ a: Bool, _ t: TaskItem) { update(t) { $0.set("archived", a) } }
    func renameTask(_ t: TaskItem) {
        if let s = askText("Rename \(t.id)", value: t.title, button: "Rename") { update(t) { $0.set("title", s) } }
    }
    func addTag(_ tag: String, _ t: TaskItem) {
        let tag = TaskStore.cleanTag(tag)
        guard !tag.isEmpty, !t.tags.contains(tag) else { return }
        update(t) { $0.set("tags", list: t.tags + [tag]) }
    }
    func removeTag(_ tag: String, _ t: TaskItem) { update(t) { $0.set("tags", list: t.tags.filter { $0 != tag }) } }

    // MARK: Deleting

    private func confirm(_ title: String, _ detail: String, _ button: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = title; alert.informativeText = detail
        alert.addButton(withTitle: button).hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    func askToDelete(_ t: TaskItem) {
        if confirm("Delete \(t.id)?", "\u{201C}\(t.title)\u{201D} and its notes and history will move to the Trash. Code in linked repos is not touched.", "Move to Trash") { delete(t) }
    }

    func delete(_ t: TaskItem) {
        guard attempt({ try store.rememberIDs(); try moveToTrash(t.folder) }) else { return }
        tasks.removeAll { $0.id == t.id }
        dirty.remove(t.id)
        if selection == t.id { clearSelection(); composeProject = t.project }
    }

    func askToDeleteProject(_ name: String) {
        let count = tasks.filter { $0.project == name }.count
        let kept = count == 0 ? "It has no tasks." : "Its \(count) task\(count == 1 ? " is" : "s are") kept and will move to No project."
        if confirm("Delete project \(name)?", "\(kept) The project's notes will move to the Trash. Code folders are not touched.", "Delete Project") { deleteProject(name) }
    }

    /// Frees the project's tasks first. If one can't be changed, the project stays.
    func deleteProject(_ name: String) {
        guard !name.isEmpty else { return }
        for t in tasks where t.project == name { setProject("", t) }
        guard !tasks.contains(where: { $0.project == name }) else { return }
        if let file = storedProjects.first(where: { $0.name == name })?.file { guard attempt({ try moveToTrash(file) }) else { return } }
        storedProjects = store.loadProjects()
        if projectFilter == name { projectFilter = nil }
        if composeProject == name { composeProject = "" }
    }

    // MARK: Start page and projects

    /// Shows the start page with the chat box, ready for `project`.
    func compose(in project: String) {
        guard confirmLeave() else { return }
        clearSelection()
        composeProject = project
    }

    /// Adds files picked with the + button; any type is allowed there.
    func attachToNewTask(_ urls: [URL]) {
        let files = urls.map { ($0, ImageData.load($0)) }
        composeImages += files.compactMap(\.1)
        let failed = files.filter { $0.1 == nil }.map(\.0.lastPathComponent)
        if !failed.isEmpty { error = "Could not attach \(failed.joined(separator: ", ")). Files must be readable and at most 50 MB." }
    }

    func setComposeProject(_ name: String) { composeProject = name }

    /// Creates a task from the chat box. An agent names it later.
    func send() {
        let text = composeText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || !composeImages.isEmpty else { return }
        let shared = storedProjects.first { $0.name == composeProject }?.folders ?? []
        var made: TaskItem?
        attempt {
            made = try store.create(description: text, project: composeProject, repos: shared + composeFolders.filter { !shared.contains($0) }, mode: composeMode, images: composeImages)
        }
        guard let made else { return }
        composeText = ""; composeFolders = []; composeMode = .auto; composeImages = []
        if !tasks.contains(where: { $0.id == made.id }) { tasks.append(made) }
        clearFilters()
        collapsed.remove(made.project)
        select(made.id)
    }

    func request(of t: TaskItem) -> String { store.request(of: t.folder) ?? "" }

    func editProject(_ name: String) { projectForm = storedProjects.first { $0.name == name } ?? Project(name: name) }

    /// Saves the project form. `old` is the name before editing; empty for a new project.
    func saveProject(_ p: Project, old: String) -> Bool {
        var saved: Project?
        if old.isEmpty, projects.contains(where: { $0.caseInsensitiveCompare(p.name.trimmingCharacters(in: .whitespaces)) == .orderedSame }) {
            error = "A project named \(p.name) already exists."; return false
        }
        guard attempt({ saved = try store.save(p) }), let saved else { return false }
        storedProjects = store.loadProjects()
        if !old.isEmpty, old != saved.name {
            for t in tasks where t.project == old { setProject(saved.name, t) }
            if projectFilter == old { projectFilter = saved.name }
            if composeProject == old { composeProject = saved.name }
        }
        if old.isEmpty { compose(in: saved.name) }
        return true
    }

    /// Commits everything in the task folder with the message from the Changes section.
    func commit() {
        guard let t = selected, save() else { return }
        let note = commitMessage
        Task {
            let result = await Git(t.folder).background { try $0.checkpoint(note) }
            if case .failure(let e) = result { error = e.localizedDescription } else if selection == t.id { commitMessage = "" }
            refreshTask(at: t.id)
        }
    }

    /// Copies the prompt for the likeliest next step, or for the role you pick.
    func copyPrompt(_ t: TaskItem, _ role: PromptRole? = nil) {
        let role = role ?? store.roles(for: t)[0]
        copyText(store.prompt(for: t, role: role)); show("“\(role.label(for: t))” prompt copied. Paste it into Claude, Codex, or Gemini.")
    }

    private func show(_ text: String) {
        notice = text
        Task { try? await Task.sleep(for: .seconds(4)); if notice == text { notice = nil } }
    }

    /// Saves images and files pasted into the editor and returns the Markdown that links to them.
    func attach(_ images: [ImageData], to d: Document) -> String? {
        guard let t = selected, d.url.path.hasPrefix(t.folder.path + "/") else { return nil }
        guard d.url.pathExtension.lowercased() == "md" else { error = "Images and files can only be added to Markdown (.md) files."; return nil }
        var paths: [String] = []
        guard attempt({ paths = try store.attach(images, in: t.folder) }) else { return nil }
        refreshTask(at: t.id)
        let depth = d.url.path.dropFirst(t.folder.path.count + 1).filter { $0 == "/" }.count
        return TaskStore.markdown(paths.map { String(repeating: "../", count: depth) + $0 })
    }

    // MARK: Answering an agent

    func openPlan(_ t: TaskItem) { openFile(store.planFile(t)) }

    func approvePlan(_ t: TaskItem) {
        guard save(), attempt({ try store.approvePlan(t) }) else { return }
        resume(t.id, "Plan approved. “Implement” is next.")
    }

    @discardableResult
    func reply(_ text: String, images: [ImageData] = [], to t: TaskItem) -> Bool {
        guard save(), attempt({ try store.reply(text, images: images, to: t) }) else { return false }
        resume(t.id, "Reply saved.")
        return true
    }

    /// Hands the task back: the next message to the agent is ready to paste.
    private func resume(_ id: String, _ what: String) {
        refreshTask(at: id)
        guard let t = tasks.first(where: { $0.id == id }) else { return }
        copyText(store.prompt(for: t))
        show("\(what) Prompt copied, so paste it to your agent to continue.")
    }
}
