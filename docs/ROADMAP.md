# Phase boundaries and acceptance

## Phase 1 deliverables

- Inspected initial repository: README only at `e4dd976`; no existing app or licence.
- Researched official X-M5 backup mode, C1–C4 and dial behavior, FujiSync, community PTP notes, libgphoto2, libpict, libfuji and Apple ImageCaptureCore.
- Recorded evidence strength, X-M5 unknowns, selector-write risk, backup limitations and licence obligations.
- Established an original dependency-free Swift package, SwiftUI shell, shared scope module, macOS build CI and documentation.
- Camera access remains absent. No camera settings were changed.
- Work is proposed on `phase1/research-and-project-initialisation` in an unmerged PR.

Build and delivery results are reported in the PR. No hardware or restoration validation is part of this phase.

## Proposed Phase 2 — requires owner approval

Build an offline recipe library with explicit import/export and user-entered recipe metadata. Add synthetic fixtures for document migrations and unknown-field preservation. Separately develop a strict read-only device inspector after reviewing the safety plan and obtaining the required camera access/mode permissions. Test macOS packaging and sandbox permissions.

Expected outputs: local library usable without camera or internet, identity/firmware diagnostics, documented transport visibility and supported read evidence. If bank enumeration needs selector writes, record it as blocked pending a separate approved state-changing experiment. Do not expand Phase 2 approval into blanket upload or restore authorization.

## Later experimental USB milestone — not authorized

Only after a validated original backup and agreed recovery route: investigate selector behavior on X-M5, confirm C1–C4 mapping and still/movie safety, validate individual parameter encodings/ranges and names, then one-bank write/readback/reconnect/recovery. Expand coverage only on evidence, keyed to model and firmware. Keep writes unavailable for unverified profiles.

If USB remains unsupported, the offline library and manual camera-entry workflow remain useful. Do not work around unsupported USB by editing opaque backup blobs or deploying firmware modifications.

## Owner gate

Review the Phase 1 PR and findings before starting Phase 2. No merge, Phase 2 implementation, camera test or write experiment is authorized by this Phase 1 task.

## Phase 2 authorization and delivery update

The owner approved Phase 2 on 23 November 2026, then confirmed no official backup is available and deferred camera testing. The offline library, synthetic tests, app packaging and identity-inspector implementation proceed under that approval. The camera-test portion remains deferred. Phase 1's original owner gate is historical; development approval does not authorize merging either PR. No settings-write or selector experiment is authorized.

See PHASE2_VALIDATION.md for delivered scope and evidence. A later owner-led camera test requires the backup/safety prerequisites, with explicit approval for any mode changes or state-changing experiments.

## Camera transfers in the macOS app

- **Download C1–C4** reads all four slots using the existing camera reader. Add the recipes to the offline library only after the full read and original selector restoration succeed. Use the camera's saved names, fall back to the slot label for unnamed recipes, and retain the source slot. Show recipes alphabetically by name.
- **Upload to camera…** starts from a selected library recipe. Offer C1, C2, C3 and C4 as explicit destinations. Read the chosen slot and show its current name alongside the incoming recipe name before asking for confirmation.
- Write the library recipe's name as well as its supported settings. Validate the name and settings before changing any recipe fields. Ask the user to edit an unsupported name before uploading. Leave unspecified fields unchanged.
- Read the chosen slot back and verify the written name and values before reporting success. Report any partial write or unconfirmed selector restoration. Verify the initial upload on the supported X-M5 firmware with owner authorization before releasing it.
