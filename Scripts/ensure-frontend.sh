#!/bin/bash
# T3 actions that need npm packages share this lazy setup. CI always uses npm ci.
set -euo pipefail
cd "$(dirname "$0")/../Frontend"
for tool in biome tsc vite vitest; do
    if [[ ! -x node_modules/.bin/$tool ]]; then
        exec npm ci
    fi
done
if [[ ! -f node_modules/.package-lock.json || package-lock.json -nt node_modules/.package-lock.json ]]; then
    exec npm ci
fi
