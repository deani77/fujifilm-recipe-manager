# Windows offline preview (Phase 1, experimental)

This independent native .NET 10 WPF preview reads an explicitly selected Recipe Manager
JSON export. It does not open USB, enumerate devices, edit, save, export or overwrite
recipes. It uses a bounded read and enforces the v0/v1 envelope, UUID uniqueness,
nonblank name and parameter object. The reader is deliberately not the canonical
Swift RecipeCore implementation; for the preview, JSON values are read without
numeric coercion and the file is never rewritten. Import/export parity and exact
Decimal and name-identity compatibility remain future work. Use synthetic fixtures or
a copy of a library. No personal libraries or camera backups belong in Git.

## Build and test (Windows x64)
Requires .NET 10 SDK and Windows Desktop runtime. Run from repository root:

```powershell
dotnet run --project Windows/RecipeManagerPreview.Tests
dotnet build Windows/RecipeManagerPreview
dotnet run --project Windows/RecipeManagerPreview -- Tests/RecipeCoreTests/Fixtures/future-fields-v1.json
```

The application can open an export with Open recipe library, search by name, author or
parameter and inspect settings and source recipe fields. Invalid input leaves the
previous successful document unchanged. The 5 MiB bound is checked before reading
and parsing. No raw input is printed to errors or logs.

## Next milestones (separate approvals)
1. Port RecipeCore's Darwin/Glibc locking and POSIX backup permissions to Windows;
   prove the full existing Swift tests with a supported Windows Swift toolchain.
   Preserve the shared recipe schema, unknown fields, conflict and recovery guarantees.
   Connect the native frontend to that validated core rather than duplicating write rules.
2. Assess the Windows Portable Devices vendor PTP transport with a read-only
   GetDeviceInfo test and the owner present. No settings or selector changes until
   backup and scoped approval. Match exact X-M5 firmware 1.30; preserve exclusive
   session lifetime, timeout invalidation, restoration and no blind retries.
3. Validate download/selector restoration and disconnected-device paths physically.
   Only then consider an explicit chosen-slot upload phase with saved verified backup,
   preview, owner confirmation, baseline revalidation, readback and session closure.

Mac and Linux targets are unchanged. This is a preview, not a full Windows port.

## Approved Windows visual redesign (24 December 2026)

The native Windows preview uses the existing shared app artwork, with its
light palette and all 18 X-M5 display labels generated from RecipeTheme.swift
and RecipeParameter.swift. Run the sync script after changes to the shared
presentation sources; run it with -Check to detect drift. The Mac layout is
the visual benchmark; the Windows frontend uses standard Windows window
chrome, resizable sidebar, search, aligned setting rows and expandable source
JSON. Ctrl+O opens a library and Ctrl+F focuses search. The sample fixture
under Windows/Fixtures is explicitly synthetic, not recommended recipe data.

Release build succeeded without compiler warnings/errors; all 14 existing
preview fixture checks passed, and the demo fixture bytes were unchanged.
The user viewed the running app and confirmed the redesign is better and
comparable to the Mac version. Interactive keyboard, resize and search UI
acceptance tests remain to be performed; screen-automation permission was
not granted. Core Swift tests passed separately (58/58). The preview remains
read-only; local storage, editing, USB device integration, and Codex final
review are later gates.
