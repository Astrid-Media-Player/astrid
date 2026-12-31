"""Conservatively decide whether a pull request needs the macOS CI job.

Input is the NUL-delimited output of `git diff --name-only --no-renames -z`.
Only files known not to affect the native build may bypass the job. Unknown
paths and malformed input always require it.
"""

import re
import sys


# These paths are not consumed by the macOS job. Keep this list in sync with
# the job's build inputs; additions should be narrow and covered by tests.
UNUSED = re.compile(
    r"(?:[^/]+\.md"
    r"|(?:docs|images|\.agents|\.claude)/.+"
    r"|\.github/(?:ISSUE_TEMPLATE/.+|pull_request_template\.md|actionlint\.yaml|workflows/release\.yml)"
    r"|\.swiftformat|t3\.json|Frontend/README\.md"
    r"|Scripts/(?:release|test_release)\.py"
    r"|Scripts/(?:build-app|check|check-ci|check-dev-scripts|check-frontend|check-staged|check-swiftformat)\.sh"
    r"|Scripts/(?:doctor|run|silo-server|start-dev|swiftformat|test-checks|watch-swift)\.sh"
    r"|Scripts/(?:check-aether\.mjs|lib/(?:audit-raw-strings\.mjs|dev-lib\.sh|dev-setsid\.c)))"
)

# Vitest sources are neither compiled by Xcode nor packaged in the app.
# The Linux job still runs the full frontend suite, typecheck, build and
# committed-dist comparison. Helpers, fixtures and config are deliberately
# excluded: only explicitly named test files qualify.
FRONTEND_TEST = re.compile(r"Frontend/tests/(?:[A-Za-z0-9_-]+/)*[A-Za-z0-9_.-]+\.test\.tsx?")
SAFE_PATH = re.compile(r"[A-Za-z0-9_./-]+")


def requires_macos(data: bytes) -> bool:
    if not data or not data.endswith(b"\0"):
        return True
    try:
        paths = [path.decode("utf-8") for path in data[:-1].split(b"\0")]
    except UnicodeDecodeError:
        return True

    for path in paths:
        # Fail closed on ambiguous names, empty entries or path traversal.
        if not SAFE_PATH.fullmatch(path) or any(
            part in ("", ".", "..") for part in path.split("/")
        ):
            return True
        if not (UNUSED.fullmatch(path) or FRONTEND_TEST.fullmatch(path)):
            return True
    return False


if __name__ == "__main__":
    print("true" if requires_macos(sys.stdin.buffer.read()) else "false")
