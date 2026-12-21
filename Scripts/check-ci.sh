#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
for tool in actionlint shellcheck; do
    command -v "$tool" >/dev/null || { echo "Install $tool first (see CONTRIBUTING.md)." >&2; exit 2; }
done
actionlint
for file in Scripts/*.sh Scripts/lib/*.sh; do bash -n "$file"; done
# Follow sourced libraries in the context of their callers.
shellcheck -x -P Scripts --severity=warning Scripts/*.sh
