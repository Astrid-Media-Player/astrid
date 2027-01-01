#!/bin/bash
set -euo pipefail
cd -P "$(dirname "$0")/.."
tool=swiftlint
version=0.65.1
repository=realm/SwiftLint
platform="$(uname -s)-$(uname -m)"
asset=""
if [[ "$platform" == Darwin-* ]]; then
    asset=portable_swiftlint
    digest=c1e429b0599cf1b516f369a2d9ec04eaf0e436f3c12b637df8851fa52ff694d0
fi
# shellcheck source=lib/swift-tool.sh
source Scripts/lib/swift-tool.sh
case "$*" in
    --version|'lint --strict') ;;
    *) fail "usage: Scripts/swiftlint.sh --version | lint --strict" ;;
esac
resolve_tool
if [[ $1 == --version ]]; then
    echo "$version"
else
    "$binary" lint --strict --quiet
    echo "SwiftLint passed."
fi
