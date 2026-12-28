import SwiftUI
import UniformTypeIdentifiers
import RecipeCore

struct RecipeExportFile: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var bytes: Data
    init(bytes: Data) { self.bytes = bytes }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw LibraryError.invalid("missing JSON data") }
        _ = try RecipeDocument(data: data)
        bytes = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: bytes) }
}

private struct EditorRequest: Identifiable {
    let id = UUID()
    let recipe: Recipe
    let isNew: Bool
}
private struct ImportRequest: Identifiable {
    let id = UUID()
    let document: RecipeDocument
}

struct MobileLibraryView: View {
    @ObservedObject var library: MobileLibrary
    @ObservedObject var usbProbe: MobileUSBDiscovery
    @State private var query = ""
    @State private var selection: UUID?
    @State private var compactColumn = NavigationSplitViewColumn.sidebar
    @State private var editor: EditorRequest?
    @State private var importing = false
    @State private var pendingImport: ImportRequest?
    @State private var exporting = false
    @State private var exportFile: RecipeExportFile?
    @State private var showingBackups = false
    @State private var queuedBackupImport: RecipeDocument?
    @State private var deletion: Recipe?
    @State private var showingOCR = false
    @State private var showingUSB = false
    @State private var queuedOCRRecipe: Recipe?

    var body: some View {
        NavigationSplitView(preferredCompactColumn: $compactColumn) {
            List(selection: $selection) {
                Section {
                    Label("Offline library", systemImage: "checkmark.shield")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                    Text("X-M5 · C1–C4 recipe format\nUSB identity, backup and upload preview available; camera writes disabled.")
                        .font(.caption).foregroundStyle(.secondary)
                }.mobileCard()
                if let notice = library.notice { Section { Text(notice).font(.caption).foregroundStyle(.secondary) }.mobileCard() }
                Section("My recipes (\(library.document.recipes.count))") {
                    ForEach(library.document.recipes(matching: query)) { recipe in
                        NavigationLink(value: recipe.id) {
                            HStack { VStack(alignment: .leading, spacing: 4) {
                                Text(recipe.name).font(.headline)
                                Text(recipe.parameters["filmSimulation"]?.displayText ?? "Film simulation not specified")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 6)
                            Spacer()
                            if selection == recipe.id { Circle().fill(MobileTheme.rose).frame(width: 9, height: 9) }
                            }
                        }.mobileCard()
                    }
                    if library.document.recipes(matching: query).isEmpty {
                        ContentUnavailableView(query.isEmpty ? "No recipes yet" : "No matches",
                                               systemImage: query.isEmpty ? "camera.aperture" : "magnifyingglass",
                                               description: Text(query.isEmpty ? "Create a recipe or import your desktop JSON library." : "Try a different search."))
                            .listRowInsets(EdgeInsets())
                    }
                }
            }
            .mobilePage()
            .navigationTitle("Fuji Recipes")
            .searchable(text: $query, prompt: "Search recipes")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { editor = EditorRequest(recipe: Recipe(name: ""), isNew: true) } label: {
                        Label("New recipe", systemImage: "plus")
                    }.mobileCard().disabled(!library.canSave).accessibilityIdentifier("new-recipe")
                }
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Button("Camera connection", systemImage: "cable.connector") { showingUSB = true }.accessibilityIdentifier("open-usb-discovery")
                        Button("Import from screenshot", systemImage: "text.viewfinder") { showingOCR = true }.disabled(!library.canSave).accessibilityIdentifier("open-recipe-ocr")
                        Button("Import JSON", systemImage: "square.and.arrow.down") { importing = true }.disabled(!library.canSave)
                        Button("Export JSON", systemImage: "square.and.arrow.up") { prepareExport() }.disabled(!library.canSave)
                        Button("Backups", systemImage: "clock.arrow.circlepath") { showingBackups = true }
                        Button("Reload library", systemImage: "arrow.clockwise") { library.reload() }
                    } label: { Label("Library actions", systemImage: "ellipsis.circle") }
                }
            }
        } detail: {
            if let recipe = library.document.recipes.first(where: { $0.id == selection }) {
                detail(recipe)
            } else {
                ContentUnavailableView("Select a recipe", systemImage: "camera.aperture", description: Text("Choose a recipe from your library."))
            }
        }
        .sheet(isPresented: $showingUSB) { MobileUSBDiscoveryView(probe: usbProbe, library: library) }
        .sheet(item: $editor) { request in
            MobileRecipeEditor(recipe: request.recipe, isNew: request.isNew) { recipe, new in
                selection = try library.save(recipe, isNew: new)
                compactColumn = .detail
            }
        }
        .sheet(isPresented: $showingOCR, onDismiss: {
            if let recipe = queuedOCRRecipe {
                queuedOCRRecipe = nil
                editor = EditorRequest(recipe: recipe, isNew: true)
            }
        }) {
            MobileRecipeOCRView { recipe in
                queuedOCRRecipe = recipe
                showingOCR = false
            }
        }
        .sheet(item: $pendingImport) { request in
            NavigationStack {
                List {
                    Section("Import preview") {
                        Text("\(request.document.recipes.count) recipe(s). Identical recipes are kept once. If a name or metadata conflict is found, the whole import is refused instead of overwriting your library.")
                        ForEach(request.document.recipes) { Text($0.name) }
                    }
                }
                .mobilePage()
                .navigationTitle("Review import")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { pendingImport = nil } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Import") {
                            pendingImport = nil
                            do { try library.importDocument(request.document) }
                            catch { library.error = error.localizedDescription }
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $showingBackups, onDismiss: {
            if let doc = queuedBackupImport {
                queuedBackupImport = nil
                pendingImport = ImportRequest(document: doc)
            }
        }) {
            MobileBackupsView(library: library) { doc in
                queuedBackupImport = doc
                showingBackups = false
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            do { pendingImport = ImportRequest(document: try library.readImport(result.get())) }
            catch { library.error = error.localizedDescription }
        }
        .fileExporter(isPresented: $exporting, document: exportFile, contentType: .json,
                      defaultFilename: "Fujifilm-Recipes") { result in
            if case .failure(let error) = result { library.error = error.localizedDescription }
        }
        .alert("Recipe Manager", isPresented: Binding(get: { library.error != nil }, set: { if !$0 { library.error = nil } })) {
            Button("OK", role: .cancel) { library.error = nil }
        } message: { Text(library.error ?? "") }
        .confirmationDialog("Delete recipe?", isPresented: Binding(get: { deletion != nil }, set: { if !$0 { deletion = nil } }), presenting: deletion) { recipe in
            Button("Delete \(recipe.name)", role: .destructive) {
                do { try library.delete(recipe.id); if selection == recipe.id { selection = nil; compactColumn = .sidebar } }
                catch { library.error = error.localizedDescription }
                deletion = nil
            }
            Button("Cancel", role: .cancel) { deletion = nil }
        } message: { _ in Text("A recovery copy is saved before deleting the local recipe. No camera changes.") }
    }

    private func prepareExport() {
        do { exportFile = RecipeExportFile(bytes: try library.exportData()); exporting = true }
        catch { library.error = error.localizedDescription }
    }

    private func detail(_ recipe: Recipe) -> some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 9) {
                    Label(recipe.parameters["filmSimulation"]?.displayText ?? "Unspecified film simulation", systemImage: "camera.aperture")
                        .foregroundStyle(.secondary)
                    if !recipe[text: "author"].isEmpty { Text(recipe[text: "author"]).font(.subheadline) }
                    if !recipe[text: "source"].isEmpty { Text(recipe[text: "source"]).font(.caption) }
                    if !recipe[text: "notes"].isEmpty { Text(recipe[text: "notes"]).font(.body) }
                }.padding(.vertical, 6)
            }.mobileCard()
            Section("Image quality settings") {
                ForEach(RecipeParameter.all) { spec in
                    LabeledContent(spec.label, value: recipe.parameters[spec.id]?.displayText ?? "Not specified")
                }
            }.mobileCard()
            Section("Library actions") {
                Button("Edit recipe", systemImage: "slider.horizontal.3") { editor = EditorRequest(recipe: recipe, isNew: false) }
                Button("Duplicate recipe", systemImage: "plus.square.on.square") {
                    do { selection = try library.duplicate(recipe); compactColumn = .detail }
                    catch { library.error = error.localizedDescription }
                }
                Button("Delete recipe", systemImage: "trash", role: .destructive) { deletion = recipe }
            }.mobileCard().disabled(!library.canSave)
        }
        .mobilePage()
        .navigationTitle(recipe.name)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Edit") { editor = EditorRequest(recipe: recipe, isNew: false) }.disabled(!library.canSave)
            }
        }
    }
}

private struct MobileBackupsView: View {
    @Environment(\.dismiss) private var dismiss
    let library: MobileLibrary
    let onImport: (RecipeDocument) -> Void
    @State private var entries: [RecipeBackup] = []
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                if entries.isEmpty { ContentUnavailableView("No backups", systemImage: "clock.arrow.circlepath") }
                ForEach(entries) { entry in
                    NavigationLink {
                        BackupDetail(entry: entry, onImport: onImport)
                    } label: {
                        VStack(alignment: .leading) {
                            Text(entry.kind.label).font(.headline)
                            Text(entry.date.formatted()).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .mobilePage()
            .navigationTitle("Backups")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
            .task {
                do { entries = try library.backups.entries() }
                catch { self.error = error.localizedDescription }
            }
        }
    }
}

private struct BackupDetail: View {
    let entry: RecipeBackup
    let onImport: (RecipeDocument) -> Void
    @State private var document: RecipeDocument?
    @State private var error: String?
    var body: some View {
        List {
            if let document {
                Section("Saved recipes") { ForEach(document.recipes) { Text($0.name) } }
                Button("Review import", systemImage: "square.and.arrow.down") { onImport(document) }.mobileRoseAction()
            } else if let error { Text(error).foregroundStyle(.red) }
            else { ProgressView() }
        }
        .mobilePage()
        .navigationTitle(entry.kind.label)
        .task {
            do { document = try RecipeBackupStore.read(entry.url) }
            catch { self.error = error.localizedDescription }
        }
    }
}
