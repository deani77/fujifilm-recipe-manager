# Ubuntu desktop preview

Install Swift and GTK 4 development headers on Ubuntu 24.04. From the repository root:

```sh
sudo apt install libgtk-4-dev
swift run --package-path Linux RecipeManagerLinux ~/Downloads/Recipe-Library.json
```

Pass any Recipe Manager JSON library exported from the Mac app. With no argument, the preview looks for `fujifilm-recipe-manager/library.json` under `$XDG_DATA_HOME` or `~/.local/share`.

The preview supports browsing, searching, creating and deleting recipes, and reloading the file from the Library menu. New recipes are saved to the selected library file. Use a copy of an exported library when testing. Editing existing recipes, import/export from the UI, and camera actions are disabled in this preview. It uses the same Swift recipe model, JSON reader and adjustment order as macOS.

New recipes use dropdowns for the X-M5 camera adjustments. Choose `Not specified` to leave an adjustment blank, or search the color-temperature list for a Kelvin value. Recipe details and exposure guidance are text fields.

New recipes share the core name-uniqueness and local camera name/value/dependency checks. Duplicate names are rejected. Resolve legacy duplicate libraries in the macOS app before saving new entries here; this preview does not yet provide conflict review or a backup browser.

Delete a selected entry with the sidebar or detail Delete button, then confirm. A private recovery document is saved beside the active library under library-snapshots before removal; the status shows its path. Preserve that document for recovery. The Linux preview does not yet have the macOS backup browser.
