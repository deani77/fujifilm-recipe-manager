#!/usr/bin/env python3
"""Reject tracked paths that must remain outside this public repository."""
import os
from pathlib import PurePosixPath
import subprocess
import sys

PRIVATE_DIRECTORIES = {
    "local-data", "backups", "captures", "camera-downloads", "upload-snapshots",
    "library-snapshots", "import-snapshots",
}
PRIVATE_SUFFIXES = {
    ".dat", ".raf", ".dng", ".jpg", ".jpeg", ".heic", ".heif", ".log",
    ".previous", ".p12", ".pfx", ".pem", ".key", ".mobileprovision",
}
PRIVATE_PREFIXES = (
    "before-upload-", "camera-downloads-", "upload-snapshots-",
    "library-snapshots-", "import-snapshots-",
)

def forbidden(path: str) -> bool:
    parts = PurePosixPath(path.lower()).parts
    name = parts[-1]
    return (
        any(part in PRIVATE_DIRECTORIES for part in parts[:-1])
        or PurePosixPath(name).suffix in PRIVATE_SUFFIXES
        or name in {"library.json", ".env"}
        or name.startswith(".env.")
        or name.startswith(PRIVATE_PREFIXES)
    )

def main() -> int:
    # NUL delimiters preserve spaces, newlines and non-ASCII filenames.
    result = subprocess.run(["git", "ls-files", "-z"], check=True, stdout=subprocess.PIPE)
    paths = [os.fsdecode(raw) for raw in result.stdout.split(b"\0") if raw]
    blocked = [path for path in paths if forbidden(path)]
    if blocked:
        # Filenames may themselves contain private information. Do not echo them in CI.
        print(f"Private-data path check failed: {len(blocked)} tracked file(s). "
              "Review the staged/tracked paths locally before committing.", file=sys.stderr)
        return 1
    print(f"Private-data path check passed ({len(paths)} tracked paths).")
    return 0

if __name__ == "__main__":
    sys.exit(main())
