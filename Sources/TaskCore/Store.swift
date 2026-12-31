import CryptoKit
import Foundation

public struct TaskItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let folder: URL
    public var title: String
    public var status: TaskStatus = .active
    public var priority: TaskPriority = .p2
    public var project = ""
    public var tags: [String] = []
    public var archived = false
    public var mode = PlanMode.auto
    public var planApproved = false
    /// Set only while the status is `needsYou`.
    public var waiting: Waiting?
    public var progress = Progress()
    /// False until an agent or person sets a title; `title` then shows the start of the request.
    public var isNamed = true
    public var lastAgent = ""
    public var updatedAt = ""
    /// Set when the PROGRESS.md header is missing or invalid. The app then never writes to it.
    public var problem: String?
    public var name: String { "\(id) \(title)" }
}

public struct NoteMatch: Equatable, Sendable {
    public let file, line: String
}

/// All task state lives in plain folders under `root`; there is no database.
public struct TaskStore: Sendable {
    public let root: URL
    public init(root: URL) { self.root = root.standardizedFileURL }
    private var fm: FileManager { .default }
    public var template: URL { root.appendingPathComponent("_template") }

    public func prepare() throws {
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        guard !fm.fileExists(atPath: template.path) else {
            // Refresh a template file only if nobody has edited the version we shipped.
            for name in ["AGENTS.md", "PROGRESS.md"] {
                let url = template.appendingPathComponent(name)
                if let data = try? Data(contentsOf: url),
                   Template.shipped.contains(SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()) {
                    try write(Template.files[name]!, to: url)
                }
            }
            return
        }
        try fm.createDirectory(at: template, withIntermediateDirectories: true)
        for (name, text) in Template.files { try write(text, to: template.appendingPathComponent(name)) }
    }

    public static func taskID(ofFolder name: String) -> String? {
        name.range(of: #"^T-\d{4,}(?=-|$)"#, options: .regularExpression).map { String(name[$0]) }
    }

    public func load() throws -> [TaskItem] {
        try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey])
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .compactMap { read(folder: root.appendingPathComponent($0.lastPathComponent)) } // Keep our own path if root is a symlink.
            .sorted { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
    }

    public func read(folder: URL) -> TaskItem? {
        guard let id = Self.taskID(ofFolder: folder.lastPathComponent) else { return nil }
        let slug = folder.lastPathComponent.dropFirst(id.count + 1).replacingOccurrences(of: "-", with: " ")
        var t = TaskItem(id: id, folder: folder, title: slug.isEmpty ? id : slug)
        guard let text = try? String(contentsOf: folder.appendingPathComponent("PROGRESS.md"), encoding: .utf8), let h = Header(text) else {
            t.problem = "PROGRESS.md has no valid header"
            return t
        }
        if let v = h["title"], !v.isEmpty { t.title = v } else {
            t.isNamed = false
            t.title = request(of: folder).map(Self.excerpt) ?? t.title
        }
        t.project = h["project"] ?? ""
        t.tags = h.list("tags")
        t.archived = h["archived"]?.lowercased() == "true"
        t.lastAgent = h["last_agent"] ?? ""
        t.updatedAt = h["updated_at"] ?? ""
        if let s = TaskStatus(loose: h["status"] ?? "") { t.status = s } else { t.problem = "Unknown status in PROGRESS.md" }
        if let p = TaskPriority(rawValue: (h["priority"] ?? "P2").uppercased()) { t.priority = p } else { t.problem = "Unknown priority in PROGRESS.md" }
        t.mode = PlanMode(rawValue: h["mode"]?.lowercased() ?? "") ?? .auto
        t.planApproved = h["plan"]?.lowercased() == "approved"
        if t.status == .needsYou { t.waiting = Waiting(rawValue: h["waiting_for"]?.lowercased() ?? "") }
        t.progress = Progress.read(h.body)
        return t
    }

    /// The person's own words from README.md, without the heading line.
    public func request(of folder: URL) -> String? {
        guard let text = try? String(contentsOf: folder.appendingPathComponent("README.md"), encoding: .utf8) else { return nil }
        let body = text.hasPrefix("# ") ? String(text.drop { !$0.isNewline }) : text
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func excerpt(_ text: String) -> String {
        let line = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "#-*> ").union(.whitespaces)) }.first { !$0.isEmpty } ?? ""
        guard line.count > 60 else { return line }
        let cut = line.prefix(60)
        return (cut.lastIndex(of: " ").map { cut[..<$0] } ?? cut) + "…"
    }

    public static func cleanTag(_ s: String) -> String {
        s.trimmingCharacters(in: CharacterSet(charactersIn: "# ,").union(.whitespacesAndNewlines))
            .components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: "-").lowercased()
    }

    static func slug(_ title: String) -> String {
        let allowed = CharacterSet.alphanumerics
        let words = title.lowercased().unicodeScalars.split { !allowed.contains($0) }.map(String.init)
        var out = ""
        for w in words { // Keep the folder name well under the 255-byte limit, including Bangla.
            if (out + "-" + w).count > 40 || (out + w).utf8.count > 150 { break }
            out += (out.isEmpty ? "" : "-") + w
        }
        return out.isEmpty ? "task" : out
    }

    /// Leave `title` empty to let an agent name the task. Its folder is then just the ID.
    public func create(title: String = "", description: String = "", priority: TaskPriority = .p2, project: String = "",
                       tags: [String] = [], repos: [String] = [], mode: PlanMode = .auto, images: [ImageData] = []) throws -> TaskItem {
        let title = title.components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        var description = description.trimmingCharacters(in: .whitespacesAndNewlines)
        if description.isEmpty, !images.isEmpty { description = images.allSatisfy { $0.name == nil } ? "See the attached images." : "See the attached files." }
        guard !title.isEmpty || !description.isEmpty else { throw TaskError("Describe the task.") }
        try prepare()
        let id = String(format: "T-%04d", try highestID() + 1)
        let final = root.appendingPathComponent(title.isEmpty ? id : "\(id)-\(Self.slug(title))")
        // Build in a hidden folder first, so a failure never leaves a half-made task.
        let draft = root.appendingPathComponent(".creating-\(UUID().uuidString)")
        try fm.copyItem(at: template, to: draft)
        do {
            let pictures = try attach(images, in: draft)
            if !pictures.isEmpty { description += "\n\n## Attached \(images.allSatisfy { $0.name == nil } ? "images" : "files")\n\n" + Self.markdown(pictures) }
            let rows = repos.isEmpty ? "| None yet | | | |" : repos.map { "| \($0) | | | |" }.joined(separator: "\n")
            let values = ["{{ID}}": id, "{{TITLE}}": title, "{{DESCRIPTION}}": description, "{{REPOS}}": rows, "{{FOLDER}}": final.path]
            for case let url as URL in fm.enumerator(at: draft, includingPropertiesForKeys: nil) ?? .init() {
                guard ["md", "txt"].contains(url.pathExtension), let text = try? String(contentsOf: url, encoding: .utf8), text.contains("{{") else { continue }
                // One pass, so text typed by the user is never expanded again.
                var out = "", rest = Substring(title.isEmpty ? text.replacingOccurrences(of: "{{ID}}: {{TITLE}}", with: "{{ID}}") : text)
                while let r = rest.range(of: #"\{\{[A-Z]+\}\}"#, options: .regularExpression) {
                    out += rest[..<r.lowerBound] + (values[String(rest[r])] ?? String(rest[r])); rest = rest[r.upperBound...]
                }
                try write(out + rest, to: url)
            }
            let progress = draft.appendingPathComponent("PROGRESS.md")
            guard var h = (try? String(contentsOf: progress, encoding: .utf8)).flatMap(Header.init) else {
                throw TaskError("The template's PROGRESS.md needs a valid header.")
            }
            h.set("id", id); h.set("title", title); h.set("status", "active"); h.set("priority", priority.rawValue)
            h.set("project", project.trimmingCharacters(in: .whitespacesAndNewlines)); h.set("tags", list: Self.unique(tags))
            h.set("mode", mode.rawValue); h.set("plan", ""); h.set("waiting_for", ""); h.set("archived", false); h.set("last_agent", "user"); h.set("updated_at", Self.now())
            try write(h.text, to: progress)
            try Git(draft).initialize(message: "chore: initialize task \(id)")
            try fm.moveItem(at: draft, to: final)
        } catch {
            try? fm.removeItem(at: draft)
            throw error
        }
        guard let item = read(folder: final) else { throw TaskError("Could not read the new task.") }
        return item
    }

    private var lastID: URL { root.appendingPathComponent(".last-id") }

    /// The highest number ever used, including deleted tasks remembered in `.last-id`.
    private func highestID() throws -> Int {
        let used = try fm.contentsOfDirectory(atPath: root.path).compactMap(Self.taskID).compactMap { Int($0.dropFirst(2)) }
        let saved = (try? String(contentsOf: lastID, encoding: .utf8)).flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? 0
        return max(used.max() ?? 0, saved)
    }

    /// Call before deleting a task, so its ID is never given to a different one.
    public func rememberIDs() throws { try write("\(highestID())\n", to: lastID) }

    static func unique(_ tags: [String]) -> [String] {
        var seen = Set<String>()
        return tags.map(cleanTag).filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    public static func now() -> String {
        let f = ISO8601DateFormatter(); f.timeZone = .current
        return f.string(from: Date())
    }

    /// Changes header fields after re-reading the file, so an agent's newer edits are kept.
    public func update(_ task: TaskItem, _ change: (inout Header) -> Void) throws {
        let url = task.folder.appendingPathComponent("PROGRESS.md")
        guard var h = Header(try String(contentsOf: url, encoding: .utf8)) else {
            throw TaskError("\(task.id): PROGRESS.md has no valid header, so it was left unchanged.")
        }
        let before = h.text, old = h
        change(&h)
        guard h.text != before else { return }
        h.set("last_agent", "user"); h.set("updated_at", Self.now())
        // Save the change in Git only if the file had no unsaved edits, so an agent's half-written notes are never committed.
        let git = Git(task.folder), clean = git.committed("PROGRESS.md") == before
        try write(h.text, to: url)
        if clean { try? git.commit(file: "PROGRESS.md", "user: " + Self.summary(from: old, to: h)) }
    }

    /// For example "status done, priority P1".
    static func summary(from old: Header, to new: Header) -> String {
        let keys = ["title", "status", "plan", "mode", "priority", "project", "tags", "archived"].filter { old[$0] != new[$0] }
        return keys.isEmpty ? "update header" : keys.map { "\($0) \(new[$0].flatMap { $0.isEmpty ? nil : $0 } ?? "none")" }.joined(separator: ", ")
    }

    public func setTags(_ tags: [String], on task: TaskItem) throws { try update(task) { $0.set("tags", list: Self.unique(tags)) } }

    public func write(_ text: String, to url: URL) throws {
        try Data(text.utf8).write(to: url.resolvingSymlinksInPath(), options: .atomic)
    }

    // MARK: Search

    /// True when every word matches the task's own fields. `#x` looks at tags only.
    public static func matches(_ t: TaskItem, _ query: String) -> Bool {
        let fields = [t.id, t.title, t.project, t.status.rawValue.replacingOccurrences(of: "_", with: " "), t.priority.rawValue] + t.tags
        return words(query).allSatisfy { w in
            w.hasPrefix("#") ? t.tags.contains { $0.lowercased().hasPrefix(w.dropFirst()) } : fields.contains { $0.localizedStandardContains(w) }
        }
    }

    static func words(_ q: String) -> [String] { q.lowercased().split(whereSeparator: \.isWhitespace).map(String.init).filter { $0 != "#" } }

    /// Finds the first Markdown line containing the whole query.
    public func searchNotes(_ t: TaskItem, _ query: String) -> NoteMatch? {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2, !q.hasPrefix("#") else { return nil }
        for node in FileNode.children(of: t.folder).flatMap(\.flattened) where ["md", "txt"].contains(node.url.pathExtension.lowercased()) {
            guard let size = try? node.url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size < 2_000_000,
                  let text = try? String(contentsOf: node.url, encoding: .utf8), let r = text.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) else { continue }
            let line = text[text.lineRange(for: r)].trimmingCharacters(in: .whitespacesAndNewlines)
            return NoteMatch(file: node.url.lastPathComponent, line: String(line.prefix(140)))
        }
        return nil
    }

    // MARK: Handoff

    public func prompt(for t: TaskItem, role: PromptRole? = nil) -> String {
        let role = role ?? roles(for: t)[0]
        guard role == .work else { return reviewPrompt(for: t, code: role == .reviewCode) }
        return """
        Work on task \(t.name).
        Task folder: \(t.folder.path)

        1. Read AGENTS.md in that folder and follow it.
        2. Read PROGRESS.md ("Resume here" first), README.md, and BLOCKERS.md\(hasPlan(t) ? ", and PLAN.md" : "").\(notes(for: t))\(imageNote(for: t))
        3. \(t.isNamed ? "Continue from the next step." : Self.setup)
        4. \(approach(for: t))
        5. Keep the "Checklist" and "Next step" in PROGRESS.md current while you work, and save your notes when you stop with exactly:
           git -C "\(t.folder.path)" --git-dir=.git --work-tree=. add -A
           git -C "\(t.folder.path)" --git-dir=.git --work-tree=. commit -m "<agent>: <what changed>"
           This saves only the notes. If AGENTS.md asks for a `recovered:` commit at the start, skip it. Do not commit, push, or merge in a code repo unless I ask\(t.planApproved ? " or the approved PLAN.md says to open a PR" : ""), and never directly on main.
        6. When you stop and something is left for me, set `status: needs_you` and `waiting_for: answer` or `review`. Use `done` only if nothing is left.
        """
    }

    private func reviewPrompt(for t: TaskItem, code: Bool) -> String {
        let job = code ? """
        3. Your role is REVIEWER. Someone else did the work. Read the code repos but change nothing there: no edits, commits, branches, or PRs unless I ask you to fix something.
        4. Compare the branches or PRs under "Linked repos" with \(hasPlan(t) ? "every step of PLAN.md" : "the request in README.md"). Give a one-line verdict for each PR, then the problems, most serious first, with file and line. Also flag anything added that was not asked for. Put open findings in BLOCKERS.md.
        """ : """
        3. Your role is PLAN REVIEWER. Someone else will build it. Change files only in the task folder: no code, commits, branches, or PRs in the code repos.
        4. Check every step of PLAN.md against my request and the current code. Correct PLAN.md itself, keep the "Checklist" in step with it, and tell me what you changed and what I still need to decide.
        """
        let end = code ? "Set `status: needs_you` and `waiting_for: review`, then stop." : "Set `status: needs_you` and `waiting_for: plan`, then stop. If I approve in chat, that approves the document only: set `plan: approved`, `status: ready`, and an empty `waiting_for`, save your notes, and stop."
        return """
        \(code ? "Review the work on" : "Review the plan for") task \(t.name).
        Task folder: \(t.folder.path)

        1. Read AGENTS.md in that folder and follow it, except where your role below is narrower.
        2. Read PROGRESS.md ("Resume here" first), README.md, and BLOCKERS.md\(hasPlan(t) ? ", and PLAN.md" : "").\(notes(for: t))\(imageNote(for: t))
        \(job)
        5. Save your notes when you stop with exactly:
           git -C "\(t.folder.path)" --git-dir=.git --work-tree=. add -A
           git -C "\(t.folder.path)" --git-dir=.git --work-tree=. commit -m "<agent>: <what changed>"
        6. \(end)
        """
    }

    private static let setup = """
    This task is new and has no title. README.md holds my request; leave my words as they are. \
    Explore enough to understand it, then fill in the PROGRESS.md header right away: a short `title`, 1 to 4 `tags`, and `priority`. \
    Also fill in "Resume here", "Linked repos", and "Checklist".
    """

    private func imageNote(for t: TaskItem) -> String {
        let folder = t.folder.appendingPathComponent("attachments").path
        let names = ((try? fm.contentsOfDirectory(atPath: folder)) ?? []).filter { !$0.hasPrefix(".") }
        guard !names.isEmpty else { return "" }
        let onlyImages = names.allSatisfy { Self.imageTypes.contains(($0 as NSString).pathExtension.lowercased()) }
        return "\n   \(onlyImages ? "Look at the images" : "Open the files") in \(folder) that these files link to. They are part of my request."
    }

    private func notes(for t: TaskItem) -> String {
        guard let file = loadProjects().first(where: { $0.name == t.project })?.file else { return "" }
        return "\n   Also read the notes for project \(t.project): \(file.path)"
    }
}

public struct FileNode: Identifiable, Hashable, Sendable {
    public let url: URL
    public let children: [FileNode]?
    public var id: String { url.path }
    public var flattened: [FileNode] { children.map { $0.flatMap(\.flattened) } ?? [self] }

    /// Lists a folder, hiding `.git` and never following symbolic links.
    public static func children(of folder: URL, depth: Int = 0) -> [FileNode] {
        guard depth < 12, let urls = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey]) else { return [] }
        return urls.filter { ![".git", ".DS_Store"].contains($0.lastPathComponent) }.map { u in
            let v = try? u.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            let dir = v?.isDirectory == true && v?.isSymbolicLink != true
            let url = folder.appendingPathComponent(u.lastPathComponent)
            return FileNode(url: url, children: dir ? children(of: url, depth: depth + 1) : nil)
        }.sorted {
            ($0.children != nil) != ($1.children != nil) ? $0.children != nil
                : $0.url.lastPathComponent.localizedStandardCompare($1.url.lastPathComponent) == .orderedAscending
        }
    }
}
