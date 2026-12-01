import AppKit
import SwiftUI
import RecipeCore

@main
struct RecipeManagerApp: App {
    @NSApplicationDelegateAdaptor(RecipeManagerAppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup("Fujifilm Recipe Manager") {
            LibraryView(model: appDelegate.library)
        }
    }
}

@MainActor
final class RecipeManagerAppDelegate: NSObject, NSApplicationDelegate {
    lazy var library = LibraryModel()
    private var showingQuitWarning = false

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard library.isDownloading || library.isUploading else { return .terminateNow }
        if !showingQuitWarning {
            showingQuitWarning = true
            DispatchQueue.main.async { [self] in
                let alert = NSAlert()
                alert.messageText = "Camera transfer in progress"
                alert.informativeText = "The app is staying open so it can finish the transfer and verify the original camera slot. You can quit when the transfer finishes or reports an error."
                alert.addButton(withTitle: "OK")
                alert.runModal()
                showingQuitWarning = false
            }
        }
        return .terminateCancel
    }
}

struct LibraryView: View {
    @ObservedObject var model: LibraryModel
    @State private var search = ""
    @State private var editing: Recipe?
    @State private var deleting: Recipe?
    @State private var showInspector = false
    @State private var confirmDownload = false
    @State private var uploading: Recipe?
    @State private var showBackups = false
    @State private var showCompatibility = false
    @State private var pendingBackupImport: URL?
    private var selected: Recipe? { model.document.recipes.first { $0.id == model.selectedID } }
    private var filtered: [Recipe] {
        model.document.recipes(matching: search)
    }
    private func recipeSubtitle(_ recipe: Recipe) -> String {
        let simulation = recipe.parameters["filmSimulation"]?.displayText ?? "Simulation unspecified"
        guard case .number(let slot)? = recipe.fields["cameraImport"]?.object?["bank"] else { return simulation }
        return "\(simulation) · C\(NSDecimalNumber(decimal: slot).stringValue)"
    }

    var body: some View {
        NavigationSplitView {
            VStack(alignment: .leading, spacing: 0) {
                List(selection: $model.selectedID) {
                    ForEach(filtered) { recipe in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(recipe.name).font(.headline)
                            Text(recipeSubtitle(recipe))
                                .font(.caption).foregroundStyle(.secondary)
                        }.padding(.vertical, 4).tag(recipe.id)
                            .contextMenu {
                                Button("Delete recipe…", systemImage: "trash", role: .destructive) { deleting = recipe }
                                    .disabled(!model.canEdit)
                            }
                    }
                }.searchable(text: $search, prompt: "Find a recipe or author")
                    .onDeleteCommand { if model.canEdit { deleting = selected } }
                HStack {
                    Text("\(model.document.recipes.count) recipes").font(.caption)
                    Button("Delete selected recipe", systemImage: "trash") { deleting = selected }
                        .labelStyle(.iconOnly).buttonStyle(.borderless)
                        .help("Delete selected recipe (a recovery copy is kept)")
                        .disabled(!model.canEdit || selected == nil)
                    Spacer()
                    Image(systemName: "internaldrive").foregroundStyle(.secondary)
                    Text("Offline library").font(.caption).foregroundStyle(.secondary)
                }.padding(12)
            }.navigationTitle("Recipes").navigationSplitViewColumnWidth(min: 230, ideal: 280)
        } detail: {
            if let selected {
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(selected.name).font(.largeTitle).bold()
                            Text(selected.parameters["filmSimulation"]?.displayText ?? "Film simulation unspecified")
                                .font(.title3).foregroundStyle(.secondary)
                        }
                        HStack {
                            Button("Edit", systemImage: "pencil") { editing = selected }
                            Button("Duplicate", systemImage: "plus.square.on.square") { model.duplicate(selected) }
                            Button("Export recipe", systemImage: "square.and.arrow.up") { model.exportDocument(recipe: selected) }
                            Button("Upload to camera…", systemImage: "arrow.up.to.line") { uploading = selected }
                            Spacer()
                            Button("Delete", systemImage: "trash", role: .destructive) { deleting = selected }
                        }.disabled(!model.canEdit)
                        if !selected[text: "author"].isEmpty { LabeledContent("Author", value: selected[text: "author"]) }
                        if !selected[text: "source"].isEmpty { LabeledContent("Source", value: selected[text: "source"]) }
                        Divider()
                        Grid(alignment: .leading, horizontalSpacing: 36, verticalSpacing: 12) {
                            ForEach(RecipeParameter.all) { spec in
                                if let value = selected.parameters[spec.id] {
                                    GridRow { Text(spec.label).foregroundStyle(.secondary); Text(value.displayText) }
                                }
                            }
                        }
                        if !selected[text: "notes"].isEmpty {
                            Text("Notes").font(.headline)
                            Text(selected[text: "notes"])
                        }
                        Text("X-M5 · C1–C4 import tested on firmware 1.30. Upload is experimental and requires a destination preview and confirmation.")
                            .font(.callout).foregroundStyle(.secondary)
                        Text("Recipe exports are not camera settings backups.").font(.caption).foregroundStyle(.secondary)
                    }.padding(32).frame(maxWidth: 820, alignment: .leading).frame(maxWidth: .infinity, alignment: .leading)
                }.textSelection(.enabled)
            } else {
                ContentUnavailableView {
                    Label(model.canSave ? "Your recipe notebook" : "Library unavailable", systemImage: "camera.filters")
                } description: {
                    Text(model.canSave ? "Create a recipe or import a Recipe Manager JSON library. Everything stays on this Mac." : "Reload after resolving the file error. The existing library will not be overwritten.")
                } actions: {
                    if model.canSave { Button("Create recipe") { editing = Recipe() }.buttonStyle(.borderedProminent).disabled(!model.canEdit) }
                }
            }
        }
        .frame(minWidth: 950, minHeight: 650)
        .toolbar {
            Button("New recipe", systemImage: "plus") { editing = Recipe() }.disabled(!model.canEdit)
            Menu("Library", systemImage: "folder") {
                Button("Import JSON…") { model.importDocument() }.disabled(!model.canEdit)
                Button("Export library…") { model.exportDocument() }.disabled(!model.canEdit)
                Button("Recipe backups…") { showBackups = true }.disabled(model.isBusy)
                Button("Resolve duplicate names…") { model.resolveDuplicateNames() }
                    .disabled(!model.canEdit || !model.document.hasDuplicateNames)
                Button("Camera compatibility…") { showCompatibility = true }.disabled(model.isBusy)
                Divider()
                Button("Reload from disk") { model.reload() }.disabled(model.isBusy)
            }
            .accessibilityLabel("Library")
            .help("Import, export or reload your recipe library")
            Button("Download C1–C4", systemImage: "arrow.down.to.line") { confirmDownload = true }
                .disabled(!model.canEdit || editing != nil)
                .confirmationDialog("Download C1–C4 from the camera?", isPresented: $confirmDownload, titleVisibility: .visible) {
                    Button("Download C1–C4") { model.downloadCameraRecipes() }
                } message: {
                    Text("Connect one X-M5 in USB RAW CONV./BACKUP RESTORE mode and keep an untouched official settings backup. The app cycles through the edit slots and restores the original selection.")
                }
            Button("Camera inspector", systemImage: "camera") { showInspector = true }
                .disabled(model.isBusy || editing != nil)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 4) {
                if model.document.hasDuplicateNames {
                    Button("This library contains duplicate names. Review and resolve…") { model.resolveDuplicateNames() }
                        .disabled(!model.canEdit).font(.caption)
                }
                if let notice = model.notice { Text(notice).font(.caption).foregroundStyle(.secondary) }
            }.padding(8)
        }
        .sheet(item: $editing) { recipe in
            RecipeEditor(recipe: recipe, isNew: !model.document.recipes.contains { $0.id == recipe.id }) {
                model.save($0) ? nil : model.message ?? "Unable to save the library."
            }
        }
        .sheet(isPresented: $showInspector) { InspectorView() }
        .sheet(item: $uploading) { recipe in UploadRecipeView(recipe: recipe, library: model) }
        .sheet(isPresented: $showBackups, onDismiss: {
            if let url = pendingBackupImport {
                pendingBackupImport = nil
                DispatchQueue.main.async { model.importBackup(url) }
            }
        }) {
            BackupsView(library: model) { url in pendingBackupImport = url; showBackups = false }
        }
        .sheet(isPresented: $showCompatibility) { CompatibilityView() }
        .alert("Library error", isPresented: Binding(get: { model.message != nil && editing == nil && !showBackups }, set: { if !$0 { model.message = nil } })) {
            Button("OK") { model.message = nil }
        } message: { Text(model.message ?? "") }
        .confirmationDialog("Delete \(deleting?.name ?? "recipe")?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            Button("Delete recipe", role: .destructive) { if let recipe = deleting { model.delete(recipe.id) }; deleting = nil }
        } message: { Text("This removes the local library entry after saving a recovery copy in Recipe backups. It does not change your camera.") }
    }
}
