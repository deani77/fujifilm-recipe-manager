# Stage 2: Windows shared-core compatibility

The native WPF preview remains read-only until the existing Swift RecipeCore can
be exercised on a Windows host. Do not substitute the prototype parser for
authoritative writes or weaken the Mac/Linux paths.

## First build gate
- Verify the official Swift toolchain, MSVC x64 compiler and Windows SDK are
  installed; run the unmodified package build first and record actual diagnostics.
- Keep changes isolated on the Windows branch. Use the original synthetic fixtures;
  no camera access, no personal library and no USB transport target.
- Build/document the Windows branch with exact compiler and SDK versions.
  A passing WPF build is not evidence that Swift RecipeCore is portable.

## Platform storage contract
LibraryRepository currently uses a persistent lock file and nonblocking flock.
Use a Windows-specific adapter with a persistent lock path (open existing or create,
not CREATE_NEW on every acquire), exclusive sharing or a nonblocking byte-range
lock; distinguish contention from errors; release handles on every exit.
Preserve the byte comparison, previous copy rotation and atomic replacement contract.
Do not delete/recreate a held lock or silently resolve conflicts.

RecipeBackupStore must use no-overwrite creation with a private security descriptor
at creation time and verify the effective DACL; do not assume inherited ACLs or
write a backup in a public location before restricting permissions. Validate the
approved directory, reject untrusted reparse points and unsupported filesystems,
and fail closed if privacy cannot be established. Preserve exact readback.
Use current user SID and explicitly justified system access; do not grant Everyone
or suppress existing POSIX permission tests. On Windows verify equivalent privacy
with ACL tests rather than POSIX permission bits.

## Acceptance tests
1. All platform-independent JSON/version/Decimal/unknown-field and PTP planning
   tests pass with synthetic data. No physical camera connection.
2. Two independent repository instances: contention returns conflict without
   overwriting; after release, byte comparison still prevents stale saves.
3. Previous copy and atomic replace succeed, failed save keeps original bytes,
   existing backup is never overwritten; interrupted operations leave safe state.
4. Backup DACL prevents access by an unrelated account (or verify equivalent
   effective ACL with a synthetic test); no mutation on permissions failure.
5. Reject unsafe reparse points, blocked/unwritable path, malformed/oversized
   documents. Test legacy recovery discovery and preservation of unknown data.
6. Compare actual Windows results with the existing Mac/Linux suite before
   exposing edit/save/import/export through the WPF application.

## Review notes (local models)
Qwen, Gemma and Granite proposed Win32 file/lock APIs, DACLs and byte readback,
but all conflated the persistent repository lock with backup CREATE_NEW, proposed
post-creation ACL restriction or overclaimed unchanged test parity. Granite
also exhausted its output budget. Those suggestions are not adopted blindly.
The correctness gates above are based on existing source/tests and must be
verified on a real Windows build before runtime changes are accepted.
