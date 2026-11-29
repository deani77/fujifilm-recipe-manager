# Ubuntu desktop preview

Install Swift and GTK 4 development headers on Ubuntu 24.04. From the repository root:

```sh
sudo apt install libgtk-4-dev
swift run --package-path Linux RecipeManagerLinux ~/Downloads/Recipe-Library.json
```

Pass any Recipe Manager JSON library exported from the Mac app. With no argument, the preview looks for `fujifilm-recipe-manager/library.json` under `$XDG_DATA_HOME` or `~/.local/share`.

The preview supports browsing, searching, selecting recipes and reloading the file from the Library menu. Editing, import/export from the UI, and camera actions are shown in their planned positions and disabled. It uses the same Swift recipe model, JSON reader and adjustment order as macOS.
