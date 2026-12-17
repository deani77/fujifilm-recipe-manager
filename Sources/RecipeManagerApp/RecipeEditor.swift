import SwiftUI
import RecipeCore

struct RecipeEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var original: Recipe
    @State private var name: String
    @State private var author: String
    @State private var source: String
    @State private var notes: String
    @State private var values: [String: String]
    @State private var error: String?
    let onSave: (Recipe) -> String?
    let isNew: Bool

    init(recipe: Recipe, isNew: Bool, onSave: @escaping (Recipe) -> String?) {
        _original = State(initialValue: recipe)
        _name = State(initialValue: recipe.name)
        _author = State(initialValue: recipe[text: "author"])
        _source = State(initialValue: recipe[text: "source"])
        _notes = State(initialValue: recipe[text: "notes"])
        _values = State(initialValue: recipe.parameters.mapValues(\.displayText))
        self.onSave = onSave
        self.isNew = isNew
    }
    private var issues: [String] {
        do { return CameraUploadPlanner.editingIssues(try draft()) }
        catch { return [error.localizedDescription] }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            RecipeHeading(title: "Edit recipe", subtitle: "Library values only · saving does not change the camera", symbol: "slider.horizontal.3")
            Form {
                Section("Details") {
                    TextField("Name", text: $name)
                    TextField("Author", text: $author)
                    TextField("Source / attribution", text: $source)
                    TextField("Notes", text: $notes, axis: .vertical).lineLimit(3...6)
                }
                Section("Rendering settings") {
                    ForEach(RecipeParameter.all) { spec in
                        settingField(spec)
                            .help(spec.hint)
                            .disabled((original.parameters[spec.id].map { !$0.isEditableScalar } ?? false)
                                || !RecipeParameter.isEnabled(spec.id, values: values))
                    }
                }
                Section("X-M5 compatibility") {
                    if issues.isEmpty {
                        Text("Entered values pass local checks. The chosen camera slot is checked during the upload preview.")
                    } else {
                        ForEach(issues, id: \.self) { Text($0).foregroundStyle(RecipeTheme.warning) }
                        if !RecipeParameter.inactiveUploadKeys(values: values).isEmpty {
                            Button("Clear inactive settings") {
                                for key in RecipeParameter.inactiveUploadKeys(values: values) { values[key] = "" }
                            }
                        }
                        if !isNew { Text("Imported values can be preserved locally. Resolve these issues before uploading.").font(.caption) }
                    }
                }
            }.formStyle(.grouped)
                .scrollContentBackground(.hidden)
                .background(RecipeTheme.panel, in: RoundedRectangle(cornerRadius: 12))
            if let error { Text(error).foregroundStyle(RecipeTheme.error).textSelection(.enabled) }
            HStack {
                Text("Unknown imported fields are preserved.").font(.caption).foregroundStyle(RecipeTheme.muted)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save recipe") { save() }.keyboardShortcut(.defaultAction)
                    .buttonStyle(RecipePrimaryButtonStyle())
                    .disabled(isNew && !issues.isEmpty)
            }
        }.padding(20).frame(width: 680, height: 740).recipeSurface()
    }
    @ViewBuilder
    private func settingField(_ spec: RecipeParameter) -> some View {
        let choices = spec.choices
        let value = Binding(get: { values[spec.id] ?? "" }, set: { values[spec.id] = $0 })
        if choices.isEmpty {
            TextField(spec.label, text: value)
        } else {
            Picker(spec.label, selection: value) {
                Text("Not specified").tag("")
                if let previous = original.parameters[spec.id]?.displayText,
                   !previous.isEmpty, !choices.contains(previous) {
                    Text(previous).tag(previous)
                }
                ForEach(choices, id: \.self) { choice in
                    Text(choice).tag(choice)
                }
            }
            .pickerStyle(.menu)
        }
    }

    private func draft() throws -> Recipe {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw LibraryError.invalid("name is required") }
        var recipe = original
        recipe.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        // Do not coerce unedited imported metadata of an unknown type into empty text.
        if author != original[text: "author"] { recipe[text: "author"] = author }
        if source != original[text: "source"] { recipe[text: "source"] = source }
        if notes != original[text: "notes"] { recipe[text: "notes"] = notes }
        for spec in RecipeParameter.all {
            let input = values[spec.id] ?? ""
            if input != (original.parameters[spec.id]?.displayText ?? "") {
                recipe.parameters[spec.id] = try spec.parse(input)
            }
        }
        return recipe
    }

    private func save() {
        do {
            let recipe = try draft()
            if isNew, let issue = CameraUploadPlanner.editingIssues(recipe).first { error = issue; return }
            if let failure = onSave(recipe) { error = failure }
            else { dismiss() }
        } catch { self.error = error.localizedDescription }
    }
}
