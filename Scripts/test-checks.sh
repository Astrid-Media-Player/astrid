#!/bin/bash
# Exercise partially staged files and failure propagation away from the real index.
set -euo pipefail
cd "$(dirname "$0")/.."
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
mkdir -p "$scratch"/{Astrid,Frontend/src,Scripts/lib}
cp Scripts/{check,check-frontend,check-staged,swiftformat,swiftlint}.sh "$scratch/Scripts/"
cp Scripts/lib/swift-tool.sh "$scratch/Scripts/lib/"
cp .swiftformat "$scratch/"
cp Frontend/biome.json "$scratch/Frontend/"
ln -s "$PWD/Frontend/node_modules" "$scratch/Frontend/node_modules"
cd "$scratch"
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
git init -q
git add .swiftformat Frontend/biome.json
expect_failure() {
    local pattern=$1
    shift
    if "$@" > log 2>&1 || ! grep -Fq "$pattern" log; then
        cat log >&2
        echo "Expected failure containing $pattern" >&2
        exit 1
    fi
}
swift='Astrid/An example.swift'
ts='Frontend/src/an example.ts'
echo 'let  value = 1' > "$swift"
git add "$swift"
echo 'let value = 1' > "$swift"
expect_failure 'An example.swift' Scripts/check-staged.sh
git add "$swift"
echo 'const  value=1;' > "$ts"
git add "$ts"
echo 'const value = 1;' > "$ts"
expect_failure 'an example.ts' Scripts/check-staged.sh
git add "$ts"
echo 'let  value = 2' > "$swift"
echo 'const  value=2;' > "$ts"
before=$(git write-tree)
Scripts/check-staged.sh
[[ $(git write-tree) == "$before" ]]
grep -q 'value = 2' "$swift"
grep -q 'value=2' "$ts"
echo 'bad ' > example.txt
git add example.txt
expect_failure 'trailing whitespace' Scripts/check-staged.sh

# Exercise the real dispatchers with cheap stand-ins for each expensive step.
mkdir bin
export PATH="$scratch/bin:$PATH"
export AUDIT_LOG="$scratch/audits"
printf '%s\n' '#!/bin/bash' 'echo audit >> "$AUDIT_LOG"' > bin/node
printf '%s\n' '#!/bin/bash' 'if [[ $1 == test ]]; then exit 7; fi' > bin/npm
for tool in bin/xcodebuild Scripts/swiftformat.sh Scripts/{test,check-dev-scripts,check-ci,check-swiftformat,test-checks,check-staged,check-persistence}.sh; do
    printf '%s\n' '#!/bin/bash' 'exit 0' > "$tool"
done
chmod +x bin/* Scripts/*.sh
printf '%s\n' '#!/bin/bash' 'echo 0.65.1' > bin/swiftlint
printf '%s\n' '#!/bin/bash' 'echo Darwin' > bin/uname
chmod +x bin/swiftlint bin/uname
for mode in --swift --frontend --all; do
    : > "$AUDIT_LOG"
    status=0
    BASE=HEAD Scripts/check.sh "$mode" > log || status=$?
    [[ $(cat "$AUDIT_LOG") == audit ]]
    if [[ $mode == --swift ]]; then
        [[ $status == 0 ]]
    else
        [[ $status == 7 ]]
        grep -q 'FAIL Frontend' log
    fi
done
printf '%s\n' '#!/bin/bash' 'echo 0.0.0' > bin/swiftlint
printf '%s\n' '#!/bin/bash' 'exit 7' > bin/curl
chmod +x bin/*
export XDG_CACHE_HOME="$scratch/cache"
expect_failure 'swiftlint 0.65.1' Scripts/swiftlint.sh --version
echo 'Development check regression tests passed.'
