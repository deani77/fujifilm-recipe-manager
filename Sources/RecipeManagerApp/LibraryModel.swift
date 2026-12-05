import AppKit
import SwiftUI
import UniformTypeIdentifiers
import RecipeCore
import RecipeCameraTransport

@MainActor
final class LibraryModel: ObservableObject {
    @Published private(set) var document = RecipeDocument()
    @Published private(set) var canSave = false
    @Published var selectedID: UUID?
    @Published var message: String?
    @Published var notice: String?
    @Published private(set) var isDownloading = false
    @Published var isUploading = false
    @Published private(set) var isReviewing = false
    var isBusy: Bool { isDownloading || isUploading || isReviewing }
    var canEdit: Bool { canSave && !isBusy }
    var backups: RecipeBackupStore { RecipeBackupStore(root: repository.url.deletingLastPathComponent()) }
    let cameraConnection = CameraConnection()
    private var cameraDownload: CameraDownload?
    let repository: LibraryRepository
    init() {
        let root: URL
        if let custom = ProcessInfo.processInfo.environment["RECIPE_MANAGER_LIBRARY_PATH"] {
            root = URL(fileURLWithPath: custom)
        } else {
            root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("FujifilmRecipeManager/library.json")
        }
        repository = LibraryRepository(url: root)
        reload()
    }
    func reload() {
        do {
            document = try repository.load()
            canSave = true
            if !document.recipes.contains(where: { $0.id == selectedID }) { selectedID = document.recipes.first?.id }
            notice = nil; message = nil
        } catch { canSave = false; message = error.localizedDescription }
    }
    @discardableResult func commit(_ candidate: RecipeDocument) -> Bool {
        guard canSave else { message = "Reload the library successfully before editing."; return false }
        do {
            try repository.save(candidate); document = candidate
            if !document.recipes.contains(where: { $0.id == selectedID }) { selectedID = document.recipes.first?.id }
            message = nil; notice = "Saved locally"; return true
        }
        catch { message = error.localizedDescription; return false }
    }
    func save(_ recipe: Recipe) -> Bool {
        guard canEdit else { return false }
        do {
            let candidate = try document.saving(recipe)
            if commit(candidate) { selectedID = recipe.id; return true }
        } catch { message = error.localizedDescription }
        return false
    }
    func duplicate(_ recipe: Recipe) { _ = save(document.duplicating(recipe)) }
    func resolveDuplicateNames() {
        guard canEdit else { return }
        isReviewing = true
        defer { isReviewing = false }
        do {
            let candidate = try document.resolvingDuplicateNames(resolve: resolveConflict)
            if candidate != document {
                try backups.save(document, kind: .library)
                if commit(candidate) { notice = "Duplicate names resolved. The original library is in Recipe backups." }
            }
        } catch LibraryError.cancelled { notice = "Cancelled. The library has not changed." }
        catch { message = error.localizedDescription }
    }
    func delete(_ id: UUID) {
        guard canEdit, document.recipes.contains(where: { $0.id == id }) else { return }
        var candidate = document
        candidate.recipes.removeAll { $0.id == id }
        do {
            try backups.save(document, kind: .library)
            if commit(candidate) { notice = "Recipe deleted. Recovery copy saved in Recipe backups." }
        } catch { message = error.localizedDescription }
    }
    func downloadCameraRecipes() {
        guard canEdit else { return }
        isDownloading = true
        notice = "Downloading C1–C4…"
        let download = CameraDownload(connection: cameraConnection) { [weak self] result in
            guard let self else { return }
            self.cameraDownload = nil
            self.isDownloading = false
            self.notice = nil
            do {
                self.importRecipes(try result.get(), kind: .download)
            } catch {
                self.message = error.localizedDescription
            }
        }
        cameraDownload = download
        download.start()
    }

    func importDocument() {
        guard canEdit else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]; panel.allowsMultipleSelection = false
        panel.message = "Recognise existing recipes by name. Review differences before replacing an entry."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do {
            importRecipes(try RecipeBackupStore.read(url), kind: .imported)
        } catch { message = error.localizedDescription }
    }

    func importBackup(_ url: URL) {
        guard canEdit else { return }
        do { importRecipes(try RecipeBackupStore.read(url), kind: .imported) }
        catch { message = error.localizedDescription }
    }

    private func importRecipes(_ incoming: RecipeDocument, kind: RecipeBackupKind) {
        guard canEdit else { return }
        isReviewing = true
        defer { isReviewing = false }
        var savedBackup = false
        do {
            // Save every bank, including duplicate names, before library resolution.
            try backups.save(incoming, kind: kind)
            savedBackup = true
            let unique = try document.resolvingDuplicateNames(resolve: resolveConflict)
            let candidate = try unique.merging(incoming, resolve: resolveConflict)
            let added = candidate.recipes.filter { entry in !document.recipes.contains { $0.id == entry.id } }.count
            let updated = candidate.recipes.filter { entry in document.recipes.contains { $0.id == entry.id && $0 != entry } }.count
            if candidate != document {
                try backups.save(document, kind: .library)
                guard commit(candidate) else {
                    notice = "Source saved in Recipe backups. Library unchanged."
                    return
                }
            }
            if let first = incoming.recipes.first {
                selectedID = document.recipes.first(where: { $0.nameKey == first.nameKey })?.id ?? selectedID
            }
            message = nil
            notice = "\(added) added, \(updated) updated. Existing matches kept once. Source saved in Recipe backups."
        } catch LibraryError.cancelled {
            notice = "Library unchanged. \(savedBackup ? "Source saved in Recipe backups." : "")"
        } catch {
            message = error.localizedDescription
            if savedBackup { notice = "Source saved in Recipe backups. Library unchanged." }
        }
    }

    private func resolveConflict(_ existing: Recipe, _ incoming: Recipe) -> RecipeConflictResolution {
        let alert = NSAlert()
        alert.messageText = "Review recipe: \(existing.name)"
        let keys = Set(existing.parameters.keys).union(incoming.parameters.keys).sorted()
        var changes = keys.compactMap { key -> String? in
            guard existing.parameters[key] != incoming.parameters[key] else { return nil }
            let label = RecipeParameter.all.first { $0.id == key }?.label ?? key
            return "\(label): \(existing.parameters[key]?.displayText ?? "Not specified") → \(incoming.parameters[key]?.displayText ?? "Not specified")"
        }
        if existing.name != incoming.name { changes.insert("Name: \(existing.name) → \(incoming.name)", at: 0) }
        func text(_ value: JSONValue?) -> String {
            guard let value else { return "Not specified" }
            let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            return (try? encoder.encode(value)).flatMap { String(data: $0, encoding: .utf8) } ?? value.displayText
        }
        for key in Set(existing.fields.keys).union(incoming.fields.keys).sorted()
            where !["id", "name", "parameters"].contains(key) && existing.fields[key] != incoming.fields[key] {
            changes.append("\(key):\nCurrent: \(text(existing.fields[key]))\nIncoming: \(text(incoming.fields[key]))")
        }
        alert.informativeText = "This name or ID is already in your library. Current → incoming.\nUse incoming replaces this entry, including its metadata. Recovery copies are kept in Recipe backups. Cancel leaves the entire library unchanged."
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 580, height: 240))
        let comparison = NSTextView(frame: scroll.bounds)
        comparison.isEditable = false; comparison.isRichText = false
        comparison.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        comparison.string = changes.joined(separator: "\n\n")
        comparison.autoresizingMask = [.width]
        scroll.documentView = comparison; scroll.hasVerticalScroller = true
        alert.accessoryView = scroll
        alert.addButton(withTitle: "Keep current")
        alert.addButton(withTitle: "Use incoming")
        alert.addButton(withTitle: "Cancel import")
        switch alert.runModal() {
        case .alertFirstButtonReturn: return .keepExisting
        case .alertSecondButtonReturn: return .useIncoming
        default: return .cancel
        }
    }
    func exportDocument(recipe: Recipe? = nil) {
        var output = document
        if let recipe { output.recipes = [recipe] }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = recipe == nil ? "Recipe Library.json" : "Recipe.json"
        panel.message = "This exports library recipes only. It is not a camera settings backup."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do {
            // Avoid bypassing repository locking/backup rules through the export panel.
            guard url.standardizedFileURL.resolvingSymlinksInPath() != repository.url.standardizedFileURL.resolvingSymlinksInPath() else {
                throw LibraryError.invalid("choose an export location outside the live library file")
            }
            try output.encoded().write(to: url, options: .atomic)
            notice = "Exported locally"
        } catch { message = error.localizedDescription }
    }
}
