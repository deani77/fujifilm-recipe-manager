import Foundation

public enum RecipeBackupKind: String, CaseIterable {
    case download = "camera-downloads", beforeUpload = "upload-snapshots"
    case library = "library-snapshots", imported = "import-snapshots"

    public var label: String {
        switch self {
        case .download: return "Camera download"
        case .beforeUpload: return "Before camera upload"
        case .library: return "Before library change"
        case .imported: return "Imported document"
        }
    }
}

public struct RecipeBackup: Identifiable {
    public var id: URL { url }
    public let url: URL
    public let date: Date
    public let kind: RecipeBackupKind
}

/// Immutable recovery documents are independent of recipe-name uniqueness.
/// Existing upload-snapshots remain discoverable; no migration or pruning is needed.
public struct RecipeBackupStore {
    public let root: URL
    public init(root: URL) { self.root = root.standardizedFileURL.resolvingSymlinksInPath() }

    public func newURL(kind: RecipeBackupKind) -> URL {
        root.appendingPathComponent(kind.rawValue)
            .appendingPathComponent("\(kind.rawValue)-\(UUID().uuidString).json")
    }

    @discardableResult
    public func save(_ document: RecipeDocument, kind: RecipeBackupKind) throws -> URL {
        let url = newURL(kind: kind)
        try Self.save(document, to: url)
        return url
    }

    public static func save(_ document: RecipeDocument, to url: URL) throws {
        let bytes = try document.encoded()
        #if os(Windows)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try WindowsStorage.savePrivate(bytes, to: url)
        #else
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                               attributes: [.posixPermissions: 0o700])
        try bytes.write(to: url, options: .withoutOverwriting)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        #endif
        guard try Data(contentsOf: url) == bytes else {
            throw LibraryError.invalid("the saved recipe backup could not be verified")
        }
    }

    public func entries() throws -> [RecipeBackup] {
        var entries: [RecipeBackup] = []
        for kind in RecipeBackupKind.allCases {
            let folder = root.appendingPathComponent(kind.rawValue)
            guard FileManager.default.fileExists(atPath: folder.path) else { continue }
            for url in try FileManager.default.contentsOfDirectory(at: folder,
                includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .creationDateKey]) where url.pathExtension == "json" {
                let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .creationDateKey])
                guard values.isRegularFile == true, values.isSymbolicLink != true else { continue }
                entries.append(RecipeBackup(url: url, date: values.creationDate ?? .distantPast, kind: kind))
            }
        }
        return entries.sorted { $0.date == $1.date ? $0.url.path < $1.url.path : $0.date > $1.date }
    }

    public static func read(_ url: URL) throws -> RecipeDocument {
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= RecipeDocument.maximumBytes else { throw LibraryError.tooLarge }
        return try RecipeDocument(data: Data(contentsOf: url))
    }
}
