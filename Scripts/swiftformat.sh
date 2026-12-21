#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

version=0.64.8
tool=swiftformat
repository=nicklockwood/SwiftFormat
# shellcheck source=lib/swift-tool.sh
source Scripts/lib/swift-tool.sh

mode=${1:-}
case "$mode" in
    --version|--lint|format) shift ;;
    *) fail "usage: Scripts/swiftformat.sh --version | --lint [paths...] | format [paths...]" ;;
esac
for path in "$@"; do
    case "$path" in
        Astrid|Astrid/*|AstridTests|AstridTests/*) ;;
        *) fail "use repository-relative paths under Astrid or AstridTests: $path" ;;
    esac
    [[ "/$path/" != */../* && -e "$path" ]] || fail "invalid source path: $path"
done
if [[ $# == 0 ]]; then
    set -- Astrid AstridTests
fi

platform="$(uname -s)-$(uname -m)"
case "$platform" in
    Darwin-arm64|Darwin-x86_64)
        asset=swiftformat
        entry=swiftformat
        digest=0e72c4bbd35c795723fcb1d9baf672eecac1a9569fed1bd8afc2f79f0c0ce67b ;;
    Linux-x86_64)
        asset=swiftformat_linux
        entry=swiftformat_linux
        digest=948ceac1e546861725c884027d67af936ceeea0e28ef52d269893e625559ce32 ;;
    Linux-aarch64|Linux-arm64)
        asset=swiftformat_linux_aarch64
        entry=swiftformat_linux_aarch64
        digest=ea69b64331f3ea01a508198fee2eb62c1888ac2af1e20e07a3b85458428db996 ;;
    *) asset="" ;;
esac

resolve_tool

if [[ "$mode" == --version ]]; then
    echo "$version"
    exit 0
fi
args=(--config .swiftformat --cache ignore)
if [[ "$mode" == --lint ]]; then
    args+=(--lint)
    if [[ ${GITHUB_ACTIONS:-} == true ]]; then
        args+=(--reporter github-actions-log)
    fi
fi
"$binary" "$@" "${args[@]}" </dev/null || {
    status=$?
    if [[ "$mode" == --lint && $status == 1 ]]; then
        echo "Run Scripts/swiftformat.sh format and review the diff." >&2
    fi
    exit "$status"
}
