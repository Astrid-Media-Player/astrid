#!/bin/bash
# Exercise the same entry point on a disposable source tree.
set -euo pipefail
cd "$(dirname "$0")/.."
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
mkdir -p "$scratch"/{Scripts/lib,Astrid,AstridTests}
cp Scripts/lib/swift-tool.sh "$scratch/Scripts/lib/"
cp Scripts/swiftformat.sh "$scratch/Scripts/"
cp .swiftformat "$scratch/"
cd "$scratch"
tool=Scripts/swiftformat.sh
"$tool" --version
file="Astrid/Example file.swift"
echo 'let  example = 1' > "$file"
cp "$file" AstridTests/Example.generated.swift
status=0
"$tool" --lint >log 2>&1 || status=$?
if [[ $status != 1 ]]; then
    cat log >&2
    exit 1
fi
grep -Fq 'Example file.swift' log
grep -Fq 'Scripts/swiftformat.sh format' log
cmp "$file" AstridTests/Example.generated.swift
"$tool" format "$file"
echo 'let example = 1' | cmp - "$file"
"$tool" format
echo 'let  example = 1' | cmp - AstridTests/Example.generated.swift
"$tool" --lint

# A mismatched installation must trigger bootstrap, even in an offline shell.
mkdir bin
printf '%s\n' '#!/bin/bash' 'echo 0.0.0' > bin/swiftformat
printf '%s\n' '#!/bin/bash' 'echo offline >&2' 'exit 7' > bin/curl
chmod +x bin/*
export PATH="$scratch/bin:$PATH"
export XDG_CACHE_HOME="$scratch/cache"
if "$tool" --version >log 2>&1; then
    echo "Unexpected success with wrong version and no network" >&2
    exit 1
fi
grep -q offline log
grep -q 'GitHub release access' log
