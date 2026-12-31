#!/usr/bin/env python3
"""Regression tests for the macOS CI changed-file allowlist."""

import pathlib
import sys
import unittest

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent / "lib"))
from ci_changes import requires_macos


def changed(*paths: str) -> bytes:
    return b"".join(path.encode("utf-8") + b"\0" for path in paths)


class ChangedFilesTests(unittest.TestCase):
    def test_only_frontend_tests_and_docs_skip_native(self):
        self.assertFalse(requires_macos(changed(
            "Frontend/tests/searchLoading.test.tsx",
            "Frontend/tests/nested/bridge.types.test.ts",
            "docs/TESTING.md",
        )))

    def test_existing_documentation_allowlist_still_works(self):
        self.assertFalse(requires_macos(changed(
            "AGENTS.md", "Frontend/README.md", "Scripts/check-frontend.sh",
            ".github/ISSUE_TEMPLATE/bug.yml",
        )))

    def test_production_config_fixtures_and_unknown_files_require_native(self):
        for path in (
            "Frontend/src/search.ts", "Frontend/dist/index.html",
            "Frontend/tests/helpers.ts", "Frontend/tests/fixture.json",
            "Frontend/package.json", "Frontend/tsconfig.json",
            "Astrid/Features/Player.swift", "AstridTests/BridgeTests.swift",
            "Astrid.xcodeproj/project.pbxproj", "Scripts/test.sh",
            ".github/workflows/ci.yml", "new-file.txt",
        ):
            with self.subTest(path=path):
                self.assertTrue(requires_macos(changed("Frontend/tests/a.test.ts", path)))

    def test_renames_require_both_paths_to_be_safe(self):
        # git diff --no-renames supplies the old and new paths separately.
        self.assertFalse(requires_macos(changed(
            "Frontend/tests/old.test.ts", "Frontend/tests/new.test.ts",
        )))
        self.assertTrue(requires_macos(changed(
            "Frontend/tests/old.test.ts", "Frontend/src/new.ts",
        )))
        self.assertTrue(requires_macos(changed(
            "Frontend/src/old.ts", "Frontend/tests/new.test.ts",
        )))

    def test_malformed_or_unusual_paths_fail_closed(self):
        for data in (
            b"", b"Frontend/tests/a.test.ts", b"\0",
            b"Frontend/tests/a.test.ts\0\0",
            b"Frontend/tests/../src/a.test.ts\0",
            b"Frontend/tests/a\n.test.ts\0",
            b"Frontend/tests/\xff.test.ts\0",
        ):
            with self.subTest(data=data):
                self.assertTrue(requires_macos(data))


if __name__ == "__main__":
    unittest.main()
