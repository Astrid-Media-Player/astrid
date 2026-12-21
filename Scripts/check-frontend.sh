#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../Frontend"
if (( $# > 1 )); then echo 'Choose one frontend check mode.' >&2; exit 2; fi
case "${1:---all}" in
    --lint|--build|--all|--after-audit) mode=${1:---all} ;;
    *) echo 'usage: Scripts/check-frontend.sh [--lint|--build|--all]' >&2; exit 2 ;;
esac
if [[ ! -x node_modules/.bin/biome || ! -x node_modules/.bin/vite ]]; then
    echo 'Install dependencies first with (cd Frontend && npm ci)' >&2
    exit 2
fi
if [[ $mode != --build ]]; then
    npm run lint
    if [[ $mode != --after-audit ]]; then node ../Scripts/lib/audit-raw-strings.mjs ..; fi
    if [[ -n ${BASE:-} ]]; then
        npm run format:check -- --changed --since="$BASE"
    else
        # Include uncommitted and new files locally. Avoid checking unrelated legacy files.
        paths=$(mktemp)
        trap 'rm -f "$paths"' EXIT
        git diff --name-only -z --relative --diff-filter=ACMR HEAD -- . > "$paths"
        git ls-files --others --exclude-standard -z -- . >> "$paths"
        files=()
        while IFS= read -r -d '' path; do
            case "$path" in src/*|tests/*|vite.config.ts) files+=("./$path") ;; esac
        done < "$paths"
        if (( ${#files[@]} )); then npm run format:check -- "${files[@]}"; fi
        rm -f "$paths"
        trap - EXIT
    fi
fi
if [[ $mode != --lint ]]; then
    npm run typecheck
    npm test
    scratch=$(mktemp -d)
    trap 'rm -rf "$scratch"' EXIT
    npm run build -- --outDir "$scratch/dist"
    if ! diff -qr dist "$scratch/dist"; then
        echo 'Frontend/dist is stale. Run (cd Frontend && npm run build) and review the assets.' >&2
        exit 1
    fi
    if grep -rInE 'lucide|heroicons' src; then
        echo 'Use Phosphor icons in Frontend/src.' >&2
        exit 1
    else
        status=$?
        [[ $status == 1 ]] || exit "$status"
    fi
fi
