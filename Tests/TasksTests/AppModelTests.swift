import AppKit
import SwiftUI
import Testing
@testable import TaskCore
@testable import Tasks

@MainActor @Suite(.serialized) struct AppModelTests {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("tasks-app-\(UUID().uuidString)")

    func wait(_ what: String, _ ok: () -> Bool) async throws {
        for _ in 0..<100 { if ok() { return }; try await Task.sleep(for: .milliseconds(50)) }
        Issue.record("Timed out: \(what)")
    }
    func add(_ m: AppModel, _ title: String, project: String = "", tags: [String] = [], priority: TaskPriority = .p2) async throws {
        let t = try m.store.create(title: title, priority: priority, project: project, tags: tags)
        try await wait("task listed") { m.tasks.contains { $0.id == t.id } }
        m.select(t.id)
    }
    func disk(_ m: AppModel, _ file: String = "PROGRESS.md") -> String { (try? String(contentsOf: m.selected!.folder.appendingPathComponent(file), encoding: .utf8)) ?? "" }
    func outside(_ m: AppModel, _ text: String, _ file: String = "PROGRESS.md") throws {
        try text.write(to: m.selected!.folder.appendingPathComponent(file), atomically: true, encoding: .utf8)
    }

    @Test func createEditTagGroupSearchAndCheckpoint() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let m = AppModel(root: root)
        #expect(m.tasks.isEmpty && m.groups.isEmpty)
        try await add(m, "Fix auth", project: "Website", tags: ["auth", "Back End"], priority: .p1)
        try await add(m, "Renew passport")
        #expect(m.groups.map(\.title) == ["Website", "No project"]); #expect(m.selected?.name == "T-0002 Renew passport")
        m.select("T-0001")
        #expect(m.document?.url.lastPathComponent == "PROGRESS.md"); #expect(m.selected?.tags == ["auth", "back-end"])

        // Edit in Bangla, then save.
        let d = try #require(m.document)
        d.edited(d.text + "হলো চালানো\n"); #expect(d.isDirty)
        #expect(m.save()); #expect(!d.isDirty); #expect(disk(m).hasSuffix("হলো চালানো\n"))
        try await wait("dirty dot") { m.dirty.contains("T-0001") }
        try await wait("working diff") { m.changes.first?.path == "PROGRESS.md" }
        #expect(m.history.first?.subject == "chore: initialize task T-0001")

        // A status change keeps unsaved edits, and the open editor follows.
        d.edited(d.text + "more\n")
        m.setStatus(.paused, m.selected!)
        #expect(m.selected?.status == .paused); #expect(disk(m).contains("more\n")); #expect(d.text.contains("status: paused")); #expect(!d.isDirty)

        m.addTag("#Urgent", m.selected!); m.removeTag("auth", m.selected!)
        #expect(m.selected?.tags == ["back-end", "urgent"]); #expect(m.allTags == ["back-end", "urgent"])
        m.setProject("Personal", m.selected!)
        #expect(m.groups.map(\.title) == ["Personal", "No project"]); #expect(m.selected?.folder.lastPathComponent == "T-0001-fix-auth")

        m.search = "#urgent"; #expect(m.visible.map(\.id) == ["T-0001"])
        m.search = "চালানো"; try await wait("note search") { m.visible.map(\.id) == ["T-0001"] && !m.isSearchingNotes }
        m.clearFilters(); m.tagFilter = ["urgent"]; #expect(m.visible.count == 1); m.clearFilters()

        m.showChange("PROGRESS.md"); #expect(m.pane == .change("PROGRESS.md"))
        m.commitMessage = "half done"; m.commit()
        try await wait("checkpoint") { m.history.first?.subject == "checkpoint: half done" && !m.dirty.contains("T-0001") }
        #expect(m.changes.isEmpty && m.pane == .file && m.commitMessage.isEmpty && m.history.count == 2)
        m.showCommit(m.history[0]); try await wait("commit files") { m.commitFiles?.map(\.path) == ["PROGRESS.md"] }
        m.openLink(URL(string: "LOG.md")!, from: m.document!.url); #expect(m.pane == .file && m.document?.url.lastPathComponent == "LOG.md")
        m.openLink(URL(string: "missing.md")!, from: m.document!.url); #expect(m.error != nil); m.error = nil
        m.setArchived(true, m.selected!); #expect(m.visible.map(\.id) == ["T-0002"])
        m.statusFilter = .archived; #expect(m.visible.map(\.id) == ["T-0001"]); #expect(m.error == nil)
    }

    @Test func followsAgentsAndNeverLosesEdits() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let m = AppModel(root: root); try await add(m, "Live")
        let d = try #require(m.document)
        try outside(m, d.text.replacingOccurrences(of: "status: active", with: "status: blocked"))
        try await wait("live reload") { d.text.contains("status: blocked") && m.selected?.status == .blocked }
        try outside(m, "x", "new.md")
        try await wait("new file listed") { m.files.contains { $0.url.lastPathComponent == "new.md" } }

        d.edited(d.text + "mine\n")
        let theirs = d.saved + "theirs\n"
        try outside(m, theirs)
        try await wait("conflict") { d.conflict == theirs }
        #expect(!m.save()); #expect(disk(m) == theirs); #expect(d.text.hasSuffix("mine\n")); m.error = nil
        #expect(m.save(overwrite: true)); #expect(disk(m).hasSuffix("mine\n")); #expect(d.conflict == nil)

        // A save that races an agent before the watcher reports it is refused too.
        d.edited(d.text + "again\n"); try outside(m, "agent\n")
        #expect(!m.save()); #expect(disk(m) == "agent\n")
        d.replace("agent\n"); m.error = nil

        // A task made by copying a folder in appears by itself.
        try FileManager.default.copyItem(at: m.selected!.folder, to: root.appendingPathComponent("T-0009-copied"))
        try await wait("new task") { m.tasks.contains { $0.id == "T-0009" } }
        try FileManager.default.removeItem(at: root.appendingPathComponent("T-0009-copied"))
        try await wait("removed task") { !m.tasks.contains { $0.id == "T-0009" } }
    }

    @Test func describeThenAgentNamesIt() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let m = AppModel(root: root)
        #expect(m.saveProject(Project(name: "Website", details: "Online shop.", folders: ["/code/api"]), old: ""))
        #expect(m.composeProject == "Website" && m.selection == nil); #expect(m.groups.map(\.title) == ["Website"])
        #expect(!m.saveProject(Project(name: "website"), old: "")); m.error = nil

        m.composeText = "  "; m.send(); #expect(m.tasks.isEmpty)
        let words = "Login fails after 5 minutes, title: {{TITLE}}\n\n# keep this\nসমস্যা হলো টোকেন"
        m.composeText = words; m.composeFolders = ["/code/ui", "/code/api"]; m.send()
        let t = try #require(m.selected)
        #expect(m.composeText.isEmpty && m.composeFolders.isEmpty && m.error == nil)
        #expect(t.id == "T-0001" && !t.isNamed && t.project == "Website" && t.folder.lastPathComponent == "T-0001")
        #expect(t.title == "Login fails after 5 minutes, title: {{TITLE}}"); #expect(disk(m, "README.md") == "# T-0001\n\n\(words)\n")
        #expect(m.document?.text.contains(words) == true); #expect(disk(m).contains("archived: false\n"))
        #expect(disk(m).contains("| /code/api | | | |\n| /code/ui | | | |"))
        let prompt = m.store.prompt(for: t)
        #expect(prompt.contains("has no title") && prompt.contains("_projects/website.md") && prompt.contains(t.folder.path))

        // The agent fills in the header; the app follows, and the folder stays put.
        try outside(m, disk(m).replacingOccurrences(of: "title:", with: "title: Fix login token expiry").replacingOccurrences(of: "tags: []", with: "tags: [auth]"))
        try await wait("named") { m.selected?.isNamed == true && m.selected?.title == "Fix login token expiry" && m.selected?.tags == ["auth"] }
        #expect(m.selected?.folder.path == t.folder.path); #expect(!m.store.prompt(for: m.selected!).contains("has no title"))

        // Renaming a project moves its tasks and keeps its notes.
        m.editProject("Website"); var p = try #require(m.projectForm); p.name = "Webshop"
        #expect(m.saveProject(p, old: "Website")); #expect(m.projects == ["Webshop"]); #expect(m.selected?.project == "Webshop")
        #expect(m.storedProjects.first?.details == "Online shop.")
    }

    @Test func waitingTasksRiseToTheTopAndResume() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let m = AppModel(root: root); let old = NSPasteboard.general.string(forType: .string); defer { copyText(old ?? "") }
        try await add(m, "Other", project: "Personal")
        m.compose(in: "Website"); m.composeText = "Limit orders"; m.composeMode = .plan; m.send()
        #expect(m.selected?.mode == .plan && m.composeMode == .auto)
        try outside(m, "# Plan\n", "PLAN.md")
        try outside(m, disk(m).replacingOccurrences(of: "status: active", with: "status: needs_you").replacingOccurrences(of: "waiting_for:", with: "waiting_for: plan").replacingOccurrences(of: "title:", with: "title: Region limit"))
        try await wait("needs you") { m.selected?.waiting == .plan }
        #expect(m.groups.map(\.title) == ["Needs you", "Personal", "Website"])
        m.approvePlan(m.selected!)
        #expect(m.selected?.planApproved == true && m.selected?.status == .ready && m.error == nil); #expect(m.groups.map(\.title) == ["Personal", "Website"])
        #expect(NSPasteboard.general.string(forType: .string)?.contains("I approved PLAN.md") == true)
    }

    @Test func deletingKeepsOtherWorkAndNeverReusesIDs() async throws {
        let bin = root.appendingPathExtension("trash")
        defer { try? FileManager.default.removeItem(at: root); try? FileManager.default.removeItem(at: bin) }
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let m = AppModel(root: root)
        m.moveToTrash = { try FileManager.default.moveItem(at: $0, to: bin.appendingPathComponent($0.lastPathComponent)) }
        #expect(m.saveProject(Project(name: "Website"), old: ""))
        try await add(m, "One", project: "Website"); try await add(m, "Two", project: "Website"); try await add(m, "Three", project: "Personal")
        m.setArchived(true, m.tasks.first { $0.id == "T-0001" }!)

        m.delete(m.selected!)
        #expect(m.selection == nil && m.document == nil && m.tasks.map(\.id) == ["T-0001", "T-0002"])
        #expect(FileManager.default.fileExists(atPath: bin.appendingPathComponent("T-0003-three/.git").path))
        m.composeText = "Next"; m.send(); #expect(m.selected?.id == "T-0004")

        m.projectFilter = "Website"; m.deleteProject("Website")
        #expect(m.projects == ["Personal"] && m.projectFilter == nil && m.error == nil)
        #expect(m.tasks.count == 3 && m.tasks.filter { $0.project.isEmpty }.map(\.id) == ["T-0001", "T-0002"])
        #expect(FileManager.default.fileExists(atPath: bin.appendingPathComponent("website.md").path))

        // If the Trash fails, the project and the task both stay.
        #expect(m.saveProject(Project(name: "Locked"), old: ""))
        try await add(m, "Four", project: "Locked"); try outside(m, "no header")
        m.moveToTrash = { _ in throw TaskError("no trash") }
        m.deleteProject("Locked"); #expect(m.error != nil); #expect(m.storedProjects.map(\.name) == ["Locked"]); m.error = nil
        m.delete(m.selected!); #expect(m.error != nil && m.selected != nil)
    }

    static func picture(_ color: NSColor, _ type: NSBitmapImageRep.FileType = .png) -> Data {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 80, pixelsHigh: 60, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        color.setFill(); NSRect(x: 0, y: 0, width: 80, height: 60).fill(); NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: type, properties: [:])!
    }

    @Test func pasteboardImagesAreRecognized() throws {
        let board = NSPasteboard(name: .init("tasks-test-\(UUID().uuidString)")); defer { board.releaseGlobally() }
        var got: [ImageData] = []
        let (_, view) = PasteTextView.make(); view.onImages = { got += $0 }
        func put(_ items: [(NSPasteboard.PasteboardType, Data)]) { got = []; board.clearContents(); for (t, d) in items { board.setData(d, forType: t) } }

        put([(.png, Self.picture(.red))]); #expect(view.readSelection(from: board, type: .png)); #expect(got.map(\.ext) == ["png"])
        put([(.tiff, Self.picture(.red, .tiff))]); #expect(view.readSelection(from: board, type: .tiff)); #expect(got.first?.ext == "png" && NSImage(data: got[0].data) != nil)
        // Copied cells carry text and a picture: keep the text.
        put([(.string, Data("Total 1600".utf8)), (.png, Self.picture(.red))]); #expect(ImageData.read(board).isEmpty)

        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: root) }
        let jpg = root.appendingPathComponent("a.JPG"), txt = root.appendingPathComponent("b.txt")
        try Self.picture(.blue, .jpeg).write(to: jpg); try Data("x".utf8).write(to: txt)
        got = []; board.clearContents(); board.writeObjects([jpg as NSURL, txt as NSURL]); #expect(view.readSelection(from: board, type: .fileURL)); #expect(got.map(\.ext) == ["jpg"])
        got = []; board.clearContents(); board.writeObjects([txt as NSURL]); #expect(view.readSelection(from: board, type: .fileURL)); #expect(got.isEmpty && view.string.hasSuffix("b.txt"))
        #expect(view.readablePasteboardTypes.contains(.png))
    }

    @Test func imagesReachTheTaskAndTheAgent() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let old = NSPasteboard.general.string(forType: .string); defer { copyText(old ?? "") }
        let m = AppModel(root: root), red = ImageData(data: Self.picture(.red), ext: "png"), blue = ImageData(data: Self.picture(.blue, .jpeg), ext: "jpg")
        m.composeText = "This button is broken"; m.composeImages = [red, blue]; m.send()
        let t = try #require(m.selected)
        #expect(m.composeImages.isEmpty && t.title == "This button is broken" && m.error == nil)
        #expect(disk(m, "README.md") == "# T-0001\n\nThis button is broken\n\n## Attached images\n\n![image-1](attachments/image-1.png)\n![image-2](attachments/image-2.jpg)\n")
        #expect(try Data(contentsOf: t.folder.appendingPathComponent("attachments/image-1.png")) == red.data)
        #expect(try !Git(t.folder).isDirty()); #expect(m.store.prompt(for: t).contains("Look at the images in \(t.folder.path)/attachments"))

        // Pasting into a file in a subfolder links correctly; code files refuse.
        try FileManager.default.createDirectory(at: t.folder.appendingPathComponent("docs"), withIntermediateDirectories: true)
        try outside(m, "", "docs/a.md"); try outside(m, "", "x.sql")
        #expect(m.attach([red], to: Document(t.folder.appendingPathComponent("docs/a.md"))) == "![image-3](../attachments/image-3.png)")
        #expect(m.attach([red], to: Document(t.folder.appendingPathComponent("x.sql"))) == nil && m.error != nil); m.error = nil

        m.setStatus(.needsYou, t); #expect(m.reply("", images: [blue], to: m.selected!)); #expect(disk(m, "BLOCKERS.md").hasSuffix("![image-4](attachments/image-4.jpg)\n"))
        m.compose(in: ""); m.composeImages = [red]; m.send(); #expect(m.selected?.title == "See the attached images.")
        m.composeText = "No image"; m.compose(in: ""); m.send(); #expect(!m.store.prompt(for: m.selected!).contains("Look at the images"))
    }

    @Test func documentsKeepTheirNameAndReachTheAgent() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("source"); try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        let sheet = source.appendingPathComponent("Order scope (v2).xlsx"), photo = source.appendingPathComponent("a.png"), code = source.appendingPathComponent("a.swift"), bytes = Data([0x50, 0x4B, 3, 4, 0, 255])
        try bytes.write(to: sheet); try Self.picture(.red).write(to: photo); try Data("x".utf8).write(to: code)

        // Dropped together, neither is lost. Code files and folders still insert their path.
        let board = NSPasteboard(name: .init("tasks-test-\(UUID().uuidString)")); defer { board.releaseGlobally() }
        var got: [ImageData] = []
        let (_, view) = PasteTextView.make(); view.onImages = { got += $0 }
        board.clearContents(); board.writeObjects([sheet as NSURL, photo as NSURL])
        #expect(view.readSelection(from: board, type: .fileURL) && got.map(\.name) == [sheet.lastPathComponent, nil] && view.string.isEmpty)
        for url in [code, source] { board.clearContents(); board.writeObjects([url as NSURL]); #expect(ImageData.read(board).isEmpty) }

        let m = AppModel(root: root.appendingPathComponent("tasks"))
        m.composeText = "Make the workbook"; m.composeImages = got; m.attachToNewTask([sheet, code, source])
        #expect(m.composeImages.count == 4 && m.error?.contains("source") == true); m.error = nil
        m.send()
        let t = try #require(m.selected), files = t.folder.appendingPathComponent("attachments")
        #expect(disk(m, "README.md").hasSuffix("## Attached files\n\n- [Order scope (v2).xlsx](<attachments/Order scope (v2).xlsx>)\n![image-1](attachments/image-1.png)\n- [Order scope (v2)-2.xlsx](<attachments/Order scope (v2)-2.xlsx>)\n- [a.swift](<attachments/a.swift>)\n"))
        #expect(try Data(contentsOf: files.appendingPathComponent(sheet.lastPathComponent)) == bytes)
        #expect(try !Git(t.folder).isDirty()); #expect(m.store.prompt(for: t).contains("Open the files in \(files.path)"))

        m.setStatus(.needsYou, t); #expect(m.reply("", images: [ImageData(data: bytes, ext: "xlsx", name: "../x.xlsx")], to: m.selected!))
        #expect(FileManager.default.fileExists(atPath: files.appendingPathComponent("-x.xlsx").path) && disk(m, "BLOCKERS.md").contains("(<attachments/-x.xlsx>)"))
    }

    @Test func dividersResizeOnlyTheirNeighbors() {
        let all = PanelLayout.order, auto: [PanelSection: CGFloat] = [.changes: 160, .history: 100]
        func layout(_ open: [PanelSection], _ chosen: [PanelSection: CGFloat] = [:], _ space: CGFloat = 600) -> [PanelSection: CGFloat] {
            PanelLayout.heights(open: open, chosen: chosen, automatic: auto, available: space)
        }
        let start = layout(all); #expect(start == [.explorer: 340, .changes: 160, .history: 100])
        let top = PanelLayout.drag(start, above: .explorer, below: .changes, by: -100)
        #expect(top == [.explorer: 240, .changes: 260, .history: 100] && layout(all, top) == top)
        let low = PanelLayout.drag(start, above: .changes, below: .history, by: -50)
        #expect(low == [.explorer: 340, .changes: 110, .history: 150] && layout(all, low) == low)
        // It stops at the minimum instead of pushing a section out of view.
        #expect(PanelLayout.drag(start, above: .explorer, below: .changes, by: 999)[.changes] == 84)
        #expect(PanelLayout.drag(start, above: .explorer, below: .changes, by: -999)[.explorer] == 50)

        // With Changes closed, the lower divider resizes Explorer and History; closed neighbors can't be dragged.
        let n = PanelLayout.neighbors(of: .history, open: [.explorer, .history]); #expect(n?.above == .explorer && n?.below == .history)
        #expect(PanelLayout.neighbors(of: .changes, open: [.changes, .history]) == nil)
        #expect(layout([.changes, .history])[.history] == 440 && layout([.changes])[.changes] == 600 && layout([]).isEmpty)
        // A big chosen size still fits a small window.
        let small = layout(all, [.changes: 500, .history: 400], 300); #expect(small.values.reduce(0, +) == 300 && small[.explorer]! >= 50 && small[.changes]! >= 84)
    }

    @Test func draggingTheDividerWithTheMouseResizes() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let m = AppModel(root: root), closed = m.closedSections; defer { m.closedSections = closed; m.resetSectionHeights() }
        m.closedSections = []; m.resetSectionHeights()
        try await add(m, "Drag"); try await wait("history") { m.history.count == 1 }
        let host = NSHostingView(rootView: SidePanel(model: m, task: m.selected!)), size = NSSize(width: 300, height: 700)
        let w = NSWindow(contentRect: NSRect(origin: NSPoint(x: -5000, y: 0), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.contentView = host; w.orderBack(nil); defer { w.close() }
        try await Task.sleep(for: .milliseconds(400))
        func mouse(_ type: NSEvent.EventType, _ y: CGFloat) async throws {
            w.sendEvent(NSEvent.mouseEvent(with: type, location: NSPoint(x: 150, y: 700 - y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
            try await Task.sleep(for: .milliseconds(40))
        }
        func drag(from y: CGFloat, by distance: CGFloat) async throws {
            try await mouse(.leftMouseDown, y)
            for step in 1...10 { try await mouse(.leftMouseDragged, y + distance * CGFloat(step) / 10) }
            try await mouse(.leftMouseUp, y + distance)
        }
        // Explorer 442, Changes 110, History 50, so the upper divider is 474 points from the top.
        try await drag(from: 474.5, by: -100)
        #expect(m.sectionHeights == [.explorer: 342, .changes: 210, .history: 50])
        // Grabbing just above the line, over the file list, works too.
        try await drag(from: 371, by: 50)
        #expect(m.sectionHeights == [.explorer: 392, .changes: 160, .history: 50])
        // The lower divider: 32 + 392 + 1 + 32 + 160 = 617.
        try await drag(from: 617.5, by: -40)
        #expect(m.sectionHeights == [.explorer: 392, .changes: 120, .history: 90])
        #expect(m.closedSections.isEmpty)
    }

    /// Set TASKS_SNAPSHOTS=<folder> to save pictures for a visual check.
    @Test func pagesRender() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let m = AppModel(root: root)
        #expect(m.saveProject(Project(name: "Website", details: "Online shop and its admin pages."), old: ""))
        try await add(m, "Fix auth timeout", project: "Website", tags: ["auth"]); try await add(m, "বাংলা রিপোর্ট", project: "Website")
        m.composeText = "Users get logged out after five minutes. Find out why and fix it."; m.send()
        let named = AppModel(root: root); named.select("T-0003"); named.composeText = ""
        try outside(named, "# Plan: login timeout\n\n## Goal\nKeep users signed in for a full shift.\n\n## Decisions for you\n1. Session length: I recommend 8 hours.\n", "PLAN.md")
        try outside(named, disk(named).replacingOccurrences(of: "status: active", with: "status: needs_you").replacingOccurrences(of: "waiting_for:", with: "waiting_for: plan").replacingOccurrences(of: "title:", with: "title: Fix early logout").replacingOccurrences(of: "- [ ] First step", with: "- [x] Find the cause\n- [ ] Refresh the token\n- [ ] Test"))
        try await wait("plan ready") { named.selected?.waiting == .plan }
        try outside(named, "# F01 · Opening the register\n\n**Start with location labels** if users see rows but wait for place names.\nThis reviews `a1b2c3d4` and [the log](LOG.md).\n\n## Findings\n\n- [x] Location names need a lookup per ID\n- [ ] Hidden columns delay rows\n  1. Measure `GET /geo/{id}`\n  2. বাংলা নোট: হলো চালানো\n\n| Path | Branch | Files |\n| --- | --- | --- |\n| `web-app` | main | |\n| api-server | feat/limit | 3 |\n\n> Ranking reflects potential work.\n\n```sh\ngit status\n```\n", "F01.md")
        named.preview = true; named.openFile(named.selected!.folder.appendingPathComponent("F01.md"))
        try await wait("changes listed") { named.changes.count == 3 }
        m.compose(in: "Website"); m.composeText = "This button does nothing on the order list"; m.composeImages = [ImageData(data: Self.picture(.systemTeal), ext: "png"), ImageData(data: Self.picture(.systemOrange), ext: "png"), ImageData(data: Data("x".utf8), ext: "xlsx", name: "Order scope.xlsx")]
        let size = NSSize(width: 1160, height: 700)
        for (name, view, fixed) in [("window", AnyView(ContentView(model: m)), true), ("unnamed", AnyView(ContentView(model: named)), true), ("start", AnyView(StartPage(model: m)), true), ("project", AnyView(ProjectForm(model: m, project: Project(name: "", folders: ["/Users/me/Code/app"]))), false), ("tag", AnyView(TagForm(model: m, id: "T-0001")), false)] {
            let host = NSHostingView(rootView: view)
            let w = NSWindow(contentRect: NSRect(origin: NSPoint(x: -5000, y: 0), size: fixed ? size : host.fittingSize), styleMask: [.titled], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false; w.contentView = host; w.orderBack(nil)
            try await Task.sleep(for: .milliseconds(300))
            #expect(host.bounds.width > 100)
            if let folder = ProcessInfo.processInfo.environment["TASKS_SNAPSHOTS"], let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplay(in: host.bounds, to: rep)
                try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(folder)/page-\(name).png"))
            }
            w.close()
        }
    }

    @Test func returnSendsAndMarkedTextDoesNot() async throws {
        var text = "", sent = 0, height: CGFloat = 0
        let box = ComposerText(text: Binding(get: { text }, set: { text = $0 }), height: Binding(get: { height }, set: { height = $0 })) { sent += 1 }
        let c = box.makeCoordinator(), view = NSTextView(); view.delegate = c
        view.insertText("হলো", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(text == "হলো"); #expect(c.textView(view, doCommandBy: #selector(NSResponder.insertNewline(_:)))); #expect(sent == 1)
        #expect(!c.textView(view, doCommandBy: #selector(NSResponder.deleteBackward(_:))))
    }
}
