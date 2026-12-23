# Experimental X-M5 upload

## Scope and current evidence

The owner requested upload development on 30 November 2026, initially deferred
hardware testing, and subsequently authorized a C4 test with an official backup
and confirmed JPEG still-photo destination. The name-only test passed on
30 November, and full recipe upload and restoration passed on 1 December 2026
on the owner's X-M5 firmware 1.30. These tests validate the bounded shared writer,
not an unrestricted camera-compatibility claim. See the hardware record below.

The new macOS flow provides an explicit C1–C4 destination, backup/recovery and
JPEG still-slot acknowledgements, a camera-derived before/after preview and a
separate overwrite confirmation. Changing the destination clears the preview and
still-slot acknowledgement. Preparing a preview uses selector writes and restores
the original selection; it is not a strictly read-only camera operation.

## Write boundary and verification

- `BankImportCommand` remains selector-only. `CameraTransferCommand` adds a separate
  write payload whose value can only be constructed by the upload planner.
- Restrict the camera to X-M5 firmware 1.30 and one enumerated Fujifilm USB device.
  Keep the framework's device UUID in memory to require the same camera between
  preview and confirmation; do not persist or log that identifier.
- Reject invalid names and unsupported parameters before discovery. Names use
  bounded PTP UCS-2 framing with a conservative printable-ASCII, 25-character limit.
  Raw imported properties never become writes.
- Re-read all four banks in the confirmed upload session and require exact equality
  with the preview, including optional-property support. Save a new local JSON
  snapshot before the first recipe write. Snapshot creation failure prevents writes.
- Check the destination selector before every recipe write, serialize commands and
  verify every response and immediate readback. Stop on the first refusal or mismatch.
  After the write set, read all four banks and compare the expected destination plus
  every unmodified catalogued property and non-target bank. Restore and verify the
  original edit selector, then require session closure before reporting success.
- A process-wide session lease prevents overlapping download/preview/upload sessions;
  the shared library model also blocks simultaneous starts from multiple app windows.
- Timeout, malformed framing, disconnect or invalid-session responses invalidate the
  transport. Restoration through an invalidated transport sends no command. Report
  unconfirmed restoration and possible partial changes. Do not retry or roll back
  recipe fields automatically. Only selector restoration is attempted after failure.
- A matching readback is not a power-cycle persistence test or a whole-camera
  collateral-change test. Still/movie assignment, HEIF/JPEG format, ISO, custom WB
  calibration and dormant per-mode WB shifts are not fully represented in the
  catalog. The user must confirm the JPEG still-slot and appropriate recovery route.

Snapshots are stored privately in the app's Application Support directory under
`FujifilmRecipeManager/upload-snapshots`, with a unique filename and permissions 0600.
The default path follows the active library location; development libraries keep separate snapshots. Snapshot files refuse overwrite and their bytes are read back before writing any recipe property. The UI can reveal a saved snapshot; Library → Recipe backups can inspect or import it into the local library. Importing never writes to the camera. It is not an official restorable settings backup.

## Supported parameters and state rules

The writer supports the recipe name, film simulation, dynamic range and priority,
grain strength/size, Color Chrome and FX Blue, WB mode, Kelvin, WB shifts, highlights,
shadows, color, sharpness, High ISO NR and clarity. Exposure guidance remains local.
Unknown parameter keys fail validation; unrelated raw metadata is retained locally.

Library values are validated against their menu ranges/steps. Signed tone values
use ×10, WB shifts use unscaled signed words, NR uses the non-linear lookup, and
enum values use the attributed reference mappings. Omitted parameters are preserved.

Grain Off is written as 1, with its remembered size reconstructed through 2→1
(Small) or 5→1 (Large), and verified as 6 or 7. The preview explains this temporary
state. A WB mode/Kelvin change requires both shifts explicitly; mode precedes Kelvin
and both shifts are rewritten afterward, even if their old numbers matched. Kelvin
requires Color temperature mode. D-Range Priority Off precedes dependent DR/tone
writes; conflicting dependent changes with final priority On are rejected. Changed
Color under a monochrome simulation is rejected. These conservative limits prevent
silent omission and speculative temporary-mode writes. ISO/file-format refusal can
still occur and must be reported as a possible partial upload.

## Historical software validation and initial hardware gate — 30 November 2026

Synthetic tests cover name bounds, rejected parameters/slots, dependency conflicts,
selected-slot targeting, signed and NR encoding, grain normalization, WB/Kelvin order,
priority ordering, baseline drift, snapshot failure, wrong-selector protection,
refused/ignored writes, collateral bank changes and invalidated-transport restoration.
All 35 XCTest cases passed, including 12 new upload cases. The release macOS app was
packaged and its signature verified. An isolated sandboxed UI copy with a distinct
bundle identifier imported a synthetic recipe, displayed the upload sheet and C1–C4
picker, and selected C4 without discovery. Backup/recovery and still-slot boxes stayed
unchecked; preview and upload remained disabled. The preview app was closed afterward.
No camera browser, session or command was started during that isolated UI check. The UI showed no
clipping in the inspected idle sheet. The before/after table, overwrite confirmation
and busy states still needed a controlled hardware or transport-injected UI test at that stage.

The initial hardware test was subject to [SAFETY.md](SAFETY.md): select one
expendable JPEG still bank, establish backup applicability and the official recovery procedure,
record assignments/dial/auto-update/ISO states, and review the exact change. Start
with one mapped change, not a full recipe. Compare camera menus, all four banks and
unrelated settings, then verify persistence after an owner-controlled power cycle.
Restore only with separate explicit owner authorization. Record failures honestly;
do not flip the locally validated recipe-access flag based on synthetic tests.

## Attribution

Encoding and sequencing rules are adapted from **zgrimz and contributors,
Fujifilm PTP reference**, revision
[`d78c79b7558169bace8cace483daf6975eb148aa`](https://github.com/zgrimz/fujifilm-ptp-reference/tree/d78c79b7558169bace8cace483daf6975eb148aa),
under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/), including its
[value encodings](https://github.com/zgrimz/fujifilm-ptp-reference/blob/d78c79b7558169bace8cace483daf6975eb148aa/docs/03-encodings.md)
and [bank behavior](https://github.com/zgrimz/fujifilm-ptp-reference/blob/d78c79b7558169bace8cace483daf6975eb148aa/docs/04-custom-slots.md).
Changes include conservative field validation, rejected dependency conflicts,
preview revalidation, private snapshots and fail-closed transaction orchestration.
The reference is provided as-is; see its
[license and warranty disclaimer](https://github.com/zgrimz/fujifilm-ptp-reference/blob/d78c79b7558169bace8cace483daf6975eb148aa/LICENSE).

## Hardware record — 30 November / 1 December 2026

1. The macOS app read C1–C4 and displayed the exact destination preview. The owner
   approved C4 and confirmed the untouched official backup, recovery procedure and
   JPEG still-photo assignment. The first approved operation changed only C4's name.
2. The two-session utility verified that preview, then failed to discover a camera
   in the subsequent upload session. It stopped before opening that session and
   sent no recipe write. This is an unresolved app-path discovery limitation.
3. A local single-session development utility reused the PR's native session
   adapter, planner and `CameraBankWriter`. It required exactly the approved name
   change, checked the full baseline before writing and saved a private snapshot.
   Name readback, other catalogued bank values, selector restoration and session
   closure passed. The owner confirmed the name survived a power cycle.
4. On 1 December the owner reported manually restoring the original name. A fresh
   four-bank snapshot and exact before/after review preceded explicit approval of
   the full replacement recipe. The same single-session adapter/core path wrote
   only the eleven changed catalogued properties of C4. Grain Off/Small read back
   with its remembered size. C1–C3 were byte-identical in the catalog; the selector
   was restored and session closure confirmed. The owner reported success after
   being asked to check the menus and power-cycle persistence. That physical
   check is owner-reported, not instrumented power detection.
5. The owner then requested restoration of the original C4 recipe. Its library
   settings matched the private original snapshot. The utility required the
   replacement baseline to remain unchanged, saved another snapshot, restored C4,
   verified immediate readback and saved a final four-bank snapshot. A separate
   local comparison found every catalogued property of C1–C4 byte-identical to the
   original pre-upload snapshot. The owner confirmed the original recipe settings
   were back on the camera. No official settings-backup restore was performed.

All real recipes, names, snapshots, captures and identifiers remain private outside
Git. No automatic rollback or failure/disconnect experiment was performed on the
camera. Catalog equality does not establish equality of dormant per-WB-mode shifts,
WB calibration, still/movie assignment, ISO, file format, or unexposed configuration.
At the end of this historical test, the full sandboxed two-session app
upload/overwrite flow was not validated because of the rediscovery failure.
The fix and subsequent bounded GUI validation are recorded below. Do not describe the
single-session utility result as an end-to-end app upload success. The UI remains
experimental and native transport error paths still need hardware regression tests.

## Rediscovery investigation and fix — 1 December 2026

A diagnostic reproduced the lifecycle failure without property writes: the first
ICDeviceBrowser delivered a Fujifilm camera callback and GetDeviceInfo succeeded;
after stopping that browser, a second browser received no camera callback during
its 30-second window. USB disconnection was ruled out for that reproduced pair.
An earlier diagnostic run had no USB camera connected and is not evidence of the
software failure. The exact internal ImageCaptureCore cause is not established.

The upload coordinator now owns one discovery browser across preview and confirmed
upload. Each operation still opens and closes its own exclusive camera session,
performs fresh GetDeviceInfo, matches the previewed device UUID, and revalidates
all four bank baselines before any recipe write. Discovery tracks device removal
and requires exactly one cached Fujifilm camera; it does not open sessions or write
settings automatically. Browser cleanup happens when the coordinator is released.

The fixed native diagnostic completed both consecutive identity-only sessions and
confirmed session closure. No selector or recipe property was written during this
investigation. All 36 existing XCTest cases passed. This verifies the previously
failing connection boundary through the native adapter. At that stage a complete
sandboxed GUI overwrite using the updated binary and disconnect/error regression
tests were still unverified; see the later bounded GUI validation below. Earlier single-session recipe upload/restoration evidence remains as
recorded above. The app remains experimental.


## Shared discovery across downloads and upload sheets — 2–6 December 2026

The 0.3.1 fix gives LibraryModel one CameraConnection shared by downloads and
separate upload sheets, extending discovery beyond one preview/confirmation pair.
Each operation still owns a separate exclusive session. Same-camera checks,
baseline revalidation, verified pre-write snapshots and selector restoration are
unchanged. Constructing the connection does not start discovery or a session.

Two consecutive downloads and an immediately subsequent upload preview succeeded
without reconnecting. Recovery snapshots retained all four banks and repeated
downloads did not create duplicate library entries. An initial zero-device result
coincided with USB absence, so that result alone is not evidence of the browser
lifetime fault; the separately reproduced lifecycle failure above remains the
software evidence. Quit protection and disabled library actions were also checked.

The owner-approved sandboxed name-only C4 GUI upload succeeded on 2 December,
including cancellation of its overwrite confirmation before the approved write.
After an owner-reported power cycle, fresh raw readback showed only the planned
name difference. Testing paused before restoration and resumed on 6 December.

All 55 software tests passed again. A fresh release build with debug symbols
disabled was staged outside the synced workspace, signed with the existing
sandbox/USB/user-selected-file entitlements and verified. The prior temporary
bundle had been removed; the workspace copy did not pass signature verification.
The fresh validation bundle used the existing isolated validation container.

The restoration preview contained only the original-name change. GUI restoration
verified values, unrelated banks, original selector restoration and session closure.
An independent four-bank download found only the C4 name changed from its fresh
pre-upload snapshot. The complete C4 dictionary matched the original snapshot.
Pre-existing differences in other banks from the older snapshot were preserved.
After another owner-reported power cycle, a fresh GUI download confirmed all four
raw bank dictionaries exactly matched the pre-cycle restored snapshot.

## Bounded mapped-setting GUI test — 6 December 2026

The owner approved a C4 Clarity 0 to -1 test and restoration to 0. The fresh
preview contained that single setting, with no name change. The sandboxed GUI
upload succeeded with verified snapshot creation, readback, unrelated-bank
comparison, original selector restoration and confirmed session closure.

A separate restoration preview read -1 and proposed only Clarity -1 to 0. Its
pre-upload snapshot independently preserved the test state. Comparing that state
to the fresh pre-test snapshot found exactly one changed raw property: C4 Clarity
(0xD1A2). Every other catalogued property in all four banks matched.

The GUI restoration succeeded with the same safeguards. A separate final
four-bank GUI download confirmed that all 96 catalogued raw properties across
C1–C4 matched the fresh pre-test baseline exactly, including C4 Clarity 0. The
isolated library recipe was returned to 0 and incoming conflict replacement was
cancelled. No power-cycle persistence claim is made for this mapped-setting test.

These tests validate bounded GUI round trips on X-M5 firmware 1.30, not every
mapping, camera profile or failure path. Native disconnect/error tests remain
pending; no intentional disconnection during a recipe write was performed.
Further physical writes require a fresh exact preview, untouched official backup
and separate owner approval. Whole-camera backup restoration remains unverified. Real
names, recipes, raw snapshots and identifiers remain private outside Git.
