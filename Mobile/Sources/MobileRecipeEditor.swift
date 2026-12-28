import SwiftUI
import RecipeCore

struct MobileRecipeEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft: MobileRecipeDraft
    @State private var error: String?
    let isNew: Bool
    let onSave: (Recipe, Bool) throws -> Void

    init(recipe: Recipe, isNew: Bool, onSave: @escaping (Recipe, Bool) throws -> Void) {
        _draft = State(initialValue: MobileRecipeDraft(recipe))
        self.isNew = isNew
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Details") {
                    TextField("Name", text: $draft.name).accessibilityIdentifier("recipe-name")
                    TextField("Author", text: $draft.author)
                    TextField("Source / attribution", text: $draft.source)
                    TextField("Notes", text: $draft.notes, axis: .vertical).lineLimit(3...6)
                }.mobileCard()
                Section("Image quality settings") {
                    ForEach(RecipeParameter.all) { spec in
                        setting(spec)
                            .disabled(draft.original.parameters[spec.id]?.isEditableScalar == false ||
                                      !RecipeParameter.isEnabled(spec.id, values: draft.values))
                    }
                }.mobileCard()
                Section("X-M5 compatibility") {
                    if draft.issues.isEmpty {
                        Label("Local recipe checks passed.", systemImage: "checkmark.circle")
                    } else {
                        ForEach(Array(draft.issues.enumerated()), id: \.offset) { _, issue in
                            Text(issue).foregroundStyle(.orange)
                        }
                        if !RecipeParameter.inactiveUploadKeys(values: draft.values).isEmpty {
                            Button("Clear inactive settings") {
                                for key in RecipeParameter.inactiveUploadKeys(values: draft.values) {
                                    if draft.original.parameters[key]?.isEditableScalar != false { draft.values[key] = "" }
                                }
                            }
                        }
                        if !isNew { Text("Imported values can be preserved locally.").font(.caption) }
                    }
                    Text("Saving changes only this library, not the camera.").font(.caption)
                }.mobileCard()
                if let error { Section { Text(error).foregroundStyle(.red) }.mobileCard() }
            }
            .mobilePage()
            .navigationTitle(isNew ? "New recipe" : "Edit recipe")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        do { try onSave(draft.recipe(), isNew); dismiss() }
                        catch { self.error = error.localizedDescription }
                    }
                    .mobileRoseAction()
                    .disabled(isNew && !draft.issues.isEmpty)
                    .accessibilityIdentifier("save-recipe")
                }
            }
        }
        .interactiveDismissDisabled(draft.name != draft.original.name || draft.values != draft.original.parameters.mapValues(\.displayText) || draft.author != draft.original[text: "author"] || draft.source != draft.original[text: "source"] || draft.notes != draft.original[text: "notes"])
    }

    @ViewBuilder private func setting(_ spec: RecipeParameter) -> some View {
        let value = Binding(get: { draft.values[spec.id] ?? "" }, set: { draft.values[spec.id] = $0 })
        let choices = spec.choices
        if choices.isEmpty {
            TextField(spec.label, text: value)
        } else {
            Picker(spec.label, selection: value) {
                Text("Not specified").tag("")
                if let previous = draft.original.parameters[spec.id]?.displayText,
                   !previous.isEmpty, !choices.contains(previous) { Text(previous).tag(previous) }
                ForEach(choices, id: \.self) { Text($0).tag($0) }
            }
            .pickerStyle(.menu)
        }
    }
}
