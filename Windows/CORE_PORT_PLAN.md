# Historical Stage 2: Windows shared-core compatibility

This document records the initial port plan and earlier validation gates.
The later offline editor and C1–C4 download implementation are documented in
README.md. At the initial stage, the native WPF preview remained read-only until
the existing Swift RecipeCore could be exercised on a Windows host. Do not substitute the prototype parser for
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

## Windows native verification (24 December 2026)

Swift 6.4.4 (x86_64-unknown-windows-msvc), MSVC 14.44.35207 and SDK
10.0.26100.0 compiled and ran a native smoke program. The unmodified package
failed at the Glibc import. The Windows-only C adapter now provides an
exclusive persistent lock and a no-overwrite backup file with a protected DACL
at creation (current user and system only). It verifies the actual handle's
DACL before writing, flushes and verifies the exact bytes. Existing POSIX code
is retained. The equivalent Windows ACL check replaces only the POSIX mode
assertion on Windows.

Windows Swift tests: 58 passed, including 3 new Windows-only tests for
held-lock contention and reuse, backup privacy and reparse rejection, and
failure of the previous-copy operation preserving original bytes. Existing
WPF fixture tests: 14 passed. The first Swift build emitted toolchain module
warnings; the subsequent incremental build passed. The three local models
reviewed the approach; their suggestions were checked against the real tests.

The WPF preview is still read-only and does not yet call this Swift library.
Mac and Windows should share RecipeCore, JSON schemas and design resources,
but run separately with their own local storage and backups. The Windows UI
may use a native layout while keeping the Mac app's visual quality and palette.

Remaining gates before editing: fresh Mac/Linux regression tests, Windows
directory ACL/path hardening (new directories currently inherit their parent
ACL; backup files have private protected DACLs), independent-process contention
and adversarial concurrent path replacement tests. The path checks are not a
guarantee against malicious simultaneous directory substitution. Use only trusted
local app-data storage. No physical camera or private recipe library has been
accessed. Codex final review remains required before merging.

## Additional Windows storage tests

Parent directory handles are opened top-down and retained without delete sharing
during the lock/backup operation. Missing directories are created with a protected
user/SYSTEM DACL containing inheritable full-access entries, verified on the opened
directory. Existing directory ACLs are not changed. The library and previous-copy
destination reject reparse points and multiple hard links; the backup verifies
bytes on its original handle before closing. Tests passed for new directory ACLs,
ordinary rename contention/release, and rejection of library/previous symlinks.
61 shared-core tests passed on Windows. Separate-process lock contention, a
malicious same-user actor, and Mac/Linux regression remain unverified; keep
working on synthetic data until these gates are addressed.
The local models incorrectly described the existing owner check and exact two-ACE
policy; these suggestions were rejected rather than weakening the ACL.
