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
                        HStack(spacing: 10) {
                            Image(systemName: "camera.filters").font(.title3).accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 5) {
                                Text(recipe.name).font(.headline)
                                Text(recipeSubtitle(recipe)).font(.caption)
                            }
                        }.foregroundStyle(model.selectedID == recipe.id ? RecipeTheme.teal : RecipeTheme.text)
                            .padding(.vertical, 8).tag(recipe.id)
                            .listRowBackground(model.selectedID == recipe.id ? RecipeTheme.turquoise : Color.clear)
                            .contextMenu {
                                Button("Delete recipe…", systemImage: "trash", role: .destructive) { deleting = recipe }
                                    .disabled(!model.canEdit)
                            }
                    }
                }.listStyle(.sidebar).tint(RecipeTheme.turquoise)
                    .scrollContentBackground(.hidden).background(RecipeTheme.panel)
                    .searchable(text: $search, prompt: "Find a recipe or author")
                    .onDeleteCommand { if model.canEdit { deleting = selected } }
                HStack {
                    Text("\(model.document.recipes.count) recipes").font(.caption)
                    Button("Delete selected recipe", systemImage: "trash") { deleting = selected }
                        .labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(RecipeTheme.error)
                        .help("Delete selected recipe (a recovery copy is kept)")
                        .disabled(!model.canEdit || selected == nil)
                    Spacer()
                    Image(systemName: "internaldrive").foregroundStyle(RecipeTheme.muted)
                    Text("Local library").font(.caption).foregroundStyle(RecipeTheme.muted)
                        .help("Recipes stay on this Mac. Camera connection is required only for transfers.")
                }.padding(12).background(RecipeTheme.panel)
            }.navigationTitle("Recipes").navigationSplitViewColumnWidth(min: 230, ideal: 280)
        } detail: {
            if let selected {
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                Circle().fill(RecipeTheme.pink).frame(width: 6, height: 6).accessibilityHidden(true)
                                Text("RECIPE LIBRARY").font(.caption.weight(.semibold)).tracking(1.8)
                            }.foregroundStyle(RecipeTheme.teal)
                            Text(selected.name).font(.largeTitle).bold().foregroundStyle(RecipeTheme.teal)
                            Text(selected.parameters["filmSimulation"]?.displayText ?? "Film simulation unspecified")
                                .font(.title3).foregroundStyle(RecipeTheme.teal)
                        }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
                            .background(RecipeTheme.aqua, in: RoundedRectangle(cornerRadius: 16))
                        HStack {
                            Button("Edit", systemImage: "pencil") { editing = selected }.buttonStyle(RecipePrimaryButtonStyle())
                            Button("Duplicate", systemImage: "plus.square.on.square") { model.duplicate(selected) }
                            Button("Export recipe", systemImage: "square.and.arrow.up") { model.exportDocument(recipe: selected) }
                            Button("Upload to camera…", systemImage: "arrow.up.to.line") { uploading = selected }
                            Spacer()
                            Button("Delete", systemImage: "trash", role: .destructive) { deleting = selected }.foregroundStyle(RecipeTheme.error)
                        }.disabled(!model.canEdit)
                        if !selected[text: "author"].isEmpty { LabeledContent("Author", value: selected[text: "author"]) }
                        if !selected[text: "source"].isEmpty { LabeledContent("Source", value: selected[text: "source"]) }
                        Divider()
                        Grid(alignment: .leading, horizontalSpacing: 36, verticalSpacing: 12) {
                            ForEach(RecipeParameter.all) { spec in
                                if let value = selected.parameters[spec.id] {
                                    GridRow { Text(spec.label).foregroundStyle(RecipeTheme.muted); Text(value.displayText) }
                                }
                            }
                        }
                        .recipePanel()
                        if !selected[text: "notes"].isEmpty {
                            Text("Notes").font(.headline)
                            Text(selected[text: "notes"])
                        }
                        Text("X-M5 · C1–C4 import tested on firmware 1.30. Upload is experimental and requires a destination preview and confirmation.")
                            .font(.callout).foregroundStyle(RecipeTheme.muted)
                        Text("Recipe exports are not camera settings backups.").font(.caption).foregroundStyle(RecipeTheme.muted)
                    }.padding(32).frame(maxWidth: 820, alignment: .leading).frame(maxWidth: .infinity, alignment: .leading)
                }.textSelection(.enabled)
            } else {
                ContentUnavailableView {
                    Label(model.canSave ? "Your recipe notebook" : "Library unavailable", systemImage: "camera.filters")
                } description: {
                    Text(model.canSave ? "Create a recipe or import a Recipe Manager JSON library. Everything stays on this Mac." : "Reload after resolving the file error. The existing library will not be overwritten.")
                } actions: {
                    if model.canSave { Button("Create recipe") { editing = Recipe() }.buttonStyle(RecipePrimaryButtonStyle()).disabled(!model.canEdit) }
                }
            }
        }
        .recipeSurface()
        .frame(minWidth: 1050, minHeight: 700)
        .toolbar {
            // Keep native macOS toolbar controls and existing library persistence.
            // Related actions are grouped without importing Windows-only storage or USB code.
            ToolbarItemGroup(placement: .automatic) {
                Button("New recipe", systemImage: "plus") { editing = Recipe() }
                    .buttonStyle(RecipePrimaryButtonStyle())
                    .help("Create a recipe in your local library")
                    .disabled(!model.canEdit)
                Menu("Recipe files", systemImage: "folder") {
                    Button("Import JSON…") { model.importDocument() }
                        .help("Add recipes from a Recipe Manager JSON file")
                        .disabled(!model.canEdit)
                    Button("Export library…") { model.exportDocument() }
                        .help("Save a separate JSON copy of the library")
                        .disabled(!model.canEdit)
                }
                .accessibilityLabel("Recipe files")
                .help("Import and export recipe JSON files")
            }
            ToolbarItem(placement: .automatic) {
                Menu("Library", systemImage: "books.vertical") {
                    Button("Recipe backups…") { showBackups = true }
                        .help("View and recover local recipe-library backups")
                        .disabled(model.isBusy)
                    Button("Resolve duplicate names…") { model.resolveDuplicateNames() }
                        .disabled(!model.canEdit || !model.document.hasDuplicateNames)
                    Divider()
                    Button("Reload from disk") { model.reload() }
                        .help("Reload the persistent Mac library")
                        .disabled(model.isBusy)
                }
                .accessibilityLabel("Library")
                .help("Manage the local library, backups and duplicate names")
            }
            ToolbarItemGroup(placement: .automatic) {
                Button("Download C1–C4", systemImage: "arrow.down.to.line") { confirmDownload = true }
                    .help("Retrieve the four custom recipes from an X-M5")
                    .disabled(!model.canEdit || editing != nil)
                    .confirmationDialog("Download C1–C4 from the camera?", isPresented: $confirmDownload, titleVisibility: .visible) {
                        Button("Download C1–C4") { model.downloadCameraRecipes() }
                    } message: {
                        Text("Connect one X-M5 in USB RAW CONV./BACKUP RESTORE mode and keep an untouched official settings backup. The app cycles through the edit slots and restores the original selection.")
                    }
                Menu("Camera", systemImage: "camera") {
                    Button("Camera inspector", systemImage: "camera") { showInspector = true }
                        .disabled(model.isBusy || editing != nil)
                    Button("Camera compatibility…") { showCompatibility = true }
                        .disabled(model.isBusy)
                }
                .accessibilityLabel("Camera")
                .help("Inspect a camera or review compatibility information")
            }
        }

        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 4) {
                if model.document.hasDuplicateNames {
                    Button("This library contains duplicate names. Review and resolve…") { model.resolveDuplicateNames() }
                        .disabled(!model.canEdit).font(.caption)
                }
                if let notice = model.notice { Text(notice).font(.caption).foregroundStyle(RecipeTheme.muted) }
            }.padding(8).frame(maxWidth: .infinity).background(RecipeTheme.panel)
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
