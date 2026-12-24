import Foundation
import RecipeCore

// All commands operate on bounded stdin. No camera transport or network service.
// Documents use base64 in the edit/merge envelope to avoid accidentally changing
// numbers/unknown fields while marshaling between .NET and Swift.
struct Request: Decodable {
    var document: Data
    var incoming: Data?
    var id: UUID?
    var name: String?
    var author: String?
    var notes: String?
    var settings: [String: String]?
}

func input(max: Int) throws -> Data {
    var bytes = Data()
    while let chunk = try FileHandle.standardInput.read(upToCount: min(65536, max + 1 - bytes.count)),
          !chunk.isEmpty {
        bytes.append(chunk)
        guard bytes.count <= max else { throw LibraryError.tooLarge }
    }
    return bytes
}

func edited(_ request: Request, duplicate: Bool = false) throws -> RecipeDocument {
    let document = try RecipeDocument(data: request.document)
    var recipe: Recipe
    if let id = request.id {
        guard let old = document.recipes.first(where: { $0.id == id }) else {
            throw LibraryError.invalid("recipe not found")
        }
        recipe = duplicate ? document.duplicating(old) : old
    } else {
        guard !duplicate else { throw LibraryError.invalid("recipe not found") }
        recipe = Recipe()
    }
    if let name = request.name { recipe.name = name }
    if let author = request.author {
        guard recipe.fields["author"] == nil || recipe.fields["author"]?.string != nil else {
            throw LibraryError.invalid("non-text author is preserved")
        }
        recipe[text: "author"] = author
    }
    if let notes = request.notes {
        guard recipe.fields["notes"] == nil || recipe.fields["notes"]?.string != nil else {
            throw LibraryError.invalid("non-text notes are preserved")
        }
        recipe[text: "notes"] = notes
    }
    var parameters = recipe.parameters
    for (key, value) in request.settings ?? [:] {
        guard let descriptor = RecipeParameter.all.first(where: { $0.id == key }),
              parameters[key] == nil || parameters[key]?.isEditableScalar == true else {
            throw LibraryError.invalid("unknown or non-scalar setting is preserved")
        }
        if let parsed = try descriptor.parse(value) {
            if !descriptor.choices.isEmpty && descriptor.bounds == nil &&
                !descriptor.choices.contains(parsed.displayText) {
                throw LibraryError.invalid("unsupported choice for \(descriptor.label)")
            }
            parameters[key] = parsed
        } else { parameters.removeValue(forKey: key) }
    }
    recipe.parameters = parameters
    return try document.saving(recipe)
}

func privateRepository(_ path: String) throws -> (LibraryRepository, RecipeDocument) {
    let url = URL(fileURLWithPath: path)
    let parent = url.deletingLastPathComponent()
    // Never silently change permissions on an existing user directory.
    if FileManager.default.fileExists(atPath: parent.path) &&
        !WindowsStorage.isPrivateDirectory(parent) {
        throw LibraryError.invalid("local library directory is not private")
    }
    let repo = LibraryRepository(url: url)
    let current = try repo.load()
    guard WindowsStorage.isPrivateDirectory(parent) else {
        throw LibraryError.invalid("local library directory could not be verified")
    }
    return (repo, current)
}

do {
    let args = Array(CommandLine.arguments.dropFirst())
    guard let operation = args.first else { throw LibraryError.invalid("missing command") }
    let result: RecipeDocument
    switch operation {
    case "camera-archive":
        guard args.count == 1 else { throw LibraryError.invalid("unexpected arguments") }
        result = try WindowsCameraArchive.decode(input(max: 65536))
    case "normalize":
        guard args.count == 1 else { throw LibraryError.invalid("unexpected arguments") }
        result = try RecipeDocument(data: input(max: RecipeDocument.maximumBytes))
    case "edit", "duplicate", "merge", "delete":
        guard args.count == 1 else { throw LibraryError.invalid("unexpected arguments") }
        let request = try JSONDecoder().decode(Request.self, from: input(max: 15 * 1024 * 1024))
        if operation == "merge" {
            guard let incoming = request.incoming else { throw LibraryError.invalid("missing incoming document") }
            result = try RecipeDocument(data: request.document).merging(RecipeDocument(data: incoming))
        } else if operation == "delete" {
            var document = try RecipeDocument(data: request.document)
            guard let id = request.id, let index = document.recipes.firstIndex(where: { $0.id == id }) else {
                throw LibraryError.invalid("recipe not found")
            }
            document.recipes.remove(at: index)
            result = document
        } else { result = try edited(request, duplicate: operation == "duplicate") }
    case "load-local":
        guard args.count == 2 else { throw LibraryError.invalid("expected one local library path") }
        result = try privateRepository(args[1]).1
    case "save-local":
        guard args.count == 2 else { throw LibraryError.invalid("expected one local library path") }
        let request = try JSONDecoder().decode(Request.self, from: input(max: 15 * 1024 * 1024))
        guard let baseline = request.incoming else { throw LibraryError.invalid("missing loaded baseline") }
        result = try RecipeDocument(data: request.document)
        guard !result.hasDuplicateNames else { throw LibraryError.invalid("resolve duplicate names before saving") }
        _ = try result.encoded()
        let (repo, current) = try privateRepository(args[1])
        guard try current.encoded() == RecipeDocument(data: baseline).encoded() else { throw LibraryError.conflict }
        // Immutable recovery copy before changing the managed library.
        let store = RecipeBackupStore(root: repo.url.deletingLastPathComponent().appendingPathComponent("backups"))
        try store.save(current, kind: .library)
        try repo.save(result)
    case "save-new":
        guard args.count == 2 else { throw LibraryError.invalid("expected one output path") }
        result = try RecipeDocument(data: input(max: RecipeDocument.maximumBytes))
        guard !result.hasDuplicateNames else {
            throw LibraryError.invalid("resolve duplicate names before saving")
        }
        // Validate encoding before touching the destination. Never replace an existing file.
        try RecipeBackupStore.save(result, to: URL(fileURLWithPath: args[1]))
    default:
        throw LibraryError.invalid("unsupported command")
    }
    try FileHandle.standardOutput.write(contentsOf: result.encoded())
} catch {
    // No full document data or local path is emitted. The client maps nonzero
    // exit status to a user-facing error and keeps its prior draft intact.
    let message = (error as? LibraryError)?.errorDescription ?? "The recipe operation failed."
    try? FileHandle.standardError.write(contentsOf: Data(message.utf8))
    exit(1)
}
