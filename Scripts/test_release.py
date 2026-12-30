"""Exercise publication without a network connection or signing key."""

import hashlib
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import release


class PublicationTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.paths = [Path(folder.name, name) for name in ("Astrid-1.2.3.dmg", "appcast.xml")]
        self.draft = dict(id=42, tag_name="v1.2.3", draft=True, prerelease=False, body="Notes")
        self.assets = []
        for path in self.paths:
            data = path.name.encode()
            path.write_bytes(data)
            self.assets.append(dict(name=path.name, state="uploaded",
                                    digest="sha256:" + hashlib.sha256(data).hexdigest()))

    def run_publish(self, current, remote="commit"):
        self.calls = []

        def github(*args):
            self.calls.append(args)
            if args[:2] == ("release", "upload"):
                return ""
            if "--jq" in args:
                return remote
            if "PATCH" in args:
                return json.dumps(dict(current, draft=False))
            return json.dumps(current)

        with patch.object(release, "gh", github), patch.object(
                release.subprocess, "check_output", return_value="commit"):
            release.publish("owner/repo", "v1.2.3", self.draft, self.paths)

    def test_publishes_original_draft_after_upload_and_verification(self):
        self.run_publish(dict(self.draft, assets=self.assets))
        self.assertEqual(self.calls[1][:3], ("release", "upload", "v1.2.3"))
        self.assertEqual(self.calls[2], ("api", "repos/owner/repo/releases/42"))
        self.assertEqual(self.calls[-1], ("api", "repos/owner/repo/releases/42",
                                          "--method", "PATCH", "-F", "draft=false"))

    def test_rejects_changed_or_ineligible_draft_before_upload(self):
        for change in (dict(draft=False), dict(immutable=True), dict(prerelease=True),
                       dict(tag_name="v1.2.4"), dict(body="Edited")):
            with self.subTest(change=change):
                with self.assertRaises(SystemExit):
                    self.run_publish(dict(self.draft, **change))
                self.assertEqual(len(self.calls), 1)

    def test_missing_incomplete_or_corrupt_upload_stays_private(self):
        for assets in (self.assets[:1], self.assets[1:],
                       [self.assets[0], dict(self.assets[1], state="starter")],
                       [dict(self.assets[0], digest="wrong"), self.assets[1]]):
            with self.subTest(assets=assets):
                with self.assertRaisesRegex(SystemExit, "release asset"):
                    self.run_publish(dict(self.draft, assets=assets))
                self.assertFalse(any("PATCH" in call for call in self.calls))

    def test_moved_tag_stays_private(self):
        with self.assertRaisesRegex(SystemExit, "tag"):
            self.run_publish(dict(self.draft, assets=self.assets), remote="other")
        self.assertFalse(any("PATCH" in call for call in self.calls))


if __name__ == "__main__":
    unittest.main()
