# Fujifilm Recipe Manager

An offline-first macOS recipe notebook built with Swift and SwiftUI, initially targeting the Fujifilm X-M5. Create, edit, search, duplicate, import and export recipes on your Mac. No account or internet connection is required.

**Offline library and tested X-M5 firmware 1.30 C1–C4 download, with experimental chosen-slot upload.** The sandboxed app passed repeated downloads, a name-only upload/restoration and a bounded Clarity upload/restoration. Restored-name persistence passed after an owner-reported power cycle and fresh readback. Native USB disconnect/error validation remains pending; synthetic regression tests are not evidence of physical failure behaviour. Download changes only the edit-bank selector and restores its original value; it does not write recipe settings.

## Build and run

Requires macOS 14+ and Xcode 15 / Swift 5.9+.

```sh
swift test
swift run RecipeManager
```

To create an ad-hoc signed, sandboxed application bundle:

```sh
Scripts/package-app.sh
unzip "dist/Fujifilm-Recipe-Manager-macOS-$(uname -m).zip" -d /tmp/RecipeManagerPreview
open "/tmp/RecipeManagerPreview/Fujifilm Recipe Manager.app"
```

The script signs in a temporary folder and outputs a ZIP, avoiding cloud-sync metadata being attached to a loose bundle before archiving. Extract into a local folder (such as Downloads) to run it. The bundle includes USB and user-selected-file entitlements, with no network entitlements. It is a development build, not notarized or signed for public distribution. Builds target the current host architecture. Open `Package.swift` in Xcode to inspect the source.

## iPhone and iPad (offline library and USB backup development build)

The independent SwiftUI mobile target lives in `Mobile/` and links the existing `RecipeCore` library. It uses the same versioned recipe JSON as the Mac and Windows versions. This phase supports local creation, editing, search, duplication, deletion with recovery, JSON import/export and backup browsing. Imports add new recipes and preserve identical entries; conflicting names or metadata are refused as a whole, with the incoming document retained as a backup. Backups can recover a deleted recipe into a readable library; if the active library itself cannot be loaded, all writes and backup imports remain locked until it is repaired or replaced separately. Cable-only X-M5 discovery, identity and C1–C4 recipe backup are available for the validated firmware; recipe upload and wireless camera transport remain disabled. The optional Import from screenshot action uses the system Photos picker or Files to read only a selected image, recognizes written recipe text locally with Apple Vision, and lets you edit the recognized text and review supported values before opening the recipe editor. No image or raw OCR text is saved automatically, no broad Photos permission is requested, and no network or EXIF inference is used. Unsupported, conflicting or unreadable values require manual verification.

Generate and build the simulator project using Xcode and XcodeGen:

```sh
xcodegen generate --spec Mobile/project.yml
open Mobile/FujifilmRecipeManagerMobile.xcodeproj
```

Select the `RecipeManagerMobile` scheme and an iPhone or iPad simulator. To run the mobile tests, choose Product → Test. The app requires iOS/iPadOS 17 or newer and stores its own library in its app container, separate from desktop libraries. Transfer a recipe library manually through Files using Import JSON or Export JSON; there is no cloud dependency or automatic sync. A signed Build 9 was tested on a physical iPad mini (A17 Pro) with the X-M5 on firmware 1.30. For the validated workflow, connect via a USB-C data cable in USB RAW CONV./BACKUP RESTORE mode and use Scan USB → Backup C1–C4 directly; save the preview to Backups, then review import into the local library. The backup performs its own identity check, temporarily selects each slot and verifies restoration of the original selector before producing a preview. It does not write recipe settings. A separate identity session immediately before backup can require reconnecting; upload, Bluetooth and Wi-Fi remain out of scope. See [mobile USB validation](docs/MOBILE_USB_VALIDATION.md).

## Library

Use **New recipe**, enter the recipe and attribution, then **Save recipe**. Blank settings remain unspecified; numbers use display units rather than PTP values. Saving edits the local library. Uploading to a chosen camera slot is a separate preview and confirmation. Unsupported/imported fields are retained locally.

The **Library** menu imports or exports versioned Recipe Manager JSON. Import recognises recipes by name (case-insensitive, ignoring surrounding spaces). Identical entries are kept once; differing settings or metadata require an explicit choice. A cancelled or failed merge leaves the library unchanged. Conflicting document metadata is rejected. Older duplicate-name libraries remain readable; use Library → Resolve duplicate names before saving. Exports are local recipe documents, **not camera settings backups**. See [document format and storage](docs/LIBRARY_FORMAT.md) for details, migration and file recovery.

Delete a selected recipe using the sidebar trash button, the list’s right-click menu, the Delete key while the list is focused, or the detail-view Delete action. Confirm before removing it. A recovery copy is saved first; recover recipes through **Library → Recipe backups…**. Camera slots are unaffected.

## Recipe backups and duplicate names

**Library → Recipe backups…** shows source downloads, pre-upload snapshots, imported documents and pre-change library copies. Downloads save every slot before merging, so repeated names never discard the backup of a slot. Upload saves and reads back its snapshot before writing. Backups are kept separately from the one-recipe-per-name library and are not automatically deleted. Inspect them, reveal them in Finder, or import recipes back into the local library. Importing a backup never writes to the camera.

New recipes use dropdowns for X-M5 adjustments and must pass local name, value and dependency checks. The editor explains missing WB shifts and inactive settings. **Clear inactive settings** only changes the draft when explicitly selected. Existing imported/future values can be preserved locally with compatibility warnings; the destination is checked during upload preview.

## Import recipes from the X-M5

Choose **Download C1–C4** in the toolbar to add all four camera recipes to the offline library. Recipes display alphabetically by name. Keep an untouched official settings backup, select **USB RAW CONV./BACKUP RESTORE** on the camera, and close other camera apps first. Downloads require X-M5 firmware 1.30 and an original selector within C1–C4. The app saves the recipes after verifying that the original selector was restored.

The developer utility uses the same camera reader and exports JSON for **Library → Import JSON…**.

```sh
swift run RecipeCameraImport --backup-confirmed --output /absolute/path/X-M5-Recipes.json
```

Use a new output path. The utility changes the edit selector, verifies each selection, reads each bank, then restores and verifies the original selector before exporting. On a timeout or disconnect it invalidates the transport and reports unconfirmed restoration if it cannot verify recovery; it does not blindly retry. It never writes names or recipe settings. It does not merge into the live library automatically.

The export retains raw properties, missing-field information and provisional display mappings. Compare the imported values with the camera menus. It does not include custom WB calibration, every WB mode's shifts, still/movie assignment, or the entire camera configuration; it is **not a settings backup**. See [hardware validation and limits](docs/CAMERA_IMPORT_VALIDATION.md).

## Experimental upload to a chosen slot

Select a library recipe and choose **Upload to camera…**, then choose C1, C2, C3 or C4.
Confirm you have an untouched official backup for that camera and know the recovery
procedure, and that the destination is a JPEG still-photo slot that may be overwritten.
**Read destination preview** reads all four banks and restores the edit selector;
it does not write recipe settings. Review the destination's existing name, incoming
name and changed settings before confirming **Overwrite Cn**. A fresh session checks
the same camera and unchanged baseline, saves a private local snapshot, writes only
the planned name/settings, reads them back, compares all four catalogued banks and
restores the selector. Success also requires confirmed session closure.

This is experimental development code. The app shares discovery across downloads
and upload sheets while opening and closing a separate session for each operation.
Sandboxed C4 name-only and Clarity upload/restoration tests passed. Restored-name
persistence passed after an owner-reported power cycle and fresh readback; the
Clarity test has immediate readback evidence only. Native disconnect/error tests
remain pending. Writes are not atomic and
are not automatically rolled back. A failed or timed-out write can leave the slot
partially changed. Do not blindly retry. Names are limited to 1–25 printable ASCII
characters, unknown parameters are rejected, and state conflicts are refused rather
than silently disabling settings. Custom white-balance calibration and unexposed
camera settings are not uploaded. See [upload scope and validation](docs/CAMERA_UPLOAD.md).

## Camera inspector

Opening the inspector does not start scanning. A future owner-led test requires an official backup acknowledgement, then an explicit scan and identity request. Only local Fujifilm USB devices are listed. The sole PTP command is GetDeviceInfo; the serial number is discarded. There is no bank-selector, capture, tether-enable, restore or settings-write API. No hardware compatibility is claimed from parser tests or bundle signing.

## Documentation

- [Core requirements and current feature coverage](docs/FEATURE_COVERAGE.md)
- [Camera compatibility and processor-family targets](docs/CAMERA_COMPATIBILITY.md)

- [X-M5 USB protocol, evidence and implementation boundaries](docs/USB_PROTOCOL.md)
- [Phase 1 feasibility and evidence](docs/FEASIBILITY.md)
- [Open-source and licence review](docs/LICENSING.md)
- [Architecture](docs/ARCHITECTURE.md)
- [Backup safety](docs/SAFETY.md)
- [Phase boundaries](docs/ROADMAP.md)
- [Phase 2 validation and limitations](docs/PHASE2_VALIDATION.md)

The initial repository contained only a short README. The implementation has no third-party code or dependencies. A project distribution licence remains an owner decision; public visibility alone does not select one. Potential iPhone support can reuse domain documents but still needs a separate app and transport investigation.

PRs remain subject to owner approval before merging. Phase 2 does not authorize camera writes, selector changes or restoration experiments.
