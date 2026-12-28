import SwiftUI
import RecipeCore

/// Uses only a successful in-memory camera read. No USB transport is reachable
/// from this view. A new scan or disconnect removes the section and its draft.
struct MobileUploadPreviewSection: View {
    let baseline: MobileUploadBaseline
    let recipes: [Recipe]
    @State private var recipeID: UUID?
    @State private var target: UInt16 = 0
    @State private var draft: MobileUploadDraft?
    @State private var error: String?

    var body: some View {
        Section("Prepare recipe upload") {
            Text("Choose a recipe and destination. Compare against the saved C1–C4 backup. This preview sends no camera commands.")
                .font(.caption).foregroundStyle(.secondary)
            Picker("Recipe", selection: $recipeID) {
                Text("Choose a recipe").tag(UUID?.none)
                ForEach(recipes) { recipe in Text(recipe.name).tag(Optional(recipe.id)) }
            }.accessibilityIdentifier("upload-recipe")
            Picker("Destination", selection: $target) {
                Text("Choose C1–C4").tag(UInt16(0))
                ForEach(UInt16(1)...4, id: \.self) { slot in Text("C\(slot)").tag(slot) }
            }.accessibilityIdentifier("upload-target")
            Button("Review proposed changes", systemImage: "list.bullet.rectangle") {
                draft = nil; error = nil
                guard let recipe = recipes.first(where: { $0.id == recipeID }) else { return }
                do { draft = try baseline.prepare(recipe: recipe, target: target) }
                catch { self.error = error.localizedDescription }
            }.disabled(recipeID == nil || !(1...4).contains(target))
                .accessibilityIdentifier("preview-usb-upload")
            if let error { Text(error).font(.caption).foregroundStyle(.red) }
            if let draft {
                Text("C\(draft.preview.target): \(draft.preview.existingName) → \(draft.preview.incomingName)")
                    .font(.headline).accessibilityIdentifier("upload-preview-title")
                if draft.preview.changes.isEmpty {
                    Text("No changes needed.")
                } else {
                    ForEach(draft.preview.changes) { change in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(change.label).font(.subheadline.weight(.semibold))
                            LabeledContent("Current", value: change.before)
                            LabeledContent("Proposed", value: change.after)
                        }.font(.caption)
                    }
                }
                Text("A future write will require a fresh camera read, an official backup, JPEG still-slot confirmation and an explicit overwrite approval. No recipe values have been written.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Upload to C\(draft.preview.target)", systemImage: "arrow.up.to.line") {}
                    .disabled(true).accessibilityIdentifier("upload-disabled")
            }
        }.mobileCard()
        .onChange(of: recipeID) { _, _ in draft = nil; error = nil }
        .onChange(of: target) { _, _ in draft = nil; error = nil }
    }
}
