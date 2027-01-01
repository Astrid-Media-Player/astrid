#!/bin/bash
# Probe the full development environment and bootstrap the pinned Swift tools.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
errors=0
problem() { echo "ERROR: $*" >&2; errors=1; }
echo "$(uname -sm), Bash $BASH_VERSION"
for tool in git node npm actionlint shellcheck; do
    if location=$(type -P "$tool"); then
        echo "$tool: $location"
    else
        problem "$tool missing from PATH (see CONTRIBUTING.md)"
    fi
done
if command -v node >/dev/null; then
    if node_version=$(node -v); then
        echo "Node.js $node_version"
        if IFS= read -r expected_node_version < .nvmrc; then
            [[ $node_version == "v$expected_node_version" ]] || echo "Warning: CI uses Node.js $expected_node_version." >&2
        else
            problem 'Cannot read .nvmrc'
        fi
    else
        problem 'Cannot run Node.js'
    fi
fi
for tool in biome tsc vitest vite; do
    [[ -x Frontend/node_modules/.bin/$tool ]] || problem "$tool missing. Run (cd Frontend && npm ci)"
done
if [[ $(uname -s) == Darwin ]]; then
    if xcode=$(xcodebuild -version); then
        echo "$xcode"
        if [[ ! $xcode =~ ^Xcode[[:space:]]+([0-9]+) ]] || (( BASH_REMATCH[1] < 27 )); then
            problem 'Select Xcode 27 or later'
        fi
    else
        problem 'Check xcode-select -p and DEVELOPER_DIR'
    fi
else
    problem 'Native builds and tests require macOS with Xcode. Portable checks are listed in docs/TESTING.md.'
fi
for tool in swiftformat swiftlint; do
    echo "$tool on PATH: $(type -P "$tool" || echo absent)"
    if version=$("Scripts/$tool.sh" --version); then
        echo "$tool ready: $version"
    else
        problem "Scripts/$tool.sh --version failed. See CONTRIBUTING.md for offline setup."
    fi
done
[[ -w . && -w ${TMPDIR:-/tmp} ]] || problem 'Check checkout and temporary directory write permissions'
exit "$errors"
