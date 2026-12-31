import Foundation

/// A pasted image, or a file such as a spreadsheet that keeps its own name.
public struct ImageData: Identifiable, Equatable, Sendable {
    public let id = UUID()
    public let data: Data
    public let ext: String
    /// The file's own name; nil for images, which are numbered.
    public let name: String?
    public init(data: Data, ext: String, name: String? = nil) { self.data = data; self.ext = ext; self.name = name }
}

extension TaskStore {
    public static let imageTypes: Set = ["png", "jpg", "jpeg", "gif", "webp"]
    /// Files that are attached when dropped or pasted. Others, such as code, insert their path.
    public static let documentTypes: Set = ["xlsx", "xls", "xlsm", "ods", "csv", "tsv", "pdf", "docx", "doc", "odt", "rtf", "pptx", "ppt", "zip"]

    /// Saves images as `attachments/image-N.ext`, and other files under their own name, and returns their relative paths.
    public func attach(_ images: [ImageData], in folder: URL) throws -> [String] {
        guard !images.isEmpty else { return [] }
        let dir = folder.appendingPathComponent("attachments")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let used = try FileManager.default.contentsOfDirectory(atPath: dir.path)
            .compactMap { Int($0.lowercased().replacingOccurrences(of: #"^image-(\d+)\..*$"#, with: "$1", options: .regularExpression)) }
        var n = used.max() ?? 0
        return try images.map { image in
            let path: String
            if let name = image.name { path = "attachments/" + Self.freeName(name, in: dir) } else { n += 1; path = "attachments/image-\(n).\(image.ext)" }
            try image.data.write(to: folder.appendingPathComponent(path), options: .atomic)
            return path
        }
    }

    public static func markdown(_ paths: [String]) -> String {
        paths.map { path in
            let name = (path as NSString).lastPathComponent as NSString
            if imageTypes.contains(name.pathExtension.lowercased()), name.range(of: " ").location == NSNotFound { return "![\(name.deletingPathExtension)](\(path))" }
            let label = (name as String).replacingOccurrences(of: #"([\[\]])"#, with: #"\\$1"#, options: .regularExpression)
            return "- [\(label)](<\(path)>)"
        }.joined(separator: "\n")
    }

    /// A safe name that does not replace an existing file: `scope.xlsx`, then `scope-2.xlsx`.
    private static func freeName(_ name: String, in dir: URL) -> String {
        var clean = name.components(separatedBy: CharacterSet(charactersIn: "/\\:<>").union(.controlCharacters)).joined(separator: "-")
        while clean.hasPrefix(".") { clean.removeFirst() }
        if clean.isEmpty { clean = "file" }
        let base = (clean as NSString).deletingPathExtension, ext = (clean as NSString).pathExtension
        var out = clean, n = 1
        while FileManager.default.fileExists(atPath: dir.appendingPathComponent(out).path) { n += 1; out = "\(base)-\(n)" + (ext.isEmpty ? "" : ".\(ext)") }
        return out
    }
}
