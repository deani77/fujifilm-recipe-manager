#!/usr/bin/env python3
"""Exercise the path guard using an isolated synthetic index, not real user files."""
import pathlib
import subprocess
import sys
import tempfile
import unittest

GUARD = pathlib.Path(__file__).with_name("check-tracked-private-data.py").resolve()

class PrivateDataGuardTests(unittest.TestCase):
    def test_tracked_paths_and_redacted_diagnostics(self):
        with tempfile.TemporaryDirectory() as directory:
            root = pathlib.Path(directory)
            subprocess.run(["git", "init", "-q"], cwd=root, check=True)
            good = [
                "Tests/RecipeCoreTests/Fixtures/future-fields-v1.json",
                "Tests/RecipeCoreTests/Fixtures/legacy-v0.json",
                "Packaging/Assets/AppIcon.png",
                "Sources/RecipeCore/RecipeBackupStore.swift",
                "docs/SAFETY.md",
            ]
            bad = [
                "Local-Data/camera.json", "nested/backups/secret name.json",
                "capture.RAF", "library.json", "library-snapshots-example.json",
                "nested/clip.HEIC", ".env.local", "signing.key", "file\nname.DAT",
            ]
            def stage(paths):
                for name in paths:
                    path = root / name
                    path.parent.mkdir(parents=True, exist_ok=True)
                    path.write_text("synthetic")
                    subprocess.run(["git", "add", "-f", "--", name], cwd=root, check=True)
            def run_guard():
                return subprocess.run([sys.executable, str(GUARD)], cwd=root,
                                      capture_output=True, text=True)

            stage(good)
            self.assertEqual(run_guard().returncode, 0)
            for name in bad:
                stage([name])
                result = run_guard()
                self.assertEqual(result.returncode, 1, name)
                self.assertNotIn(name, result.stdout + result.stderr)
                subprocess.run(["git", "rm", "--cached", "-q", "-f", "--", name], cwd=root, check=True)
            self.assertEqual(run_guard().returncode, 0)

if __name__ == "__main__":
    unittest.main()
