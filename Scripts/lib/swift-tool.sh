# shellcheck shell=bash
# Sourced by the Swift tool wrappers. Keep the private extraction directory
# alive until the caller has finished using the verified executable.
fail() {
    echo "$tool $version: $*" >&2
    exit 2
}

resolve_tool() {
    binary=$(type -P "$tool" || true)
    if [[ -n "$binary" ]] && actual=$("$binary" --version 2>/dev/null) && [[ "$actual" == "$version" ]]; then
        return
    fi
    [[ -n "$asset" ]] || fail "no release binary for $platform. Put $tool $version on PATH."
    cache=${XDG_CACHE_HOME:-${HOME:?Set HOME or XDG_CACHE_HOME}/.cache}/astrid/$tool/$version
    archive="$cache/$asset.zip"
    mkdir -p "$cache" || fail "set XDG_CACHE_HOME to a writable directory"
    work=$(mktemp -d "$cache/run.XXXXXXXX") || fail "cannot write to $cache. Set XDG_CACHE_HOME."
    trap 'rm -rf "$work"' EXIT
    command -v unzip >/dev/null || fail "install unzip or put $tool $version on PATH"
    if command -v sha256sum >/dev/null; then
        hash=(sha256sum)
    elif command -v shasum >/dev/null; then
        hash=(shasum -a 256)
    else
        fail "install sha256sum or shasum to verify the archive"
    fi

    if [[ ! -f "$archive" ]]; then
        url="https://github.com/$repository/releases/download/$version/$asset.zip"
        echo "Fetching $url" >&2
        curl -q -fsSL --proto '=https' --connect-timeout 15 --max-time 180 --retry 2 "$url" -o "$work/download" ||
            fail "check curl and GitHub release access, cache $archive offline, or put $tool $version on PATH"
        source_zip="$work/download"
    else
        source_zip="$archive"
    fi
    checksum=$("${hash[@]}" < "$source_zip")
    [[ ${checksum%% *} == "$digest" ]] || fail "SHA-256 mismatch for $asset.zip. Remove any cached $archive and retry."
    if [[ "$source_zip" != "$archive" ]]; then
        mv "$source_zip" "$archive"
    fi
    entry=${entry:-$tool}
    binary="$work/$entry"
    unzip -q "$archive" "$entry" -d "$work" || fail "cannot extract $archive. Check unzip and free space."
    chmod +x "$binary"
    actual=$("$binary" --version) || fail "cannot run $platform binary. Check runtime compatibility and execution permissions on $cache or set XDG_CACHE_HOME."
    [[ "$actual" == "$version" ]] || fail "unexpected version $actual in $archive"
}
