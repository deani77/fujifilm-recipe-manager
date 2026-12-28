import Foundation
import Combine
import RecipeCore

/// An independent, offline copy of the shared recipe document. Camera I/O is
/// deliberately absent from this target, including discovery and bank selection.
@MainActor
final class MobileLibrary: ObservableObject {
    @Published private(set) var document = RecipeDocument()
    @Published private(set) var canSave = false
    @Published var error: String?
    @Published private(set) var notice: String?

    private let repository: LibraryRepository
    let backups: RecipeBackupStore

    static func localURL() -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FujifilmRecipeManager", isDirectory: true)
            .appendingPathComponent("library.json")
    }

    init(url: URL? = nil) {
        let location = url ?? Self.localURL()
        repository = LibraryRepository(url: location)
        backups = RecipeBackupStore(root: location.deletingLastPathComponent())
        reload()
    }

    func reload() {
        do {
            let loaded = try repository.load()
            document = loaded
            canSave = true
            notice = nil
            error = nil
        } catch {
            canSave = false
            self.error = error.localizedDescription
        }
    }

    private func requireLoaded() throws {
        guard canSave else { throw LibraryError.invalid("reload the library successfully before editing") }
    }

    private func commit(_ candidate: RecipeDocument, notice: String) throws {
        try requireLoaded()
        try repository.save(candidate)
        document = candidate // Publish only after the atomic save succeeds.
        self.notice = notice
        error = nil
    }

    @discardableResult
    func save(_ recipe: Recipe, isNew: Bool) throws -> UUID {
        try requireLoaded()
        let name = recipe.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw LibraryError.invalid("name is required") }
        var draft = recipe
        draft.name = name
        if isNew, let issue = CameraUploadPlanner.editingIssues(draft).first {
            throw LibraryError.invalid(issue)
        }
        let candidate = try document.saving(draft)
        try commit(candidate, notice: "Saved locally")
        return draft.id
    }

    func duplicate(_ recipe: Recipe) throws -> UUID {
        try requireLoaded()
        let copy = document.duplicating(recipe)
        try commit(document.saving(copy), notice: "Recipe duplicated")
        return copy.id
    }

    func delete(_ id: UUID) throws {
        try requireLoaded()
        guard document.recipes.contains(where: { $0.id == id }) else { return }
        var candidate = document
        candidate.recipes.removeAll { $0.id == id }
        try backups.save(document, kind: .library)
        try commit(candidate, notice: "Deleted. Recovery copy saved in Backups.")
    }

    /// First release deliberately refuses collisions rather than silently picking
    /// a winner. Identical imports are idempotent. Source and pre-change backups
    /// are retained even if the user later needs to resolve a name conflict.
    func importDocument(_ incoming: RecipeDocument) throws {
        try requireLoaded()
        try backups.save(incoming, kind: .imported)
        do {
            let candidate = try document.merging(incoming)
            if candidate != document {
                try backups.save(document, kind: .library)
                try commit(candidate, notice: "Recipes imported. Source and prior library backed up.")
            } else {
                notice = "Already in the library. Source backup saved."
                error = nil
            }
        } catch {
            notice = "Import not applied. Source retained in Backups."
            throw error
        }
    }

    func readImport(_ url: URL) throws -> RecipeDocument {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        return try RecipeBackupStore.read(url)
    }

    func exportData() throws -> Data {
        try requireLoaded()
        return try document.encoded()
    }
}

/// Separate value draft: unedited fields, including unknown/non-scalar metadata,
/// retain their exact JSON values. This mirrors the desktop editor semantics.
struct MobileRecipeDraft {
    let original: Recipe
    var name: String
    var author: String
    var source: String
    var notes: String
    var values: [String: String]

    init(_ recipe: Recipe) {
        original = recipe
        name = recipe.name
        author = recipe[text: "author"]
        source = recipe[text: "source"]
        notes = recipe[text: "notes"]
        values = recipe.parameters.mapValues(\.displayText)
    }

    func recipe() throws -> Recipe {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw LibraryError.invalid("name is required")
        }
        var result = original
        result.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if author != original[text: "author"] { result[text: "author"] = author }
        if source != original[text: "source"] { result[text: "source"] = source }
        if notes != original[text: "notes"] { result[text: "notes"] = notes }
        for spec in RecipeParameter.all {
            let input = values[spec.id] ?? ""
            if input != (original.parameters[spec.id]?.displayText ?? "") {
                guard original.parameters[spec.id]?.isEditableScalar != false else {
                    throw LibraryError.invalid("imported non-scalar value for \(spec.label) must be preserved")
                }
                result.parameters[spec.id] = try spec.parse(input)
            }
        }
        return result
    }

    var issues: [String] {
        do { return CameraUploadPlanner.editingIssues(try recipe()) }
        catch { return [error.localizedDescription] }
    }
}
