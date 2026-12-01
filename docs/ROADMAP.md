# Product roadmap

The owner's current core requirements and implementation status are recorded in [FEATURE_COVERAGE.md](FEATURE_COVERAGE.md). Early phase gates have been superseded by subsequent owner-approved library, download and experimental upload development. Pull requests remain subject to owner review before merging.

## Implemented

- Offline library, versioned JSON import/export and unknown-field preservation.
- X-M5 1.30 C1–C4 download and experimental chosen-slot upload with preview, pre-write backup and verification.
- Name-based uniqueness, identical-import recognition, explicit conflict review and recovery documents independent of the library.
- Shared X-M5 setting dropdowns, new-recipe compatibility checks and an offline Linux preview.
- Backup browsing and an explicit model/firmware transfer gate with a manufacturer-linked processor-family target catalogue.

## Deferred hardware validation

The owner deferred camera testing. Complete the updated macOS GUI upload flow and transport disconnect/error regression tests when testing resumes. Do not connect, change selectors, write recipes, or claim physical compatibility from offline tests alone.

## Remaining product work

- Extend settings/slot/transport profiles to additional X-Processor 5 cameras using [CAMERA_COMPATIBILITY.md](CAMERA_COMPATIBILITY.md). Sharing a processor alone does not satisfy this milestone.
- Complete Linux UI editing/import/export and investigate a Linux USB transport if requested; the current preview remains offline.
- Public distribution licensing, signing and notarisation remain owner decisions.

Recipe recovery documents are not full camera settings backups. Keep official camera backups; do not edit opaque vendor backup blobs or use firmware modifications to bypass unsupported access.
