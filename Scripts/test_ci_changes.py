#!/usr/bin/env python3
"""Regression tests for the macOS CI changed-file allowlist."""

import pathlib
import sys
import unittest

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent / "lib"))
from ci_changes import requires_frontend, requires_macos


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
            "Scripts/ensure-frontend.sh", "t3.json",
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

    def test_backend_changes_skip_only_frontend(self):
        paths = changed("Astrid/Networking/Silo.swift", "Astrid/Persistence/Store.swift",
                        "Astrid/Diagnostics/Log.swift", "AstridTests/PersistenceBackupTests.swift",
                        "AstridTests/SiloClientTransportTests.swift",
                        "docs/TESTING.md")
        self.assertFalse(requires_frontend(paths))
        self.assertTrue(requires_macos(paths))
        self.assertFalse(requires_frontend(changed("README.md")))

    def test_shared_mixed_and_unknown_inputs_keep_frontend(self):
        for path in (
            "Frontend/src/App.tsx", "Frontend/tests/a.test.ts", "Astrid/Web/Messages.swift",
            "AstridTests/Web/BridgeTests.swift", "AstridTests/Fixtures/example.json",
            "AstridTests/CollectionsBridgeTests.swift", "AstridTests/CollectionsControllerTests.swift",
            "AstridTests/PersistenceIsolationTests.swift", "AstridTests/NewNativeTests.swift",
            "Astrid/Assets.xcassets/AccentColor.colorset/Contents.json",
            "Scripts/check.sh", "Astrid/NewArea/File.swift", ".github/workflows/ci.yml",
        ):
            with self.subTest(path=path):
                self.assertTrue(requires_frontend(changed("Astrid/Networking/Client.swift", path)))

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
                self.assertTrue(requires_frontend(data))


if __name__ == "__main__":
    unittest.main()
