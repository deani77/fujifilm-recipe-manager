# Experimental X-M5 upload

## Scope and current evidence

The owner requested development of a camera-upload mechanism on 30 November 2026
and explicitly chose **Leave hardware testing for later**. No camera discovery,
preview, session or recipe write is authorized by the software/UI validation work
in this change. Hardware recipe-write compatibility remains unverified. The
existing read path was previously tested on the owner's X-M5 firmware 1.30.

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
The UI can reveal a saved snapshot. It is not an official restorable settings backup.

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

## Software validation and next hardware gate

Synthetic tests cover name bounds, rejected parameters/slots, dependency conflicts,
selected-slot targeting, signed and NR encoding, grain normalization, WB/Kelvin order,
priority ordering, baseline drift, snapshot failure, wrong-selector protection,
refused/ignored writes, collateral bank changes and invalidated-transport restoration.
All 35 XCTest cases passed, including 12 new upload cases. The release macOS app was
packaged and its signature verified. An isolated sandboxed UI copy with a distinct
bundle identifier imported a synthetic recipe, displayed the upload sheet and C1–C4
picker, and selected C4 without discovery. Backup/recovery and still-slot boxes stayed
unchecked; preview and upload remained disabled. The preview app was closed afterward.
No camera browser, session or command was started for this change. The UI showed no
clipping in the inspected idle sheet. The before/after table, overwrite confirmation
and busy states still need a controlled hardware or transport-injected UI test.

Before the first hardware test, follow [SAFETY.md](SAFETY.md): select one expendable
JPEG still bank, establish backup applicability and the official recovery procedure,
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
