"""Publish a stable GitHub draft only after verifying its signed assets."""

import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys


def gh(*args):
    return subprocess.check_output(["gh", *args], text=True).strip()


def check_draft(release, tag):
    if (release["tag_name"] != tag or not release["draft"]
            or release["prerelease"] or release.get("immutable")):
        raise SystemExit(f"Expected an unpublished stable draft for {tag}.")


def verify_assets(release, paths):
    assets = {asset["name"]: asset for asset in release["assets"]}
    for path in paths:
        asset = assets.get(path.name, {})
        digest = hashlib.sha256()
        with path.open("rb") as source:
            for block in iter(lambda: source.read(1024 * 1024), b""):
                digest.update(block)
        if asset.get("state") != "uploaded" or asset.get("digest") != "sha256:" + digest.hexdigest():
            raise SystemExit(f"Missing or mismatched release asset: {path.name}")


def publish(repo, tag, draft, paths):
    endpoint = f"repos/{repo}/releases/{draft['id']}"

    def check_current():
        current = json.loads(gh("api", endpoint))
        check_draft(current, tag)
        if current["body"] != draft["body"]:
            raise SystemExit("Release notes changed during the build.")
        return current

    check_current()
    gh("release", "upload", tag, *map(str, paths), "--repo", repo, "--clobber")
    verify_assets(check_current(), paths)
    remote = gh("api", f"repos/{repo}/commits/refs/tags/{tag}", "--jq", ".sha")
    if remote != subprocess.check_output(["git", "rev-parse", "HEAD"], text=True).strip():
        raise SystemExit("The tag no longer matches the build.")
    result = json.loads(gh("api", endpoint, "--method", "PATCH", "-F", "draft=false"))
    if result["draft"] or result["prerelease"] or result["tag_name"] != tag:
        raise SystemExit("GitHub did not publish the expected stable release.")


if __name__ == "__main__":
    repo = os.environ["GITHUB_REPOSITORY"]
    tag = os.environ["TAG"]
    snapshot = Path("build/release.json")
    if sys.argv[1:] == ["prepare"]:
        # The REST lookup by tag only returns published releases. gh also finds drafts.
        url = gh("release", "view", tag, "--repo", repo, "--json", "apiUrl", "--jq", ".apiUrl")
        draft = json.loads(gh("api", url))
        check_draft(draft, tag)
        snapshot.write_text(json.dumps(draft), encoding="utf-8")
    elif sys.argv[1:] == ["publish"]:
        publish(repo, tag, json.loads(snapshot.read_text(encoding="utf-8")),
                [Path(f"build/Astrid-{tag[1:]}.dmg"), Path("build/updates/appcast.xml")])
    else:
        raise SystemExit("Expected prepare or publish.")
