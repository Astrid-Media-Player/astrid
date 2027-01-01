#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../Frontend"
if (( $# > 1 )); then echo 'Choose one frontend check mode.' >&2; exit 2; fi
case "${1:---all}" in
    --lint|--build|--all|--after-audit|--update-dist) mode=${1:---all} ;;
    *) echo 'usage: Scripts/check-frontend.sh [--lint|--build|--all|--update-dist]' >&2; exit 2 ;;
esac
if [[ ! -x node_modules/.bin/biome || ! -x node_modules/.bin/vite ]]; then
    echo 'Install dependencies first with (cd Frontend && npm ci)' >&2
    exit 2
fi
if [[ $mode != --build ]]; then
    npm run lint
    if [[ $mode != --after-audit ]]; then node ../Scripts/lib/audit-raw-strings.mjs --frontend ..; fi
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
    npm test
    if [[ $mode == --update-dist ]]; then
        # Keep both moves on the checkout's filesystem.
        mkdir -p build
        scratch=$(mktemp -d "$PWD/build/dist.XXXXXX")
    else
        scratch=$(mktemp -d)
    fi
    published=0
    cleanup_build() {
        # Restore the previous bundle if publishing failed between the moves.
        local previous="$scratch/previous/dist"
        if [[ $published == 0 ]] && [[ -e $previous || -L $previous ]]; then
            if [[ -e dist || -L dist ]] || ! mv "$previous" .; then
                echo "Previous bundle saved at $previous" >&2
                return
            fi
        fi
        rm -rf "$scratch"
    }
    trap cleanup_build EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM
    npm run build -- --outDir "$scratch/dist"
    if grep -rInE 'lucide|heroicons' src; then
        echo 'Use Phosphor icons in Frontend/src.' >&2
        exit 1
    else
        status=$?
        [[ $status == 1 ]] || exit "$status"
    fi
    if [[ $mode == --update-dist ]]; then
        [[ -f $scratch/dist/index.html ]] || { echo 'Build did not generate index.html.' >&2; exit 1; }
        if [[ -e dist || -L dist ]]; then
            mkdir "$scratch/previous"
            mv dist "$scratch/previous/"
        fi
        mv "$scratch/dist" .
        published=1
        echo 'Updated Frontend/dist. Review and stage the generated assets with the source.'
    elif diff -qr dist "$scratch/dist"; then
        :
    else
        status=$?
        if [[ $status == 1 || ! -d dist ]]; then
            echo 'Frontend/dist is stale or missing. Run Scripts/check-frontend.sh --update-dist and review the assets.' >&2
        fi
        exit "$status"
    fi
fi
