import Foundation
import CGTK
import RecipeCore

private typealias Widget = UnsafeMutablePointer<GtkWidget>

private final class LibraryWindow {
    private let repository: LibraryRepository
    private var document = RecipeDocument()
    private var visibleRecipes: [Recipe] = []
    private var query = ""
    private var window: Widget?
    private var editor: Widget?
    private var editorFields: [String: (widget: Widget, choices: [String])] = [:]
    private var editorError: Widget?
    private var canSave = false
    private var selectedID: UUID?
    private var deletion: (window: Widget, id: UUID, error: Widget)?
    private lazy var newRecipe = gtk_button_new_with_label("New recipe")!
    private lazy var deleteRecipe = gtk_button_new_with_label("Delete selected recipe…")!
    private lazy var list = gtk_list_box_new()!
    private lazy var detail = gtk_box_new(GTK_ORIENTATION_VERTICAL, 12)!
    private lazy var footer = recipe_label("Offline library")!
    private lazy var status = recipe_label("")!

    init(libraryURL: URL) {
        repository = LibraryRepository(url: libraryURL)
    }

    func activate(_ app: UnsafeMutablePointer<GtkApplication>) {
        if let window {
            recipe_present(window)
            return
        }

        let window = gtk_application_window_new(app)!
        self.window = window
        let context = Unmanaged.passUnretained(self).toOpaque()
        let header = gtk_header_bar_new()!
        let menu = gtk_box_new(GTK_ORIENTATION_VERTICAL, 4)!
        let reload = gtk_button_new_with_label("Reload from disk")!
        recipe_on_click(reload, { _, context in owner(context).reloadLibrary() }, context)
        recipe_add(menu, unavailable("Import JSON…"))
        recipe_add(menu, unavailable("Export library…"))
        recipe_add(menu, reload)
        recipe_on_click(newRecipe, { _, context in owner(context).openEditor() }, context)
        recipe_on_click(deleteRecipe, { _, context in owner(context).confirmDelete() }, context)
        recipe_header_add(header, newRecipe)
        recipe_header_add(header, recipe_menu(menu))
        recipe_header_add(header, unavailable("Download C1–C4"))
        recipe_header_add(header, unavailable("Camera inspector"))

        let sidebar = gtk_box_new(GTK_ORIENTATION_VERTICAL, 10)!
        inset(sidebar, by: 12)
        recipe_add(sidebar, label("Recipes", style: "title-3"))
        let search = recipe_search()!
        recipe_on_search(search, { entry, context in
            guard let entry, let text = recipe_search_text(entry) else { return }
            owner(context).query = String(cString: text)
            owner(context).refresh()
        }, context)
        recipe_add(sidebar, search)
        recipe_on_selection(list, { _, row, context in
            owner(context).show(row.map { Int(gtk_list_box_row_get_index($0)) })
        }, context)
        recipe_add(sidebar, recipe_scroll(list))
        recipe_add(sidebar, deleteRecipe)
        recipe_add(sidebar, footer)

        inset(detail, by: 24)
        let right = gtk_box_new(GTK_ORIENTATION_VERTICAL, 4)!
        recipe_add(right, recipe_scroll(detail))
        inset(status, by: 12)
        recipe_add(right, status)
        let pane = gtk_paned_new(GTK_ORIENTATION_HORIZONTAL)!
        recipe_split(pane, sidebar, right)
        reloadLibrary()
        recipe_place_window(window, header, pane)
    }

    private func reloadLibrary() {
        do {
            document = try repository.load()
            canSave = true
            recipe_set_text(status, "")
            gtk_widget_set_sensitive(newRecipe, 1)
        } catch {
            document = RecipeDocument()
            canSave = false
            gtk_widget_set_sensitive(newRecipe, 0)
            recipe_set_text(status, error.localizedDescription)
        }
        refresh()
    }

    private func openEditor() {
        guard let window, editor == nil else { return }
        let context = Unmanaged.passUnretained(self).toOpaque()
        let content = gtk_box_new(GTK_ORIENTATION_VERTICAL, 12)!
        let form = gtk_box_new(GTK_ORIENTATION_VERTICAL, 10)!
        inset(content, by: 16)
        recipe_add(form, label("Details", style: "title-3"))
        addEditorField("name", "Name", to: form)
        addEditorField("author", "Author", to: form)
        addEditorField("source", "Source", to: form)
        addEditorField("notes", "Notes", to: form)
        recipe_add(form, label("Rendering settings", style: "title-3"))
        for parameter in RecipeParameter.all {
            addEditorField(parameter.id, parameter.label, hint: parameter.hint, choices: parameter.choices, to: form)
        }
        for key in ["grainStrength", "whiteBalance", "dynamicRangePriority", "filmSimulation"] {
            if let field = editorFields[key] {
                recipe_on_choice_changed(field.widget, { _, _, context in
                    owner(context).refreshEditorDependencies()
                }, context)
            }
        }
        refreshEditorDependencies()
        recipe_add(content, recipe_scroll(form))

        let error = label("")
        gtk_widget_add_css_class(error, "error")
        editorError = error
        recipe_add(content, error)
        let actions = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 8)!
        gtk_widget_set_halign(actions, GTK_ALIGN_END)
        let cancel = gtk_button_new_with_label("Cancel")!
        let save = gtk_button_new_with_label("Save recipe")!
        gtk_widget_add_css_class(save, "suggested-action")
        recipe_on_click(cancel, { _, context in owner(context).closeEditor() }, context)
        recipe_on_click(save, { _, context in owner(context).saveRecipe() }, context)
        recipe_add(actions, cancel)
        recipe_add(actions, save)
        recipe_add(content, actions)

        let dialog = recipe_dialog(window, content, "New recipe", 580, 630, { _, context in
            let window = owner(context)
            window.editorFields.removeAll()
            window.editorError = nil
            window.editor = nil
            return 0
        }, context)!
        editor = dialog
        recipe_present(dialog)
        gtk_widget_grab_focus(editorFields["name"]?.widget)
    }

    private func addEditorField(_ key: String, _ title: String, hint: String? = nil,
                                choices: [String] = [], to form: Widget) {
        let field: Widget
        if choices.isEmpty {
            field = gtk_entry_new()!
        } else {
            field = recipe_dropdown(choices.count > 30 ? 1 : 0)!
            for choice in choices { recipe_dropdown_add(field, choice) }
        }
        let caption = label(title)
        recipe_label_entry(caption, field)
        if let hint { gtk_widget_set_tooltip_text(field, hint) }
        recipe_add(form, caption)
        recipe_add(form, field)
        editorFields[key] = (field, choices)
    }

    private func closeEditor() {
        if let editor { recipe_close(editor) }
    }

    private func refreshEditorDependencies() {
        var values: [String: String] = [:]
        for (key, field) in editorFields where !field.choices.isEmpty {
            let index = Int(recipe_dropdown_index(field.widget)) - 1
            if field.choices.indices.contains(index) { values[key] = field.choices[index] }
        }
        for parameter in RecipeParameter.all {
            if let field = editorFields[parameter.id] {
                gtk_widget_set_sensitive(field.widget, RecipeParameter.isEnabled(parameter.id, values: values) ? 1 : 0)
            }
        }
    }

    private func saveRecipe() {
        func text(_ key: String) -> String {
            guard let field = editorFields[key] else { return "" }
            if !field.choices.isEmpty {
                let index = Int(recipe_dropdown_index(field.widget)) - 1
                return field.choices.indices.contains(index) ? field.choices[index] : ""
            }
            guard let value = recipe_entry_text(field.widget) else { return "" }
            return String(cString: value)
        }
        do {
            let name = text("name").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { throw LibraryError.invalid("name is required") }
            var recipe = Recipe(name: name)
            for key in ["author", "source", "notes"] where !text(key).isEmpty {
                recipe[text: key] = text(key)
            }
            var settings: [String: JSONValue] = [:]
            for parameter in RecipeParameter.all {
                settings[parameter.id] = try parameter.parse(text(parameter.id))
            }
            recipe.parameters = settings
            if let issue = CameraUploadPlanner.editingIssues(recipe).first { throw LibraryError.invalid(issue) }
            let candidate = try document.saving(recipe)
            try repository.save(candidate)
            document = candidate
            refresh(selectedID: recipe.id)
            closeEditor()
        } catch {
            if let editorError { recipe_set_text(editorError, error.localizedDescription) }
        }
    }

    private func refresh(selectedID: UUID? = nil) {
        recipe_clear_rows(list)
        visibleRecipes = document.recipes(matching: query)
        for recipe in visibleRecipes {
            let row = gtk_box_new(GTK_ORIENTATION_VERTICAL, 4)!
            inset(row, by: 8)
            recipe_add(row, label(recipe.name, style: "heading"))
            recipe_add(row, label(simulation(recipe), style: "dim-label"))
            recipe_append_row(list, row)
        }
        recipe_set_text(footer, "\(document.recipes.count) recipes · Offline library")
        show(nil)
        let index = visibleRecipes.firstIndex { $0.id == selectedID } ?? 0
        recipe_select_row(list, Int32(index))
    }

    private func show(_ index: Int?) {
        recipe_clear(detail)
        selectedID = nil
        gtk_widget_set_sensitive(deleteRecipe, 0)
        guard let index, visibleRecipes.indices.contains(index) else {
            recipe_add(detail, label(query.isEmpty ? "Your recipe notebook" : "No matching recipes", style: "title-2"))
            return
        }

        let recipe = visibleRecipes[index]
        selectedID = recipe.id
        gtk_widget_set_sensitive(deleteRecipe, canSave ? 1 : 0)
        recipe_add(detail, label(recipe.name, style: "title-1"))
        recipe_add(detail, label(simulation(recipe), style: "dim-label"))
        let actions = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 8)!
        for title in ["Edit", "Duplicate", "Export recipe"] {
            recipe_add(actions, unavailable(title))
        }
        let spacer = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0)!
        gtk_widget_set_hexpand(spacer, 1)
        recipe_add(actions, spacer)
        let delete = gtk_button_new_with_label("Delete…")!
        recipe_on_click(delete, { _, context in owner(context).confirmDelete() }, Unmanaged.passUnretained(self).toOpaque())
        gtk_widget_set_sensitive(delete, canSave ? 1 : 0)
        recipe_add(actions, delete)
        recipe_add(detail, actions)

        for (key, title) in [("author", "Author"), ("source", "Source")] where !recipe[text: key].isEmpty {
            recipe_add(detail, label("\(title)  \(recipe[text: key])"))
        }
        recipe_add(detail, gtk_separator_new(GTK_ORIENTATION_HORIZONTAL))
        for parameter in RecipeParameter.all {
            if let value = recipe.parameters[parameter.id] {
                recipe_add(detail, label("\(parameter.label)  \(value.displayText)"))
            }
        }
        if !recipe[text: "notes"].isEmpty {
            recipe_add(detail, label("Notes", style: "heading"))
            recipe_add(detail, label(recipe[text: "notes"]))
        }
    }

    private func confirmDelete() {
        guard canSave, deletion == nil, editor == nil, let window, let selectedID,
              let recipe = document.recipes.first(where: { $0.id == selectedID }) else { return }
        let context = Unmanaged.passUnretained(self).toOpaque()
        let content = gtk_box_new(GTK_ORIENTATION_VERTICAL, 12)!
        inset(content, by: 20)
        recipe_add(content, label("Delete \(recipe.name)?", style: "title-3"))
        recipe_add(content, label("A recovery copy is saved before this local entry is removed. Your camera is unaffected."))
        let error = label("")
        gtk_widget_add_css_class(error, "error")
        recipe_add(content, error)
        let actions = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 8)!
        let cancel = gtk_button_new_with_label("Cancel")!
        let remove = gtk_button_new_with_label("Delete recipe")!
        gtk_widget_add_css_class(remove, "destructive-action")
        recipe_on_click(cancel, { _, context in
            if let dialog = owner(context).deletion { recipe_close(dialog.window) }
        }, context)
        recipe_on_click(remove, { _, context in owner(context).deleteSelectedRecipe() }, context)
        recipe_add(actions, cancel); recipe_add(actions, remove); recipe_add(content, actions)
        let dialog = recipe_dialog(window, content, "Delete recipe", 440, 200, { _, context in
            owner(context).deletion = nil; return 0
        }, context)!
        deletion = (dialog, selectedID, error)
        recipe_present(dialog)
    }

    private func deleteSelectedRecipe() {
        guard canSave, let deletion else { return }
        do {
            var candidate = document
            candidate.recipes.removeAll { $0.id == deletion.id }
            let store = RecipeBackupStore(root: repository.url.deletingLastPathComponent())
            let backup = try store.save(document, kind: .library)
            try repository.save(candidate)
            document = candidate
            recipe_close(deletion.window)
            refresh()
            recipe_set_text(status, "Recipe deleted. Recovery copy: \(backup.path)")
        } catch { recipe_set_text(deletion.error, error.localizedDescription) }
    }

    private func simulation(_ recipe: Recipe) -> String {
        recipe.parameters["filmSimulation"]?.displayText ?? "Film simulation unspecified"
    }
}

private func owner(_ context: UnsafeMutableRawPointer?) -> LibraryWindow {
    Unmanaged<LibraryWindow>.fromOpaque(context!).takeUnretainedValue()
}

private func inset(_ widget: Widget, by amount: Int32) {
    gtk_widget_set_margin_start(widget, amount)
    gtk_widget_set_margin_end(widget, amount)
    gtk_widget_set_margin_top(widget, amount)
    gtk_widget_set_margin_bottom(widget, amount)
}

private func label(_ text: String, style: String? = nil) -> Widget {
    let widget = recipe_label(text)!
    if let style { gtk_widget_add_css_class(widget, style) }
    return widget
}

private func unavailable(_ title: String) -> Widget {
    let button = gtk_button_new_with_label(title)!
    gtk_widget_set_sensitive(button, 0)
    return button
}

private let dataHome = ProcessInfo.processInfo.environment["XDG_DATA_HOME"]
    .flatMap { $0.hasPrefix("/") ? URL(fileURLWithPath: $0) : nil }
    ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/share")
private let libraryURL = CommandLine.arguments.dropFirst().first.map { URL(fileURLWithPath: $0) }
    ?? dataHome.appendingPathComponent("fujifilm-recipe-manager/library.json")
private let libraryWindow = LibraryWindow(libraryURL: libraryURL)
private let app = gtk_application_new("org.fujifilmrecipemanager.Linux", G_APPLICATION_NON_UNIQUE)!
recipe_on_activate(app, { app, context in
    if let app { owner(context).activate(app) }
}, Unmanaged.passUnretained(libraryWindow).toOpaque())
exit(recipe_run(app))
