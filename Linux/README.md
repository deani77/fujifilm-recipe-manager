# Ubuntu desktop preview

Install Swift and GTK 4 development headers on Ubuntu 24.04. From the repository root:

```sh
sudo apt install libgtk-4-dev
swift run --package-path Linux RecipeManagerLinux ~/Downloads/Recipe-Library.json
```

Pass any Recipe Manager JSON library exported from the Mac app. With no argument, the preview looks for `fujifilm-recipe-manager/library.json` under `$XDG_DATA_HOME` or `~/.local/share`.

The preview supports browsing, searching, creating recipes, and reloading the file from the Library menu. New recipes are saved to the selected library file. Use a copy of an exported library when testing. Editing existing recipes, import/export from the UI, and camera actions are disabled in this preview. It uses the same Swift recipe model, JSON reader and adjustment order as macOS.

New recipes use dropdowns for the X-M5 camera adjustments. Choose `Not specified` to leave an adjustment blank, or search the color-temperature list for a Kelvin value. Recipe details and exposure guidance are text fields.
