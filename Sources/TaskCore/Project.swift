import Foundation

/// Optional notes for a project, stored as `<root>/_projects/<name>.md`.
/// Tasks still point to a project by name, so a project also works without this file.
public struct Project: Equatable, Sendable {
    public var name: String
    public var details: String
    public var folders: [String]
    public var file: URL?
    public init(name: String, details: String = "", folders: [String] = [], file: URL? = nil) {
        self.name = name; self.details = details; self.folders = folders; self.file = file
    }
}

extension TaskStore {
    public var projectsFolder: URL { root.appendingPathComponent("_projects") }

    public func loadProjects() -> [Project] {
        let files = (try? FileManager.default.contentsOfDirectory(at: projectsFolder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "md" }.sorted { $0.path < $1.path }.compactMap { url in
            guard let text = try? String(contentsOf: url, encoding: .utf8), let h = Header(text), let name = h["name"], !name.isEmpty else { return nil }
            return Project(name: name, details: h.body.trimmingCharacters(in: .whitespacesAndNewlines), folders: h.list("folders"), file: url)
        }
    }

    /// Creates the project's file, or updates it when `file` is set.
    @discardableResult
    public func save(_ p: Project) throws -> Project {
        var p = p
        p.name = p.name.components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        guard !p.name.isEmpty else { throw TaskError("Enter a project name.") }
        if loadProjects().contains(where: { $0.name.caseInsensitiveCompare(p.name) == .orderedSame && $0.file != p.file }) {
            throw TaskError("A project named \(p.name) already exists.")
        }
        try FileManager.default.createDirectory(at: projectsFolder, withIntermediateDirectories: true)
        var h = p.file.flatMap { try? String(contentsOf: $0, encoding: .utf8) }.flatMap(Header.init) ?? Header("---\nname:\nfolders: []\n---\n")!
        h.set("name", p.name); h.set("folders", list: p.folders)
        h.body = "\n" + p.details.trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
        if p.file == nil {
            let base = Self.slug(p.name)
            var url = projectsFolder.appendingPathComponent(base + ".md"), n = 2
            while FileManager.default.fileExists(atPath: url.path) { url = projectsFolder.appendingPathComponent("\(base)-\(n).md"); n += 1 }
            p.file = url
        }
        try write(h.text, to: p.file!)
        return p
    }
}
