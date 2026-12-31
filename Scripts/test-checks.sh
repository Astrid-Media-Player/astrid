#!/bin/bash
# Exercise partially staged files and failure propagation away from the real index.
set -euo pipefail
cd "$(dirname "$0")/.."
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
mkdir -p "$scratch"/{Astrid,Frontend/src,Scripts/lib}
cp Scripts/{check,check-frontend,check-persistence,check-staged,swiftformat,swiftlint}.sh "$scratch/Scripts/"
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
for tool in bin/xcodebuild Scripts/swiftformat.sh Scripts/{test,check-dev-scripts,check-ci,check-swiftformat,test-checks,check-staged}.sh; do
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

# Updating the bundle runs the same frontend checks and publishes one build.
export NPM_LOG="$scratch/npm-calls"
cat > bin/npm <<'EOF'
#!/bin/bash
set -eu
printf '%s\n' "$*" >> "$NPM_LOG"
case "$*" in
    test) exit "${TEST_STATUS:-0}" ;;
    'run build -- --outDir '*)
        mkdir -p "$5"
        echo generated > "$5/index.html"
        exit "${BUILD_STATUS:-0}"
        ;;
esac
EOF
mkdir Frontend/dist
echo old > Frontend/dist/index.html
echo obsolete > Frontend/dist/obsolete.js
expect_failure 'Frontend/dist is stale' Scripts/check-frontend.sh --build
[[ $(cat Frontend/dist/index.html) == old ]]
for failure in TEST_STATUS=7 BUILD_STATUS=8; do
    status=0
    BASE=HEAD env "$failure" Scripts/check-frontend.sh --update-dist > log 2>&1 || status=$?
    [[ $status == "${failure#*=}" && $(cat Frontend/dist/index.html) == old ]]
done
echo heroicons > Frontend/src/forbidden.ts
expect_failure 'Use Phosphor icons' env BASE=HEAD Scripts/check-frontend.sh --update-dist
[[ $(cat Frontend/dist/index.html) == old ]]
rm Frontend/src/forbidden.ts

cat > bin/mv <<'EOF'
#!/bin/bash
if [[ $2 == . && $1 != */previous/dist ]]; then
    if [[ ${COMPETING_UPDATE:-0} == 1 ]]; then
        mkdir dist
        echo competing > dist/index.html
    fi
    exit 9
fi
exec /bin/mv "$@"
EOF
chmod +x bin/mv
status=0
BASE=HEAD Scripts/check-frontend.sh --update-dist > log 2>&1 || status=$?
[[ $status == 9 && $(cat Frontend/dist/index.html) == old && -f Frontend/dist/obsolete.js ]]

# Simulate another update installing its bundle before the first move fails.
status=0
BASE=HEAD COMPETING_UPDATE=1 Scripts/check-frontend.sh --update-dist > log 2>&1 || status=$?
[[ $status == 9 && $(cat Frontend/dist/index.html) == competing ]]
backup=$(sed -n 's/^Previous bundle saved at //p' log)
[[ -n $backup && $(cat "$backup/index.html") == old && -f $backup/obsolete.js ]]
mv Frontend/dist "$scratch/competing-dist"
mv "$backup" Frontend/dist
rm bin/mv

: > "$NPM_LOG"
BASE=HEAD Scripts/check-frontend.sh --update-dist
[[ $(grep -c '^run build ' "$NPM_LOG") == 1 ]]
grep -Fxq 'run lint' "$NPM_LOG"
grep -Fxq 'test' "$NPM_LOG"
[[ $(cat Frontend/dist/index.html) == generated && ! -e Frontend/dist/obsolete.js ]]
Scripts/check-frontend.sh --build

# Verify the persistence batch keeps every selector and reports runner failure.
export PERSISTENCE_CALLS="$scratch/persistence-calls"
cat > Scripts/test.sh <<'EOF'
#!/bin/bash
{ echo run; printf '%s\n' "$@"; } >> "$PERSISTENCE_CALLS"
exit "${PERSISTENCE_STATUS:-0}"
EOF
cat > expected-persistence-calls <<'EOF'
run
PersistenceStartupTests
PersistenceMigrationTests
SchemaMigrationGuardTests
PersistenceBackupTests
PersistencePreflightTests
PersistenceRuntimeFailureTests
PersistenceRecoveryTests
PersistenceStorageExhaustionTests
PersistenceProcessTerminationTests
PersistenceIsolationTests
DownloadLibraryConsistencyTests
EOF
Scripts/check-persistence.sh --tests
diff -u expected-persistence-calls "$PERSISTENCE_CALLS"
: > "$PERSISTENCE_CALLS"
status=0
PERSISTENCE_STATUS=65 Scripts/check-persistence.sh --tests --app missing.app > log 2>&1 || status=$?
[[ $status == 1 ]]
grep -Fq 'production ModelContainer/ModelConfiguration/ModelContext creation is centralised' log
grep -Fq 'FAIL  persistence regression test suites' log
grep -Fq 'FAIL  packaged app not found' log
grep -Fq 'Persistence checks failed: 2' log
diff -u expected-persistence-calls "$PERSISTENCE_CALLS"

printf '%s\n' '#!/bin/bash' 'echo 0.0.0' > bin/swiftlint
printf '%s\n' '#!/bin/bash' 'exit 7' > bin/curl
chmod +x bin/*
export XDG_CACHE_HOME="$scratch/cache"
expect_failure 'swiftlint 0.65.1' Scripts/swiftlint.sh --version
echo 'Development check regression tests passed.'
