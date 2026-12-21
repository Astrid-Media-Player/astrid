#!/bin/bash
# Check index contents even for partially staged files. Never stash or stage edits.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -n $(git ls-files -u) ]]; then echo 'Resolve index conflicts first.' >&2; exit 1; fi
git diff --cached --check
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
git diff --cached --name-only --diff-filter=ACMR -z > "$scratch/paths"
swift=()
frontend=()
while IFS= read -r -d '' path; do
    case "$path" in
        Astrid/*.swift|AstridTests/*.swift) swift+=("$path") ;;
        Frontend/src/*|Frontend/tests/*|Frontend/vite.config.ts) frontend+=("./${path#Frontend/}") ;;
        *) continue ;;
    esac
    git checkout-index --prefix="$scratch/" -- "$path"
    if [[ -L "$scratch/$path" ]]; then echo "Cannot validate staged symlink: $path" >&2; exit 2; fi
done < "$scratch/paths"
if (( ${#swift[@]} )); then
    git checkout-index --prefix="$scratch/" -- .swiftformat
    mkdir -p "$scratch/Scripts/lib"
    cp Scripts/swiftformat.sh "$scratch/Scripts/"
    cp Scripts/lib/swift-tool.sh "$scratch/Scripts/lib/"
    "$scratch/Scripts/swiftformat.sh" --lint "${swift[@]}"
fi
if (( ${#frontend[@]} )); then
    git checkout-index --prefix="$scratch/" -- Frontend/biome.json
    biome="$PWD/Frontend/node_modules/.bin/biome"
    [[ -x "$biome" ]] || { echo 'Run (cd Frontend && npm ci) first.' >&2; exit 2; }
    (cd "$scratch/Frontend" && "$biome" format --no-errors-on-unmatched "${frontend[@]}")
fi
echo 'Staged whitespace and applicable formatting checks passed.'
