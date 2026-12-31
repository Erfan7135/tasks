import Foundation

/// How much the person wants to steer a task before work starts.
public enum PlanMode: String, CaseIterable, Sendable {
    case auto, plan, go
}

/// Why a task has the `needs_you` status.
public enum Waiting: String, Sendable {
    case plan, answer, review
}

/// What the person wants the next agent to do.
public enum PromptRole: CaseIterable, Sendable {
    /// Start, continue, or build an approved plan.
    case work
    /// Check and correct PLAN.md; someone else builds it.
    case reviewPlan
    /// Check finished work against the plan or request.
    case reviewCode
}

/// Progress read from the notes agents already keep in PROGRESS.md.
public struct Progress: Equatable, Sendable {
    public var done = 0, total = 0
    public var next = ""

    static func read(_ body: String) -> Progress {
        var p = Progress(), firstOpen = "", inChecklist = false
        let hasSection = body.contains("## Checklist")
        for raw in body.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("## ") { inChecklist = line.hasPrefix("## Checklist"); continue }
            if let r = line.range(of: "**Next step:**") { p.next = line[r.upperBound...].trimmingCharacters(in: .whitespaces) }
            guard inChecklist || !hasSection, let mark = ["- [ ] ", "- [x] ", "- [X] ", "* [ ] ", "* [x] ", "* [X] "].first(where: line.hasPrefix) else { continue }
            p.total += 1
            if mark.contains("[ ]") { if firstOpen.isEmpty { firstOpen = String(line.dropFirst(mark.count)) } } else { p.done += 1 }
        }
        if p.next.isEmpty { p.next = firstOpen }
        return p
    }
}

extension TaskStore {
    public func planFile(_ t: TaskItem) -> URL { t.folder.appendingPathComponent("PLAN.md") }

    public func hasPlan(_ t: TaskItem) -> Bool {
        (try? String(contentsOf: planFile(t), encoding: .utf8))?.contains { !$0.isWhitespace } == true
    }

    public func approvePlan(_ t: TaskItem) throws {
        guard hasPlan(t) else { throw TaskError("There is no PLAN.md to approve yet.") }
        try update(t) { $0.set("plan", "approved"); $0.set("status", TaskStatus.ready.rawValue); $0.set("waiting_for", "") }
    }

    /// Saves the person's reply where the next agent will read it, and makes the task active again.
    public func reply(_ text: String, images: [ImageData] = [], to t: TaskItem) throws {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || !images.isEmpty else { return }
        let url = t.waiting == .plan && hasPlan(t) ? planFile(t) : t.folder.appendingPathComponent("BLOCKERS.md")
        let old = FileManager.default.fileExists(atPath: url.path) ? try String(contentsOf: url, encoding: .utf8) : ""
        let pictures = try attach(images, in: t.folder)
        if !pictures.isEmpty { text += (text.isEmpty ? "" : "\n\n") + Self.markdown(pictures) }
        try write(old + (old.isEmpty || old.hasSuffix("\n") ? "" : "\n") + "\n## User's reply (\(Self.now()))\n\n\(text)\n", to: url)
        try update(t) { $0.set("status", TaskStatus.active.rawValue); $0.set("waiting_for", "") }
    }

    /// The prompts that make sense for a task now, with the likeliest next step first.
    public func roles(for t: TaskItem) -> [PromptRole] {
        let next: PromptRole = t.status == .needsYou && t.waiting == .plan && hasPlan(t) ? .reviewPlan : t.status == .needsYou && t.waiting == .review ? .reviewCode : .work
        return [next] + PromptRole.allCases.filter { $0 != next && ($0 != .reviewPlan || hasPlan(t)) && ($0 != .reviewCode || t.isNamed) }
    }

    /// The part of the agent prompt that says whether to plan, stop, or build.
    func approach(for t: TaskItem) -> String {
        let propose = """
        write PLAN.md (goal, steps, decisions I need to make with your recommendation for each, risks), \
        set `status: needs_you` and `waiting_for: plan`, save your notes (step 5), and STOP. Change no product code until I approve
        """
        if t.planApproved { return "I approved PLAN.md. Set `status: active`, then follow it step by step and tick off the checklist as you go. If it must change in a way that matters, stop and ask me again." }
        switch t.mode {
        case .plan: return "Plan first. Before any product code, \(propose)."
        case .go: return "Do it without stopping for plan approval. Write any assumption you make in BLOCKERS.md, and still stop before anything that is hard to undo."
        case .auto: return "If no work has started yet, judge the size first. If it is simple, just do it. If it \(Self.bigger), \(propose)."
        }
    }

    static let bigger = "touches more than one repo, changes a database, permissions, or an API, is hard to undo, or leaves a business rule unclear"
}
