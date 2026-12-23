# Product roadmap

The owner's current core requirements and implementation status are recorded in [FEATURE_COVERAGE.md](FEATURE_COVERAGE.md). Early phase gates have been superseded by subsequent owner-approved library, download and experimental upload development. Pull requests remain subject to owner review before merging.

## Implemented

- Offline library, versioned JSON import/export and unknown-field preservation.
- X-M5 1.30 C1–C4 download and experimental chosen-slot upload with preview, pre-write backup and verification.
- Name-based uniqueness, identical-import recognition, explicit conflict review and recovery documents independent of the library.
- Shared X-M5 setting dropdowns, new-recipe compatibility checks and an offline Linux preview.
- Backup browsing and an explicit model/firmware transfer gate with a manufacturer-linked processor-family target catalogue.

## Hardware validation and remaining checks

The owner resumed camera testing. Sandboxed GUI name-only upload and restoration passed; restored-name power-cycle persistence passed with fresh readback. A bounded Clarity GUI upload/restoration passed with independent four-bank baseline equality. Native USB disconnect/error validation remains pending. Additional simulated failure-recovery tests are recorded separately in [FEATURE_COVERAGE.md](FEATURE_COVERAGE.md); they do not establish physical USB behaviour. Further writes require review of their concrete preview and explicit owner approval. Do not claim physical compatibility from offline tests alone.

## Remaining product work

- Extend settings/slot/transport profiles to additional X-Processor 5 cameras using [CAMERA_COMPATIBILITY.md](CAMERA_COMPATIBILITY.md). Sharing a processor alone does not satisfy this milestone.
- Complete Linux UI editing/import/export and investigate a Linux USB transport if requested; the current preview remains offline.
- Public distribution licensing, signing and notarisation remain owner decisions.

Recipe recovery documents are not full camera settings backups. Keep official camera backups; do not edit opaque vendor backup blobs or use firmware modifications to bypass unsupported access.
