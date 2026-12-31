import CryptoKit
import Foundation
import Testing
@testable import TaskCore

func temporaryStore() throws -> TaskStore {
    let s = TaskStore(root: FileManager.default.temporaryDirectory.appendingPathComponent("tasks-test-\(UUID().uuidString)"))
    try s.prepare()
    return s
}
func text(_ t: TaskItem, _ f: String) throws -> String { try String(contentsOf: t.folder.appendingPathComponent(f), encoding: .utf8) }
func write(_ s: String, _ t: TaskItem, _ f: String) throws { try s.write(to: t.folder.appendingPathComponent(f), atomically: true, encoding: .utf8) }

@Test func headerKeepsCommentsAndUnknownKeys() throws {
    var h = try #require(Header("---\nstatus: active  # active | done\nowner: me\ntags:\n  - a\n  - b c\ntitle: \"x: # y\"\n---\nbody\n---\n"))
    #expect(h["status"] == "active"); #expect(h["title"] == "x: # y"); #expect(h.list("tags") == ["a", "b c"])
    h.set("status", "paused"); h.set("tags", list: ["z", "p,q"]); h.set("project", "New: one")
    let again = try #require(Header(h.text))
    #expect(again["status"] == "paused"); #expect(again.list("tags") == ["z", "p,q"]); #expect(again["project"] == "New: one")
    #expect(again["owner"] == "me"); #expect(h.text.contains("# active | done")); #expect(h.text.hasSuffix("---\nbody\n---\n"))
    #expect(Header("no header") == nil); #expect(Header("---\nstatus: active\n") == nil)
}

@Test func headerRoundTripsAwkwardTitles() throws {
    for title in ["Fix #12: \"auth\"", "it's done", "বাংলা কাজ চালানো", "- dash", "123", "true", "a\\b", "C# port", "say \"hi\" # now"] {
        var h = try #require(Header("---\ntitle: x\n---\n")); h.set("title", title)
        #expect(Header(h.text)?["title"] == title)
    }
}

@Test func createsNumberedTasksWithCleanGit() throws {
    let s = try temporaryStore(); defer { try? FileManager.default.removeItem(at: s.root) }
    let a = try s.create(title: "Fix auth: token {{ID}}", description: "Why {{TITLE}}", priority: .p0, project: "Website", tags: ["#Auth", "auth", "Back End"], repos: ["/tmp/x"])
    let b = try s.create(title: "বাংলা কাজ")
    #expect(a.id == "T-0001"); #expect(b.id == "T-0002"); #expect(a.folder.lastPathComponent == "T-0001-fix-auth-token-id")
    #expect(a.title == "Fix auth: token {{ID}}"); #expect(a.tags == ["auth", "back-end"]); #expect(a.project == "Website"); #expect(a.problem == nil)
    #expect(try text(a, "README.md").contains("Why {{TITLE}}")); #expect(try text(a, "PROGRESS.md").contains("| /tmp/x |"))
    #expect(try !Git(a.folder).isDirty())
    let git = Git(a.folder), log = try git.history(limit: 5), files = try git.files(in: #require(log.first))
    #expect(try git.workingChanges().isEmpty); #expect(files.count == 7 && files.allSatisfy { $0.change == .added })
    #expect(log.map(\.subject) == ["chore: initialize task T-0001"]); #expect(log.first?.date != nil)
    try s.update(b) { $0.set("archived", "true") }
    #expect(try s.create(title: "third").id == "T-0003"); #expect(try s.load().map(\.id) == ["T-0001", "T-0002", "T-0003"])
    #expect(try FileManager.default.contentsOfDirectory(atPath: s.root.path).allSatisfy { !$0.hasPrefix(".creating") })
}

@Test func failedCreateLeavesNothingBehind() throws {
    let s = try temporaryStore(); defer { try? FileManager.default.removeItem(at: s.root) }
    try "broken".write(to: s.template.appendingPathComponent("PROGRESS.md"), atomically: true, encoding: .utf8)
    #expect(throws: TaskError.self) { try s.create(title: "x") }
    #expect(try FileManager.default.contentsOfDirectory(atPath: s.root.path) == ["_template"])
}

@Test func changesShowNewAndDeletedFilesWithoutStaging() throws {
    let s = try temporaryStore(); defer { try? FileManager.default.removeItem(at: s.root) }
    let t = try s.create(title: "x"), g = Git(t.folder)
    try write("# Log\n--- not a header\nনতুন\n", t, "LOG.md"); try write("a\n", t, "নতুন ফাইল.md"); try write("k", t, ".env.local")
    try FileManager.default.removeItem(at: t.folder.appendingPathComponent("BLOCKERS.md"))
    let c = try g.workingChanges()
    #expect(Dictionary(uniqueKeysWithValues: c.map { ($0.path.precomposedStringWithCanonicalMapping, $0.change) })
        == ["LOG.md": .modified, "নতুন ফাইল.md".precomposedStringWithCanonicalMapping: .added, "BLOCKERS.md": .deleted])
    #expect(try g.run(["diff", "--cached", "--name-only"]).isEmpty)
    #expect(try g.checkpoint(" half done ")); #expect(try !g.checkpoint("again"))
    let log = try g.history(limit: 5)
    #expect(try g.workingChanges().isEmpty); #expect(log.map(\.subject) == ["checkpoint: half done", "chore: initialize task T-0001"])
    #expect(try g.files(in: log[0]).count == 3); #expect(try g.history(limit: 1).count == 1)
    try write("x\n", t, "LOG.md")
    let removed = try #require(g.workingChanges().first)
    #expect(removed.path == "LOG.md"); #expect(removed.lines.contains { $0.kind == .removed && $0.text == "--- not a header" })
}

@Test func invalidHeaderIsListedAndNeverOverwritten() throws {
    let s = try temporaryStore(); defer { try? FileManager.default.removeItem(at: s.root) }
    let t = try s.create(title: "x"); try write("my notes", t, "PROGRESS.md")
    let broken = try #require(s.load().first)
    #expect(broken.problem != nil)
    #expect(throws: TaskError.self) { try s.update(broken) { $0.set("status", "done") } }
    #expect(try text(t, "PROGRESS.md") == "my notes")
}

@Test func updateKeepsNewerAgentEdits() throws {
    let s = try temporaryStore(); defer { try? FileManager.default.removeItem(at: s.root) }
    let t = try s.create(title: "x")
    try write(try text(t, "PROGRESS.md").replacingOccurrences(of: "Not started.", with: "Agent was here."), t, "PROGRESS.md")
    try s.update(t) { $0.set("status", "paused") }
    #expect(try text(t, "PROGRESS.md").contains("Agent was here.")); #expect(s.read(folder: t.folder)?.status == .paused)
}

@Test func searchMatchesFieldsTagsAndNotes() throws {
    let s = try temporaryStore(); defer { try? FileManager.default.removeItem(at: s.root) }
    let t = try s.create(title: "Fix login চালানো", project: "Website", tags: ["auth"])
    for q in ["", "t-0001", "LOGIN website", "#auth", "#au active", "চালানো", "p2"] { #expect(TaskStore.matches(t, q), "\(q)") }
    for q in ["#login", "login missing", "#website"] { #expect(!TaskStore.matches(t, q), "\(q)") }
    try write("# Log\nReserved SKU-IDs for Union\n", t, "LOG.md")
    #expect(s.searchNotes(t, "sku-ids for") == NoteMatch(file: "LOG.md", line: "Reserved SKU-IDs for Union")); #expect(s.searchNotes(t, "zzz") == nil)
}

@Test(.timeLimit(.minutes(1))) func manyGitCallsAtOnceDoNotDeadlock() async throws {
    let s = try temporaryStore(); defer { try? FileManager.default.removeItem(at: s.root) }
    let g = Git(try s.create(title: "x").folder)
    // Blocking calls that fill the shared pool, as well as queued ones.
    await withTaskGroup(of: Bool.self) { group in
        for i in 0..<60 { group.addTask { i % 2 == 0 ? (try? g.isDirty()) == false : (try? await g.background { try $0.isDirty() }.get()) == false } }
        for await ok in group { #expect(ok) }
    }
}

@Test func shippedRulesAreRefreshedOnlyWhenUnedited() throws {
    let s = try temporaryStore(); defer { try? FileManager.default.removeItem(at: s.root) }
    let rules = s.template.appendingPathComponent("AGENTS.md")
    try "my own rules".write(to: rules, atomically: true, encoding: .utf8); try s.prepare()
    #expect(try String(contentsOf: rules, encoding: .utf8) == "my own rules")
}

@Test func excerptIsShortAndReadable() {
    #expect(TaskStore.excerpt("\n## - Fix it\nmore") == "Fix it")
    let long = TaskStore.excerpt(String(repeating: "word ", count: 40))
    #expect(long.count <= 61 && long.hasSuffix("word…"))
}

@Test func planApprovalAndRepliesReachTheAgent() throws {
    let s = try temporaryStore(); defer { try? FileManager.default.removeItem(at: s.root) }
    var t = try s.create(description: "Limit orders per region")
    #expect(t.mode == .auto && !t.planApproved && t.waiting == nil)
    #expect(s.prompt(for: t).contains("If it is simple, just do it")); #expect(s.prompt(for: t).contains("STOP"))
    #expect(throws: TaskError.self) { try s.approvePlan(t) }

    try write("# Plan\n1. Table", t, "PLAN.md")
    try s.update(t) { $0.set("title", "Region limit"); $0.set("status", "Needs you"); $0.set("waiting_for", "plan") }
    t = try #require(s.read(folder: t.folder)); #expect(t.status == .needsYou && t.waiting == .plan && t.problem == nil)
    try s.reply("No entry means blocked", to: t)
    t = try #require(s.read(folder: t.folder)); #expect(t.status == .active && t.waiting == nil && !t.planApproved)
    #expect(try text(t, "PLAN.md").hasPrefix("# Plan\n1. Table\n\n## User's reply (")); #expect(try text(t, "PLAN.md").hasSuffix("No entry means blocked\n"))
    #expect(s.prompt(for: t).contains("STOP") && s.prompt(for: t).contains("and PLAN.md"))
    try s.approvePlan(t); t = try #require(s.read(folder: t.folder))
    #expect(t.planApproved && t.status == .ready); #expect(s.prompt(for: t).contains("I approved PLAN.md") && !s.prompt(for: t).contains("STOP"))

    try s.update(t) { $0.set("status", "needs_you"); $0.set("waiting_for", "answer") }
    try s.reply("Use 1600", to: #require(s.read(folder: t.folder))); #expect(try text(t, "BLOCKERS.md").hasSuffix("Use 1600\n"))
    #expect(try !s.prompt(for: s.create(description: "x", mode: .go)).contains("STOP")); #expect(try s.prompt(for: s.create(description: "x", mode: .plan)).contains("Plan first."))
}

@Test func promptsFollowTheNextStep() throws {
    let s = try temporaryStore(); defer { try? FileManager.default.removeItem(at: s.root) }
    var t = try s.create(description: "Limit orders"); #expect(s.roles(for: t) == [.work])
    func set(_ status: String, _ waiting: String) throws { try s.update(t) { $0.set("title", "Limit"); $0.set("status", status); $0.set("waiting_for", waiting) }; t = try #require(s.read(folder: t.folder)) }
    try set("needs_you", "plan"); #expect(s.roles(for: t) == [.work, .reviewCode]) // No PLAN.md yet.
    try write("# Plan", t, "PLAN.md"); #expect(s.roles(for: t) == [.reviewPlan, .work, .reviewCode])
    let plan = s.prompt(for: t)
    #expect(plan.contains("PLAN REVIEWER") && plan.contains("`status: ready`") && !plan.contains("step by step") && plan.contains(t.folder.path))
    try s.approvePlan(t); t = try #require(s.read(folder: t.folder)); #expect(s.roles(for: t) == [.work, .reviewPlan, .reviewCode])
    #expect(s.prompt(for: t).contains("Set `status: active`") && s.prompt(for: t).contains("approved PLAN.md says to open a PR"))
    try set("needs_you", "review"); let code = s.prompt(for: t)
    #expect(s.roles(for: t)[0] == .reviewCode && code.contains("Your role is REVIEWER") && code.contains("every step of PLAN.md") && !code.contains("I approved PLAN.md"))
}

@Test func headerChangesAreCommittedWithoutAnAgentsUnsavedNotes() throws {
    let s = try temporaryStore(); defer { try? FileManager.default.removeItem(at: s.root) }
    let t = try s.create(title: "x"), git = Git(t.folder)
    try write("draft", t, "LOG.md"); try git.run(["add", "LOG.md"]); try write("new", t, "NOTE.md")
    try s.update(t) { $0.set("status", "done"); $0.set("priority", "P1") }
    let last = try #require(git.history(limit: 5).first); #expect(last.subject == "user: status done, priority P1")
    #expect(try git.files(in: last).map(\.path) == ["PROGRESS.md"])
    #expect(try git.run(["status", "--porcelain"]) == "M  LOG.md\n?? NOTE.md\n") // Staged and new files stay as they were.

    try write(try text(t, "PROGRESS.md") + "half a sentence", t, "PROGRESS.md")
    try s.update(t) { $0.set("status", "active") }
    #expect(try git.history(limit: 5).first == last); #expect(s.read(folder: t.folder)?.status == .active)

    // A Git problem never blocks the change itself.
    try git.run(["add", "-A"]); try git.run(["commit", "-qm", "agent"]); try write("", t, ".git/index.lock")
    try s.update(t) { $0.set("status", "paused") }; #expect(s.read(folder: t.folder)?.status == .paused)
}

@Test func progressComesFromTheChecklistOnly() {
    let p = Progress.read("## Resume here\n- **Next step:** Review and merge.\n- [ ] not a step\n## Checklist\n- [x] One\n- [X] Two\n  - [ ] Three\n## Other\n- [ ] no\n")
    #expect(p.done == 2 && p.total == 3 && p.next == "Review and merge.")
    #expect(Progress.read("- [x] a\n- [ ] b\n").next == "b"); #expect(Progress.read("text").total == 0)
}

/// When this fails, add the previous version's hash to `Template.shipped`, not the current one.
@Test func currentTemplateIsNotListedAsOld() throws {
    for name in ["AGENTS.md", "PROGRESS.md"] {
        let hash = SHA256.hash(data: Data(Template.files[name]!.utf8)).map { String(format: "%02x", $0) }.joined()
        #expect(!Template.shipped.contains(hash))
    }
}

/// Runs the commands from AGENTS.md word for word, from inside a dirty code repo.
@Test func savingNotesCannotTouchACodeRepo() throws {
    let s = try temporaryStore(); defer { try? FileManager.default.removeItem(at: s.root) }
    let t = try s.create(description: "Fix login")
    let repo = s.root.appendingPathComponent("code"); try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
    try "a".write(to: repo.appendingPathComponent("app.txt"), atomically: true, encoding: .utf8)
    let code = Git(repo); try code.initialize(message: "first")
    try "unfinished".write(to: repo.appendingPathComponent("app.txt"), atomically: true, encoding: .utf8)
    let head = try code.run(["rev-parse", "HEAD"])

    let rules = try text(t, "AGENTS.md")
    #expect(!rules.contains("{{") && !rules.contains("recovered"))
    let commands = rules.split(separator: "\n").filter { $0.hasPrefix("git -C") }.joined(separator: " && ")
    #expect(commands.contains(t.folder.path) && s.prompt(for: t).contains(t.folder.path))
    func save() throws -> Int32 {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/sh"); p.arguments = ["-c", commands]; p.currentDirectoryURL = repo
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        try p.run(); p.waitUntilExit(); return p.terminationStatus
    }
    try write("done", t, "LOG.md")
    #expect(try save() == 0); #expect(try !Git(t.folder).isDirty())
    #expect(try code.run(["rev-parse", "HEAD"]) == head && code.isDirty())

    // Without its own .git, the command fails instead of climbing to a repo above it.
    try code.run(["init", "-q", s.root.path]); try FileManager.default.removeItem(at: t.folder.appendingPathComponent(".git"))
    #expect(try save() != 0); #expect((try? Git(s.root).run(["rev-parse", "-q", "--verify", "HEAD"])) == nil)
}

@Test func markdownBecomesBlocks() throws {
    let source = "---\nstatus: active\n---\n# Title\nLine one\nline two `code`\n\n- [x] done\n- [ ] open\n  1. inner\n\n     more\n\n> quote\n\n| A | B |\n| - | - |\n| 1 | |\n| `x` | ৩ |\n\n```sh\ngit status\n```\n\n---\nSee ![one](attachments/image-1.png)\n![two](a%20b.png)\n"
    let split = MarkdownBlock.body(of: source); #expect(split.hadHeader && split.text.hasPrefix("# Title"))
    let b = MarkdownBlock.parse(split.text), text = b.map { String($0.text.characters) }
    #expect(b.map(\.id) == Array(b.indices))
    #expect(b[0].kind == .heading(1) && text[0] == "Title"); #expect(b[1].kind == .paragraph && text[1] == "Line one line two code")
    #expect(b[2].marker == .checkbox(true) && text[2] == "done" && b[2].depth == 1); #expect(b[3].marker == .checkbox(false) && text[3] == "open")
    #expect(b[4].marker == .number(1) && b[4].depth == 2); #expect(b[5].marker == nil && b[5].depth == 2 && text[5] == "more"); #expect(b[6].quoted)
    guard case .table(let rows) = b[7].kind else { Issue.record("no table"); return }
    #expect(rows.map { $0.map { String($0.characters) } } == [["A", "B"], ["1", ""], ["x", "৩"]])
    #expect(b[8].kind == .code && text[8] == "git status\n"); #expect(b[9].kind == .rule)
    #expect(b.suffix(2).map(\.kind) == [.image("attachments/image-1.png"), .image("a b.png")])
    #expect(String(MarkdownBlock.parse("a\nb", keepLineBreaks: true)[0].text.characters) == "a\nb"); #expect(MarkdownBlock.parse("").isEmpty)
}
