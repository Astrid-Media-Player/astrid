"""Conservatively decide whether a pull request needs native or frontend CI.

Input is the NUL-delimited output of `git diff --name-only --no-renames -z`.
Unknown paths and malformed input always require both gates.
"""

import re
import sys


# These paths are not consumed by the macOS job. Keep this list in sync with
# the job's build inputs; additions should be narrow and covered by tests.
MACOS_UNUSED = re.compile(
    r"(?:[^/]+\.md"
    r"|(?:docs|images|\.agents|\.claude)/.+"
    r"|\.github/(?:ISSUE_TEMPLATE/.+|pull_request_template\.md|actionlint\.yaml|workflows/release\.yml)"
    r"|\.swiftformat|t3\.json|Frontend/README\.md"
    r"|Scripts/(?:release|test_release)\.py"
    r"|Scripts/(?:build-app|check|check-ci|check-dev-scripts|check-frontend|check-staged|check-swiftformat)\.sh"
    r"|Scripts/(?:doctor|ensure-frontend|run|silo-server|start-dev|swiftformat|test-checks|watch-swift)\.sh"
    r"|Frontend/tests/(?:[A-Za-z0-9_-]+/)*[A-Za-z0-9_.-]+\.test\.tsx?"
    r"|Scripts/(?:check-aether\.mjs|lib/(?:audit-raw-strings\.mjs|dev-lib\.sh|dev-setsid\.c)))"
)

SAFE_PATH = re.compile(r"[A-Za-z0-9_./-]+")


# Vite reads native assets and Vitest imports shared JSON fixtures. Only
# explicitly independent Swift sources and documentation can skip npm.
# Bridge tests can live anywhere in AstridTests, so allowlist by exact name.
NATIVE_ONLY = re.compile(
    r"(?:Astrid/(?:Networking|Persistence|Diagnostics)/.+\.swift"
    r"|AstridTests/(?:AstridDiagnosticsErrorHistoryTests|AstridDiagnosticsPrivacyTests"
    r"|PersistenceBackupTests|SiloClientTransportTests)\.swift"
    r"|[^/]+\.md|docs/.+\.md|Frontend/README\.md)"
)


def requires_gate(data: bytes, unused: re.Pattern) -> bool:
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
        if not unused.fullmatch(path):
            return True
    return False


def requires_macos(data: bytes) -> bool:
    return requires_gate(data, MACOS_UNUSED)


def requires_frontend(data: bytes) -> bool:
    return requires_gate(data, NATIVE_ONLY)


if __name__ == "__main__":
    data = sys.stdin.buffer.read()
    print(f"native={str(requires_macos(data)).lower()}")
    print(f"frontend={str(requires_frontend(data)).lower()}")
