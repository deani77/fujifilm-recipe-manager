# Architecture

## Current structure

```text
Sources/RecipeCore/             platform-neutral documents, matching, validation, backups and PTP planning
Sources/RecipeCameraTransport/  macOS ImageCaptureCore discovery, exclusive sessions and transfer adapter
Sources/RecipeManagerApp/       SwiftUI library/editor/upload/backup/compatibility views
Sources/RecipeCameraImport/     explicit camera-to-JSON developer utility
Linux/                         GTK offline preview using RecipeCore
Tests/RecipeCoreTests/          synthetic document, persistence and simulated-camera tests
Packaging/, Scripts/            sandboxed macOS development bundle and archive
```

There are no third-party runtime dependencies. The library and editor work without a camera or network. The app has USB and user-selected-file entitlements, with no network entitlement. Manufacturer links in the compatibility catalogue open in the user's browser.

## Library and recovery

RecipeDocument retains unknown JSON, explicit display units and optional settings. It owns name-based matching, manual saves and all-or-nothing merge candidates. Names are compared with a fixed locale, ignoring case and surrounding whitespace; IDs remain stable when a user chooses an incoming replacement. Unknown metadata participates in conflict detection. Legacy duplicate-name documents remain readable and are consolidated only on explicit review.

LibraryRepository uses an exclusive nonblocking lock, original-byte comparison, previous-copy rotation and atomic replacement. It refuses duplicate names in the live library. LibraryModel publishes state only after persistence succeeds. Editor drafts remain local until Save. Source import documents and pre-change libraries are stored independently in RecipeBackupStore, which refuses overwrite, uses private permissions and verifies saved bytes. Recovery documents intentionally retain all slots and duplicate names. List deletion also saves a recovery document before removing an entry. No automatic pruning or migration discards data.

RecipeParameter provides shared choices, enum encodings and dependency checks for both desktop apps. New manual recipes pass local compatibility checks; imported/future fields remain preservable. Preview still checks requirements that depend on actual camera state.

## Camera boundary

CameraInspector exposes only identity requests and discards serials. It cannot select banks or accept generic write commands. The separate transfer adapter owns discovery/session lifetimes, serializes operations and invalidates transport on timeout, disconnect or malformed replies. The upload coordinator retains discovery across separate preview and confirmed-upload sessions. A process-wide lease prevents concurrent transfers.

CameraProfile checks exact supported model/firmware before any property command. Only X-M5 firmware 1.30 is enabled. The manufacturer-linked processor-family catalogue does not grant access to additional models.

BankImportCommand permits only identity, property reads and C1–C4 selector writes. CameraBankReader verifies selections, reads banks, then restores and verifies the original selector. CameraTransferCommand adds a distinct recipe-write payload constructible only by CameraUploadPlanner. The writer revalidates all bank baselines, saves a verified local snapshot before any recipe write, checks destination selection before every write, verifies immediate readback and all catalogued banks, and restores the selector. Native transport also requires session closure. It does not automatically roll back recipe fields or retry invalidated commands.

Bounded macOS GUI name-only and Clarity round trips passed on X-M5 firmware 1.30; native disconnect/error paths, other mappings and additional camera profiles still require hardware validation. Tests and bundle signing do not establish physical camera compatibility or complete-settings backup/restore support. See CAMERA_UPLOAD.md and CAMERA_COMPATIBILITY.md.
