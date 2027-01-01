#!/bin/bash
# Run independent checks to completion, preserving the first failure.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
if (( $# > 1 )); then echo 'Choose one check mode.' >&2; exit 2; fi
mode=${1:---all}
case "$mode" in
    --swift|--frontend|--all) ;;
    *) echo 'usage: Scripts/check.sh [--swift|--frontend|--all]' >&2; exit 2 ;;
esac
result=0
summary=()
run_check() {
    local name=$1 status
    shift
    echo "==> $name"
    if "$@"; then
        summary+=("PASS $name")
    else
        status=$?
        summary+=("FAIL $name (exit $status)")
        if [[ $result == 0 ]]; then result=$status; fi
    fi
}
if [[ $mode != --frontend ]]; then
    run_check SwiftFormat Scripts/swiftformat.sh --lint
    run_check SwiftLint Scripts/swiftlint.sh lint --strict
    if [[ $mode == --swift ]]; then
        run_check 'Native interface text' node Scripts/lib/audit-raw-strings.mjs --native
    else
        run_check 'Interface text' node Scripts/lib/audit-raw-strings.mjs
    fi
    run_check 'Persistence source audit' Scripts/check-persistence.sh --source
    if [[ $(uname -s) == Darwin ]] && xcodebuild -version >/dev/null 2>&1; then
        run_check 'Native tests' Scripts/test.sh
        if [[ $mode == --all ]]; then run_check 'Development scripts' Scripts/check-dev-scripts.sh; fi
    else
        summary+=("UNAVAILABLE macOS checks require Xcode 27 or later")
        if [[ $result == 0 ]]; then result=2; fi
    fi
fi
if [[ $mode == --frontend ]]; then run_check Frontend Scripts/check-frontend.sh; fi
if [[ $mode == --all ]]; then
    # The interface text result is already recorded above, before native builds.
    run_check Frontend Scripts/check-frontend.sh --after-audit
    run_check 'Workflow and shell lint' Scripts/check-ci.sh
    run_check 'Formatter regression tests' Scripts/check-swiftformat.sh
    run_check 'Development check regression tests' Scripts/test-checks.sh
    run_check 'Staged changes' Scripts/check-staged.sh
fi
printf '\n%s\n' 'Check results'
printf '%s\n' "${summary[@]}"
exit "$result"
