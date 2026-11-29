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
        recipe_header_add(header, unavailable("New recipe"))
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
            recipe_set_text(status, "")
        } catch {
            document = RecipeDocument()
            recipe_set_text(status, error.localizedDescription)
        }
        refresh()
    }

    private func refresh() {
        recipe_clear_rows(list)
        visibleRecipes = document.recipes
            .filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query)
                || $0[text: "author"].localizedCaseInsensitiveContains(query) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        for recipe in visibleRecipes {
            let row = gtk_box_new(GTK_ORIENTATION_VERTICAL, 4)!
            inset(row, by: 8)
            recipe_add(row, label(recipe.name, style: "heading"))
            recipe_add(row, label(simulation(recipe), style: "dim-label"))
            recipe_append_row(list, row)
        }
        recipe_set_text(footer, "\(document.recipes.count) recipes · Offline library")
        show(nil)
        recipe_select_first(list)
    }

    private func show(_ index: Int?) {
        recipe_clear(detail)
        guard let index, visibleRecipes.indices.contains(index) else {
            recipe_add(detail, label(query.isEmpty ? "Your recipe notebook" : "No matching recipes", style: "title-2"))
            return
        }

        let recipe = visibleRecipes[index]
        recipe_add(detail, label(recipe.name, style: "title-1"))
        recipe_add(detail, label(simulation(recipe), style: "dim-label"))
        let actions = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 8)!
        for title in ["Edit", "Duplicate", "Export recipe"] {
            recipe_add(actions, unavailable(title))
        }
        let spacer = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0)!
        gtk_widget_set_hexpand(spacer, 1)
        recipe_add(actions, spacer)
        recipe_add(actions, unavailable("Delete"))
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
