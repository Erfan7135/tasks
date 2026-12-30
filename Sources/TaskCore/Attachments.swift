import Foundation

public struct ImageData: Identifiable, Equatable, Sendable {
    public let id = UUID()
    public let data: Data
    public let ext: String
    public init(data: Data, ext: String) { self.data = data; self.ext = ext }
}

extension TaskStore {
    public static let imageTypes: Set = ["png", "jpg", "jpeg", "gif", "webp"]

    /// Saves images as `attachments/image-N.ext` in a task folder and returns their relative paths.
    public func attach(_ images: [ImageData], in folder: URL) throws -> [String] {
        guard !images.isEmpty else { return [] }
        let dir = folder.appendingPathComponent("attachments")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let used = try FileManager.default.contentsOfDirectory(atPath: dir.path)
            .compactMap { Int($0.lowercased().replacingOccurrences(of: #"^image-(\d+)\..*$"#, with: "$1", options: .regularExpression)) }
        var n = used.max() ?? 0
        return try images.map { image in
            n += 1
            let path = "attachments/image-\(n).\(image.ext)"
            try image.data.write(to: folder.appendingPathComponent(path), options: .atomic)
            return path
        }
    }

    public static func markdown(_ paths: [String]) -> String {
        paths.map { "![\((($0 as NSString).lastPathComponent as NSString).deletingPathExtension)](\($0))" }.joined(separator: "\n")
    }
}
