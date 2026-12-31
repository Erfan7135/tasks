import Foundation

public struct Commit: Identifiable, Equatable, Sendable {
    public let id, hash, subject, author: String
    public let date: Date?
}

/// Runs the system `git` against one task folder.
public struct Git: Sendable {
    public let folder: URL
    public init(_ folder: URL) { self.folder = folder }

    private static let queue: OperationQueue = {
        let q = OperationQueue(); q.maxConcurrentOperationCount = 3; q.qualityOfService = .userInitiated
        return q
    }()

    /// Runs blocking Git work away from Swift's small shared thread pool.
    public func background<T: Sendable>(_ work: @escaping @Sendable (Git) throws -> T) async -> Result<T, Error> {
        await withCheckedContinuation { c in Self.queue.addOperation { c.resume(returning: Result { try work(self) }) } }
    }

    @discardableResult
    func run(_ args: [String], env extra: [String: String] = [:]) throws -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        p.arguments = ["-c", "core.quotepath=false", "-c", "commit.gpgsign=false", "-c", "core.hooksPath=/dev/null",
                       "-c", "core.fsmonitor=false"] + args
        p.currentDirectoryURL = folder
        var env = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("GIT_") }
        env["GIT_OPTIONAL_LOCKS"] = "0" // never race an agent for index.lock
        env["GIT_TERMINAL_PROMPT"] = "0"
        env["GIT_CEILING_DIRECTORIES"] = folder.deletingLastPathComponent().path
        p.environment = env.merging(extra) { $1 }
        let out = Pipe(), err = Pipe()
        p.standardOutput = out; p.standardError = err; p.standardInput = FileHandle.nullDevice
        try p.run()
        nonisolated(unsafe) var errData = Data()
        let done = DispatchSemaphore(value: 0)
        // A dedicated thread: a pool thread may never come free if callers already fill the pool.
        Thread.detachNewThread { errData = err.fileHandleForReading.readDataToEndOfFile(); done.signal() }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        done.wait(); p.waitUntilExit()
        guard p.terminationStatus == 0 else {
            throw TaskError("git \(args.first ?? ""): " + String(decoding: errData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return String(decoding: data, as: UTF8.self)
    }

    /// Uses the person's own Git identity, or a local fallback if none is set.
    private func commit(_ message: String, only file: String? = nil) throws {
        let known = (try? run(["config", "user.email"])) != nil
        try run((known ? [] : ["-c", "user.name=Tasks", "-c", "user.email=tasks@localhost"]) + ["commit", "-q", "-m", message] + (file.map { ["--only", "--", $0] } ?? []))
    }

    public func initialize(message: String) throws {
        try run(["init", "-q", "-b", "main"])
        try run(["add", "-A"])
        try commit(message)
    }

    public func isDirty() throws -> Bool { try !run(["status", "--porcelain", "-z"]).isEmpty }

    /// Commits everything not ignored. Returns false when there was nothing to commit.
    public func checkpoint(_ note: String) throws -> Bool {
        guard try isDirty() else { return false }
        try run(["add", "-A"])
        let note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        try commit("checkpoint: " + (note.isEmpty ? "progress saved" : note))
        return true
    }

    /// The file's text in the last commit, or nil if there is none.
    func committed(_ file: String) -> String? { try? run(["show", "HEAD:./\(file)"]) }

    /// Commits one file and leaves everything else, staged or not, as it was.
    func commit(file: String, _ message: String) throws { try commit(message, only: file) }

    private static let diffOptions = ["--no-color", "--no-ext-diff", "--src-prefix=a/", "--dst-prefix=b/"]
    private var hasHead: Bool { (try? run(["rev-parse", "-q", "--verify", "HEAD"])) != nil }

    /// Everything not committed yet, including new files.
    public func workingChanges() throws -> [DiffFile] {
        guard try isDirty() else { return [] }
        // A temporary index lets new files appear in the diff without staging them for real.
        let index = FileManager.default.temporaryDirectory.appendingPathComponent("tasks-index-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: index) }
        try? FileManager.default.copyItem(at: folder.appendingPathComponent(".git/index"), to: index)
        let env = ["GIT_INDEX_FILE": index.path]
        try run(["add", "-A", "-N"], env: env)
        let base = hasHead ? "HEAD" : "4b825dc642cb6eb9a060e54bf8d69288fbee4904"
        return DiffFile.parse(try run(["diff"] + Self.diffOptions + [base], env: env))
    }

    /// Newest first.
    public func history(limit: Int) throws -> [Commit] {
        guard hasHead else { return [] }
        let dates = ISO8601DateFormatter()
        return try run(["log", "-n", "\(limit)", "--format=%H%x00%h%x00%s%x00%an%x00%cI"]).split(separator: "\n").compactMap { line in
            let f = line.components(separatedBy: "\0")
            return f.count == 5 ? Commit(id: f[0], hash: f[1], subject: f[2], author: f[3], date: dates.date(from: f[4])) : nil
        }
    }

    public func files(in commit: Commit) throws -> [DiffFile] {
        DiffFile.parse(try run(["show", "--format=", "--first-parent", "-m", "--root"] + Self.diffOptions + [commit.id]))
    }
}
