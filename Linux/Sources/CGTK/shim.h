#include <gtk/gtk.h>

typedef void (*RecipeActivate)(GtkApplication *, gpointer);
typedef void (*RecipeSearchChanged)(GtkSearchEntry *, gpointer);
typedef void (*RecipeRowSelected)(GtkListBox *, GtkListBoxRow *, gpointer);
typedef void (*RecipeButtonClicked)(GtkButton *, gpointer);
typedef void (*RecipeChoiceChanged)(GObject *, GParamSpec *, gpointer);

static inline void recipe_on_choice_changed(GtkWidget *dropdown, RecipeChoiceChanged callback, gpointer context) {
    g_signal_connect(dropdown, "notify::selected", G_CALLBACK(callback), context);
}

static inline void recipe_on_activate(GtkApplication *app, RecipeActivate callback, gpointer context) {
    g_signal_connect(app, "activate", G_CALLBACK(callback), context);
}

static inline void recipe_on_search(GtkWidget *entry, RecipeSearchChanged callback, gpointer context) {
    g_signal_connect(entry, "search-changed", G_CALLBACK(callback), context);
}

static inline void recipe_on_selection(GtkWidget *list, RecipeRowSelected callback, gpointer context) {
    g_signal_connect(list, "row-selected", G_CALLBACK(callback), context);
}

static inline void recipe_on_click(GtkWidget *button, RecipeButtonClicked callback, gpointer context) {
    g_signal_connect(button, "clicked", G_CALLBACK(callback), context);
}

static inline int recipe_run(GtkApplication *app) {
    int result = g_application_run(G_APPLICATION(app), 0, NULL);
    g_object_unref(app);
    return result;
}

static inline void recipe_add(GtkWidget *box, GtkWidget *child) {
    gtk_box_append(GTK_BOX(box), child);
}

static inline void recipe_place_window(GtkWidget *window, GtkWidget *header, GtkWidget *child) {
    gtk_window_set_title(GTK_WINDOW(window), "Fujifilm Recipe Manager");
    gtk_window_set_titlebar(GTK_WINDOW(window), header);
    gtk_window_set_child(GTK_WINDOW(window), child);
    gtk_window_set_default_size(GTK_WINDOW(window), 950, 650);
    gtk_window_present(GTK_WINDOW(window));
}

static inline void recipe_header_add(GtkWidget *header, GtkWidget *child) {
    gtk_header_bar_pack_start(GTK_HEADER_BAR(header), child);
}

static inline void recipe_split(GtkWidget *pane, GtkWidget *sidebar, GtkWidget *detail) {
    gtk_paned_set_start_child(GTK_PANED(pane), sidebar);
    gtk_paned_set_end_child(GTK_PANED(pane), detail);
    gtk_paned_set_position(GTK_PANED(pane), 280);
}

static inline GtkWidget *recipe_scroll(GtkWidget *child) {
    GtkWidget *scroll = gtk_scrolled_window_new();
    gtk_scrolled_window_set_policy(GTK_SCROLLED_WINDOW(scroll), GTK_POLICY_NEVER, GTK_POLICY_AUTOMATIC);
    gtk_scrolled_window_set_child(GTK_SCROLLED_WINDOW(scroll), child);
    gtk_widget_set_vexpand(scroll, TRUE);
    return scroll;
}

static inline GtkWidget *recipe_menu(GtkWidget *content) {
    GtkWidget *button = gtk_menu_button_new();
    GtkWidget *popover = gtk_popover_new();
    gtk_popover_set_child(GTK_POPOVER(popover), content);
    gtk_menu_button_set_label(GTK_MENU_BUTTON(button), "Library");
    gtk_menu_button_set_popover(GTK_MENU_BUTTON(button), popover);
    return button;
}

static inline const char *recipe_search_text(GtkSearchEntry *entry) {
    return gtk_editable_get_text(GTK_EDITABLE(entry));
}

static inline void recipe_append_row(GtkWidget *list, GtkWidget *row) {
    gtk_list_box_append(GTK_LIST_BOX(list), row);
}

static inline void recipe_clear(GtkWidget *box) {
    GtkWidget *child;
    while ((child = gtk_widget_get_first_child(box)) != NULL)
        gtk_box_remove(GTK_BOX(box), child);
}

static inline void recipe_clear_rows(GtkWidget *list) {
    GtkWidget *row;
    while ((row = gtk_widget_get_first_child(list)) != NULL)
        gtk_list_box_remove(GTK_LIST_BOX(list), row);
}

static inline void recipe_set_text(GtkWidget *label, const char *text) {
    gtk_label_set_text(GTK_LABEL(label), text);
}

static inline GtkWidget *recipe_label(const char *text) {
    GtkWidget *label = gtk_label_new(text);
    gtk_label_set_xalign(GTK_LABEL(label), 0);
    gtk_label_set_wrap(GTK_LABEL(label), TRUE);
    return label;
}

static inline GtkWidget *recipe_search(void) {
    GtkWidget *entry = gtk_search_entry_new();
    g_object_set(entry, "placeholder-text", "Find a recipe or author", NULL);
    return entry;
}

static inline void recipe_present(GtkWidget *window) {
    gtk_window_present(GTK_WINDOW(window));
}

typedef gboolean (*RecipeCloseRequested)(GtkWindow *, gpointer);

static inline GtkWidget *recipe_dialog(GtkWidget *parent, GtkWidget *content, const char *title,
                                      int width, int height, RecipeCloseRequested on_close, gpointer context) {
    GtkWidget *editor = gtk_window_new();
    GtkWindow *window = GTK_WINDOW(editor);
    gtk_window_set_title(window, title);
    gtk_window_set_default_size(window, width, height);
    gtk_window_set_transient_for(window, GTK_WINDOW(parent));
    gtk_window_set_modal(window, TRUE);
    gtk_window_set_destroy_with_parent(window, TRUE);
    gtk_window_set_child(window, content);
    g_signal_connect(window, "close-request", G_CALLBACK(on_close), context);
    return editor;
}

static inline void recipe_close(GtkWidget *window) {
    gtk_window_close(GTK_WINDOW(window));
}

static inline const char *recipe_entry_text(GtkWidget *entry) {
    return gtk_editable_get_text(GTK_EDITABLE(entry));
}

static inline void recipe_select_row(GtkWidget *list, int index) {
    gtk_list_box_select_row(GTK_LIST_BOX(list), gtk_list_box_get_row_at_index(GTK_LIST_BOX(list), index));
}

static inline void recipe_label_entry(GtkWidget *label, GtkWidget *entry) {
    gtk_label_set_mnemonic_widget(GTK_LABEL(label), entry);
}

static inline GtkWidget *recipe_dropdown(gboolean searchable) {
    GtkStringList *choices = gtk_string_list_new(NULL);
    gtk_string_list_append(choices, "Not specified");
    GtkWidget *dropdown = gtk_drop_down_new(G_LIST_MODEL(choices), NULL);
    gtk_drop_down_set_enable_search(GTK_DROP_DOWN(dropdown), searchable);
    return dropdown;
}

static inline void recipe_dropdown_add(GtkWidget *dropdown, const char *choice) {
    GListModel *model = gtk_drop_down_get_model(GTK_DROP_DOWN(dropdown));
    gtk_string_list_append(GTK_STRING_LIST(model), choice);
}

static inline guint recipe_dropdown_index(GtkWidget *dropdown) {
    return gtk_drop_down_get_selected(GTK_DROP_DOWN(dropdown));
}
