# Mobile USB recipe backup validation — 28 December 2026

## Tested scope

Build 9 (iPhone/iPad universal development build), physical iPad mini (A17 Pro),
Fujifilm X-M5 firmware 1.30, USB RAW CONV./BACKUP RESTORE, USB 04CB:030C.
The device advertised PTP and GetDeviceInfo returned 61 properties. No camera
serials, actual recipe names or camera data, screenshots, signing material,
or personal backups are committed.

- Scan USB followed by Read camera identity succeeded; the identity session
  closed successfully without changing recipe settings.
- After an app restart/reconnect, Scan USB → **Backup C1–C4** (without a separate
  Read camera identity action) displayed all four bank names, each with 16
  mapped values and retained raw camera values.
- The preview is emitted only after the shared reader verifies the original
  selector restoration and the transport confirms session closure.
- The owner explicitly saved the preview locally, reopened the Camera download
  in Backups and imported all four recipes into My Recipes. The UI displayed
  four entries and a sample of the expected C4 settings.
- This is a recipe backup, not a complete camera settings backup. Complete
  menu-by-menu verification of all four recipes was not performed.

## Connection lifecycle limitation

Build 8 could detect the camera once but subsequent discovery failed before
PTP. Build 9 retains one live ImageCaptureCore browser across scan, identity
and backup and revalidates the current device snapshot before opening a session.
The standalone identity check now works immediately after Scan USB, but the
camera was not recognized for a subsequent backup after closing that standalone
identity session. Restart/reconnect restored recognition. Do not count this as
a verified repeated-session fix. The validated path is fresh connection →
Scan USB → Backup C1–C4; backup performs its own identity check.

No automatic retry, upload, Wi-Fi, Bluetooth, firmware installation, camera
file operation or recipe-value write is implemented in this mobile change.
Only the existing bank selector is temporarily set; cancellation and disconnect
guard against partial results. If restoration or session closure is unconfirmed,
stop and confirm camera state before another attempt.

## Local verification

- 25 mobile unit tests passed, including the retained-browser, stale
  authorization callback, canceled timer, identity and backup safeguards.
- iPad mini simulator explicit-scan/backup-confirmation UI test passed.
- Universal signed Build 9 installed and version verified on the physical iPad.
- iPhone USB discovery and identity were tested in earlier builds; Build 9
  physical backup/import on iPhone and other cameras remains unverified.
- PC Qwen, Gemma and Granite local review followed by final Codex review
  approved the Build 9 test package. Hosted CI and merge approval are separate.

## Mobile upload preparation — development stage

The iPhone/iPad flow can prepare a destination preview only after an explicit
C1–C4 backup is read successfully, the original selector is restored, the session
is closed, and the backup is saved locally. The in-memory complete raw snapshot
is separate from imported recipe JSON. The existing core planner validates
recipe names, values, dependency order, supported properties, and C1–C4 target.
Each preview shows current versus proposed mapped values and does not issue PTP
commands. Changing recipe or slot discards the preview; a new scan, disconnect,
or closing/backgrounding the connection sheet invalidates the source.

A transport-injected single-use execution guard is implemented for offline
synthetic tests. It requires the exact draft identifier, target, matching
connection token and identity, official backup acknowledgement and JPEG
still-slot confirmation. The shared desktop writer re-reads all banks, rejects
drift, saves a private verified before-upload snapshot, checks each write and
unrelated banks, and restores the original selector. Cooperative cancellation
rejects subsequent recipe writes without suppressing selector recovery. No
automatic recipe rollback is attempted; recovery requires a separate confirmed
operation and fresh preview.

**The native iOS write adapter and live upload action remain disabled.** An
identity token does not prove physical continuity by itself. Future device
integration must bind it to the same live USB camera object, handle timeout and
disconnect invalidation, require exclusive session ownership and confirmed
closure, and never report success before that closure. Given the Build 9
rediscovery limitation, test a fresh iPhone direct backup and a single-session
preview/confirmation strategy before actual writes. Start only with an owner-
approved expendable JPEG still C-slot, untouched official settings backup,
one mapped setting, independent four-bank comparison and explicitly approved
restoration. No physical write has been performed by this mobile development stage.
