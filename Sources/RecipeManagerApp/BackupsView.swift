import SwiftUI
import AppKit
import RecipeCore

struct BackupsView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var library: LibraryModel
    let onImport: (URL) -> Void
    @State private var entries: [RecipeBackup] = []
    @State private var selected: URL?
    @State private var document: RecipeDocument?
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            RecipeHeading(title: "Recipe backups", subtitle: "Camera downloads and pre-upload snapshots keep every slot, including repeated names. Importing a backup changes only the local library; it never restores the camera.", symbol: "clock.arrow.circlepath")
            HSplitView {
                List(entries, selection: $selected) { entry in
                    VStack(alignment: .leading) {
                        Text(entry.kind.label).font(.headline)
                        Text(entry.date.formatted(date: .abbreviated, time: .standard)).font(.caption)
                    }.foregroundStyle(selected == entry.url ? RecipeTheme.teal : RecipeTheme.text)
                        .padding(.vertical, 6).tag(entry.url)
                        .listRowBackground(selected == entry.url ? RecipeTheme.turquoise : Color.clear)
                }.listStyle(.sidebar).tint(RecipeTheme.turquoise)
                    .scrollContentBackground(.hidden).background(RecipeTheme.panel).frame(minWidth: 230)
                ScrollView {
                    if let document {
                        VStack(alignment: .leading, spacing: 16) {
                            ForEach(document.recipes) { recipe in
                                DisclosureGroup(recipe.name) {
                                    Grid(alignment: .leading, horizontalSpacing: 20) {
                                        ForEach(RecipeParameter.all) { spec in
                                            if let value = recipe.parameters[spec.id] {
                                                GridRow { Text(spec.label); Text(value.displayText) }
                                            }
                                        }
                                    }
                                    if let bank = recipe.fields["cameraImport"]?.object?["bank"] {
                                        Text("Source slot: C\(bank.displayText)")
                                    }
                                }
                            }
                        }.padding().frame(maxWidth: .infinity, alignment: .leading)
                    } else { Text("Select a backup to inspect its recipes.").padding() }
                }.frame(minWidth: 350)
            }
            Text("These are recipe documents, not complete camera settings backups. Custom white-balance calibration is not included.")
                .font(.caption).foregroundStyle(RecipeTheme.muted)
            if let error { Text(error).foregroundStyle(RecipeTheme.error).textSelection(.enabled) }
            if let message = library.message { Text(message).foregroundStyle(RecipeTheme.error).textSelection(.enabled) }
            if let notice = library.notice { Text(notice).font(.caption) }
            HStack {
                Button("Refresh") { reload() }
                Button("Show in Finder") { if let selected { NSWorkspace.shared.activateFileViewerSelecting([selected]) } }
                    .disabled(selected == nil)
                Button("Import into library") {
                    if let selected { onImport(selected) }
                }.buttonStyle(RecipePrimaryButtonStyle()).disabled(document == nil || !library.canEdit)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }.padding(24).frame(width: 840, height: 620).recipeSurface()
            .onAppear { reload() }
            .onChange(of: selected) { loadSelected() }
    }

    private func reload() {
        do { entries = try library.backups.entries(); error = nil }
        catch { self.error = error.localizedDescription }
        loadSelected()
    }

    private func loadSelected() {
        document = nil
        guard let selected else { return }
        do { document = try RecipeBackupStore.read(selected); error = nil }
        catch { self.error = error.localizedDescription }
    }
}
