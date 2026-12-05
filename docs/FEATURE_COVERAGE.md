# Core requirements and feature coverage

Updated 6 December 2026. The owner requested these five functions and subsequently resumed bounded camera testing.

| Requirement | Current behavior | Remaining limit |
| --- | --- | --- |
| Camera recipes to computer | Download C1–C4, verify selector restoration, then save a separate read-back-verified recovery document before merging into the library. Every slot is retained in that document, even when names repeat. | X-M5 firmware 1.30 only; custom WB calibration and unexposed settings are excluded. |
| Chosen upload slot with prior backup | Explicit C1–C4 selection, destination preview, baseline revalidation, private recovery file saved and verified before any recipe write, written-value verification, unrelated-bank checks and selector/session cleanup. | Sandboxed GUI name-only upload and restoration passed; restored-name persistence passed after an owner-reported power cycle and fresh readback; a bounded GUI Clarity upload/restoration also passed; native disconnect/error tests remain pending. No automatic rollback; failure may leave a partial upload. |
| One library copy per recipe name | Trim surrounding whitespace and compare names case-insensitively with a fixed locale. Recognise identical imports/downloads without inserting duplicates; differing records require Keep current, Use incoming or Cancel. Preserve library IDs on replacement. Manual saves reject an occupied name. Duplicate action chooses an unused suffix. | Older duplicate-name libraries remain readable and untouched until Resolve duplicate names is chosen; saving requires resolution first. |
| Manual entry with dropdowns | X-M5 adjustment menus shared by macOS and Linux. New recipes must pass local value/name/dependency checks. The macOS editor explains missing WB shifts, inactive values, grain size and dynamic-range prerequisites before saving. Color is disabled for monochrome simulations. Clear inactive settings is explicit. | Settings may be unspecified. Imported/future fields can still be retained locally, with compatibility warnings. Actual destination-dependent checks remain mandatory at preview/upload. Names and descriptive metadata use text. |
| All cameras sharing the X-M5 processor | Explicit transfer profile and manufacturer-linked X-Processor 5 target catalogue are available in Library → Camera compatibility. Unknown models/firmware stop before property commands. | This requirement remains incomplete. The only enabled transfer profile is X-M5 1.30; additional models need their own slot/menu/protocol evidence and hardware validation. See CAMERA_COMPATIBILITY.md. |

## Storage and recovery decisions

The live library enforces one name per recipe. Recovery documents are independent history and may contain repeated names; applying library uniqueness to them would discard per-slot evidence. Downloads and imported documents are saved before name resolution. Library copies are saved before import replacements or duplicate consolidation. Upload snapshots are saved and read back before the first recipe write. If saving or verification fails, the corresponding library/recipe write does not proceed. On macOS, list deletion is available from the sidebar trash button, right-click menu and Delete key. It asks for confirmation and saves a pre-deletion recovery document before removing the local entry. Linux also offers a confirmed sidebar/detail deletion with a recovery file. Backups are never automatically pruned.

Library → Recipe backups lists camera-downloads, upload-snapshots (including older files), library-snapshots and import-snapshots beside the active library. Inspect recipes, reveal a file in Finder, or import it into the local library. Importing never writes to the camera or restores a complete camera backup. Quit the app and preserve the live file before any manual file-level recovery.

Identical import matching ignores IDs and volatile camera timestamp/slot/restoration metadata, including the app-generated slot note. Unknown fields, user notes, attribution, model/firmware and raw camera properties participate in conflict detection. Document-level metadata conflicts continue to reject the entire merge. Both source and pre-change recovery documents preserve the originals. A conflict choice replaces the complete recipe record, including its metadata, while retaining its library ID; the comparison displays the differences.

## Keeping implementation simple

RecipeDocument owns matching, save rules and all-or-nothing merge candidates for both desktop apps. RecipeBackupStore owns private, no-overwrite, verified files and listing. UI views coordinate these existing core operations. Editor/download/upload enum mappings have one shared table. Existing persistence locks, atomic replacement, unknown JSON preservation, camera transaction checks and selector restoration remain.

No third-party runtime dependency, database, background camera activity, automatic migration, backup deletion or new network entitlement was added. Linux remains an offline preview: browse/search/create/delete/reload, shared name uniqueness and new-recipe validation. Camera transfers, editing existing records and UI import/export are still unavailable on Linux.

## Validation

- 55 XCTest cases pass on macOS, covering existing transfer safeguards plus name/ID conflicts, cancellation, repeated downloads/imports, old duplicate libraries, unknown metadata/raw values, immutable backup files, permissions, disk failures, unsupported profiles and editor dependencies.
- Isolated native macOS GUI preview with synthetic data: conflict comparison, cancel, Use incoming, original duplicate recovery document, backup import, repeated import without extra entries, new-recipe dropdowns, invalid camera name rejection, required WB shifts, successful manual save, list Delete-key/right-click prompts, deletion cancellation, confirmed deletion and recovery by importing its pre-deletion backup.
- Fixed an issue found during GUI verification: dismiss the backup sheet before opening import conflict review so its modal dialog is visible.
- No real library migration, camera connection, selector change, camera write or physical validation was performed. Linux build and release-package results are reported in the PR/delivery notes.
