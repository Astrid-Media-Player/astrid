#!/bin/bash
#
# silo-server.sh — run a disposable local Silo server for live-testing Astrid.
#
#   Scripts/silo-server.sh start     build if needed, start and wait until ready
#   Scripts/silo-server.sh stop      stop the server, Postgres and Redis
#   Scripts/silo-server.sh status    print the URL, accounts and log location
#   Scripts/silo-server.sh reset     stop and delete the accounts and database
#   Scripts/silo-server.sh api [--as viewer] METHOD PATH [JSON]
#                                    call /api/v2 with an account's first profile
#
#   Scripts/silo-server.sh api GET /libraries
#   Scripts/silo-server.sh api POST /scan '{"library_id":"1"}'
#
# The first start compiles Silo, which takes several minutes. Later starts take
# seconds and keep their data. status exits 3 when the server is not running.
#
# Every checkout shares one server. Each Silo revision has its own binary and
# data, and the media folder is shared. Silo listens on all network interfaces,
# so the accounts use a random password. Stop the server when you finish.
#
# Environment:
#   ASTRID_SILO_PORT      Silo port (default 18090). The next two ports are used
#                         for Postgres and Redis, on loopback only.
#   ASTRID_SILO_REVISION  full Silo commit to run instead of the pinned one
#   ASTRID_SILO_HOME      state directory (default ~/.cache/astrid/silo)

set -euo pipefail

SCRIPT="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=lib/dev-lib.sh
source "$ROOT/Scripts/lib/dev-lib.sh"

# The Silo Server commit under test. Bump it to test against newer behaviour.
PINNED_REVISION=2e56f6df4f84dc3ae25ef10fd17612e4acc4e96a
REPOSITORY=https://github.com/Silo-Server/silo-server.git
PACKAGES=(go postgresql@18 pgvector redis vips pkgconf ffmpeg)

REVISION="${ASTRID_SILO_REVISION:-$PINNED_REVISION}"
STATE="${ASTRID_SILO_HOME:-${XDG_CACHE_HOME:-$HOME/.cache}/astrid/silo}"
PORT="${ASTRID_SILO_PORT:-18090}"
MEDIA="$STATE/media"
INSTANCE="$STATE/$REVISION"
DATA="$INSTANCE/data"

log() { printf '[silo] %s\n' "$*" >&2; }
die() { printf '[silo] error: %s\n' "$*" >&2; exit 1; }
usage() { awk 'NR > 2 { if (!/^#/) exit; sub(/^# ?/, ""); print }' "$SCRIPT"; }

# --- instances ---------------------------------------------------------------

# Prints the pid of the Silo process belonging to instance $1. The command check
# rejects a stale pid that now belongs to something else.
silo_pid() {
    local pid
    pid="$(cat "$1/data/silo.pid" 2>/dev/null)" || return 1
    [[ -n $pid && "$(ps -p "$pid" -o command= 2>/dev/null)" == "$1/silo" ]] || return 1
    printf '%s\n' "$pid"
}

# Prints the instance that is running, whichever revision it is.
running_instance() {
    local dir
    for dir in "$STATE"/*/; do
        if silo_pid "${dir%/}" >/dev/null; then printf '%s\n' "${dir%/}"; return 0; fi
    done
    return 1
}

instance_url() { printf 'http://127.0.0.1:%s\n' "$(cat "$1/data/port")"; }

postgres_bin() { printf '%s/bin\n' "$(brew --prefix postgresql@18)"; }

# Silo goes first, while the databases it writes to are still up.
stop_instance() {
    local dir="$1" pid redis_pid
    if pid="$(silo_pid "$dir")"; then
        dev_stop_group "$pid" 200 || die "Silo (pid $pid) did not stop."
    fi
    rm -f "$dir/data/silo.pid"
    redis_pid="$(cat "$dir/data/redis.pid" 2>/dev/null || true)"
    if [[ -n $redis_pid && "$(ps -p "$redis_pid" -o command= 2>/dev/null)" == *redis-server* ]]; then
        dev_stop_tree "$redis_pid"
    fi
    rm -f "$dir/data/redis.pid"
    if [[ -f $dir/data/postgres/postmaster.pid ]]; then
        "$(postgres_bin)/pg_ctl" -D "$dir/data/postgres" status >/dev/null || return 0
        "$(postgres_bin)/pg_ctl" -D "$dir/data/postgres" -m fast -w stop >/dev/null \
            || die "Postgres did not stop. See $dir/data/postgres.log."
    fi
}

stop_all() {
    local dir
    for dir in "$STATE"/*/; do
        if [[ -d ${dir}data ]]; then stop_instance "${dir%/}"; fi
    done
}

# --- build -------------------------------------------------------------------

require_packages() {
    local package prefix missing=()
    command -v brew >/dev/null || die 'Homebrew is required. See https://brew.sh.'
    prefix="$(brew --prefix)"
    for package in "${PACKAGES[@]}"; do
        [[ -d $prefix/opt/$package ]] || missing+=("$package")
    done
    if (( ${#missing[@]} )); then die "missing packages. Run: brew install ${missing[*]}"; fi
}

# Homebrew's current libvips no longer has the debug function that bimg 1.1.9
# calls, so build against a copy of bimg that calls its replacement.
patch_bimg() {
    local work="$1" module
    module="$(cd "$work/source" && go mod download -json github.com/h2non/bimg | jq -r .Dir)"
    grep -q 'C\.im__print_all()' "$module/vips.go" || return 0
    cp -R "$module" "$work/bimg"
    chmod -R u+w "$work/bimg"
    sed -i '' 's/C\.im__print_all()/C.vips_object_print_all()/' "$work/bimg/vips.go"
    [[ -f $work/bimg/go.mod ]] || printf 'module github.com/h2non/bimg\n\ngo 1.21\n' > "$work/bimg/go.mod"
    (cd "$work/source" && go mod edit -replace "github.com/h2non/bimg=$work/bimg")
}

WORK=""
# shellcheck disable=SC2329 # Called by the EXIT trap in build.
remove_work() { [[ -z $WORK ]] || rm -rf "$WORK"; }

build() {
    local pkgconfig
    [[ -x $INSTANCE/silo ]] && return 0
    mkdir -p "$INSTANCE"
    WORK="$(mktemp -d "$INSTANCE/build.XXXXXX")"
    trap remove_work EXIT
    log "Fetching Silo ${REVISION:0:12}."
    # Silo's web client is most of the repository and embed-stub replaces it, so
    # leave it out of the download.
    git init -q "$WORK/source"
    git -C "$WORK/source" remote add origin "$REPOSITORY"
    git -C "$WORK/source" sparse-checkout set --no-cone '/*' '!/web/*' '/web/*.go'
    if ! git -C "$WORK/source" fetch -q --depth 1 --filter=blob:none origin "$REVISION" \
        || ! git -C "$WORK/source" -c advice.detachedHead=false checkout -q FETCH_HEAD; then
        die "could not fetch Silo revision $REVISION."
    fi
    patch_bimg "$WORK"
    # libvips depends on packages that Homebrew keeps off the default path.
    pkgconfig="$(printf '%s:' "$(brew --prefix)"/opt/*/lib/pkgconfig)"
    log "Building Silo. The first build takes several minutes (log: $INSTANCE/build.log)."
    if ! (cd "$WORK/source" && make embed-stub && PKG_CONFIG_PATH="$pkgconfig" nice go build -trimpath \
        -ldflags "-s -w -X github.com/Silo-Server/silo-server/internal/buildinfo.revisionOverride=$REVISION" \
        -o "$WORK/silo" ./cmd/silo) > "$INSTANCE/build.log" 2>&1; then
        tail -n 20 "$INSTANCE/build.log" >&2
        die "the Silo build failed. Full log: $INSTANCE/build.log"
    fi
    mv "$WORK/silo" "$INSTANCE/silo"
    remove_work
}

# --- media -------------------------------------------------------------------

# Two generated five-minute clips cover the common containers: H.264 and AAC in
# MP4, and HEVC with two audio and two subtitle tracks in Matroska. Real titles
# let Silo's metadata providers match them. The films are all shorts, because
# Silo will not match a five-minute file to a feature. Every audio track is
# silent, so playing a clip makes no noise but still exercises audio.
make_media() {
    local work name
    [[ -d $MEDIA ]] && return 0
    log 'Generating test clips.'
    work="$(mktemp -d "$STATE/media.XXXXXX")"
    printf '1\n00:00:01,000 --> 00:04:59,000\nEnglish subtitle\n' > "$work/en.srt"
    printf '1\n00:00:01,000 --> 00:04:59,000\nSous-titre français\n' > "$work/fr.srt"
    # Encode ten seconds and repeat it, which is far quicker than encoding it all.
    ffmpeg -nostdin -v error -f lavfi -i testsrc2=size=1280x720:rate=24 \
        -f lavfi -i anullsrc=sample_rate=44100:channel_layout=mono -t 10 -map 0 -map 1 -map 1 \
        -c:v libx264 -preset veryfast -crf 30 -pix_fmt yuv420p -g 48 -c:a aac "$work/h264.mkv"
    ffmpeg -nostdin -v error -i "$work/h264.mkv" -map 0 -c:v libx265 -preset ultrafast -crf 32 \
        -x265-params log-level=error -c:a copy "$work/hevc.mkv"
    ffmpeg -nostdin -v error -stream_loop 29 -i "$work/h264.mkv" -map 0:v -map 0:a:0 -c copy \
        -movflags +faststart "$work/clip.mp4"
    ffmpeg -nostdin -v error -stream_loop 29 -i "$work/hevc.mkv" -i "$work/en.srt" -i "$work/fr.srt" \
        -map 0 -map 1 -map 2 -c copy -metadata:s:a:0 language=eng -metadata:s:a:1 language=fra \
        -metadata:s:s:0 language=eng -metadata:s:s:1 language=fra "$work/clip.mkv"
    for name in 'Big Buck Bunny (2008)' 'Sintel (2010)' 'A Trip to the Moon (1902)' 'The Great Train Robbery (1903)'; do
        mkdir -p "$work/new/Movies/$name"
        cp -c "$work/clip.mp4" "$work/new/Movies/$name/$name.mp4"
    done
    for name in 'Tears of Steel (2012)' 'Elephants Dream (2006)'; do
        mkdir -p "$work/new/Movies/$name"
        cp -c "$work/clip.mkv" "$work/new/Movies/$name/$name.mkv"
    done
    for name in S01E01 S01E02 S01E03 S02E01; do
        mkdir -p "$work/new/Shows/Planet Earth (2006)/Season ${name:1:2}"
        cp -c "$work/clip.mp4" "$work/new/Shows/Planet Earth (2006)/Season ${name:1:2}/Planet Earth (2006) - $name.mp4"
    done
    mv "$work/new" "$MEDIA"
    rm -rf "$work"
}

# --- API ---------------------------------------------------------------------

# request URL METHOD PATH [JSON] [curl options...]. Prints the response body and
# fails on an HTTP error.
request() {
    local url="$1" method="$2" path="$3" body="${4:-}"
    shift 3; (( $# == 0 )) || shift
    if [[ -n $body ]]; then
        curl -sS --max-time 60 --fail-with-body -X "$method" -H 'Accept: application/json' \
            -H 'Content-Type: application/json' --data-binary @- "$@" "$url/api/v2$path" <<< "$body"
    else
        curl -sS --max-time 60 --fail-with-body -X "$method" -H 'Accept: application/json' "$@" "$url/api/v2$path"
    fi
}

# Prints "TOKEN PROFILE_ID" for user $2 of instance $1. Silo limits how often an
# account can sign in, so the session is kept until its token is about to expire.
session() {
    local dir="$1" user="$2" url file login token profile
    [[ $user =~ ^[A-Za-z0-9._-]+$ ]] || die "invalid account name: $user"
    file="$dir/data/session-$user"
    if [[ -f $file ]] && (( $(date +%s) < $(head -n 1 "$file") )); then
        tail -n 1 "$file"
        return
    fi
    url="$(instance_url "$dir")"
    login="$(request "$url" POST /auth/login "$(jq -n --arg user "$user" --arg password "$(cat "$dir/data/password")" \
        '{username: $user, password: $password}')")" || die "could not sign in as $user."
    token="$(jq -er .access_token <<< "$login")"
    profile="$(request "$url" GET /profiles '' -H "Authorization: Bearer $token" | jq -er '.items[0].id')" \
        || die "could not read the profiles of $user."
    # The data directory is private to this account.
    printf '%s\n%s %s\n' "$(( $(date +%s) + $(jq -er .expires_in <<< "$login") - 60 ))" "$token" "$profile" > "$file.$$"
    mv "$file.$$" "$file"
    tail -n 1 "$file"
}

# api_as INSTANCE USER METHOD PATH [JSON]
api_as() {
    local dir="$1" credentials
    credentials="$(session "$dir" "$2")" || exit 1
    request "$(instance_url "$dir")" "$3" "$4" "${5:-}" \
        -H "Authorization: Bearer ${credentials% *}" -H "X-Profile-Id: ${credentials#* }"
}

# --- start -------------------------------------------------------------------

start_services() {
    local bin password
    bin="$(postgres_bin)"
    password="$(cat "$DATA/password")"
    if [[ ! -d $DATA/postgres ]]; then
        "$bin/initdb" -D "$DATA/postgres" -U silo -A scram-sha-256 --pwfile="$DATA/password" \
            --encoding=UTF8 --locale=C > "$DATA/postgres.log" 2>&1 || die "initdb failed. See $DATA/postgres.log."
    fi
    "$bin/pg_ctl" -D "$DATA/postgres" -l "$DATA/postgres.log" -w start -o "-p $((PORT + 1)) \
        -c listen_addresses=127.0.0.1 -c unix_socket_directories='' \
        -c shared_preload_libraries=pg_stat_statements" >/dev/null || die "Postgres did not start. See $DATA/postgres.log."
    if [[ ! -f $DATA/seeded ]]; then
        PGPASSWORD="$password" "$bin/createdb" -h 127.0.0.1 -p "$((PORT + 1))" -U silo silo
    fi
    redis-server --port "$((PORT + 2))" --bind 127.0.0.1 --dir "$DATA" --save '' --appendonly no --daemonize yes \
        --pidfile "$DATA/redis.pid" --logfile "$DATA/redis.log" >/dev/null
}

# Runs Silo in its own session, so it outlives the terminal or agent that
# started it, and with a clean environment, so exported settings cannot leak in.
start_silo() {
    local setsid_bin url tries=0
    setsid_bin="$(dev_setsid_binary "$ROOT")"
    url="$(instance_url "$INSTANCE")"
    mkdir -p "$DATA/silo"
    (cd "$DATA/silo" && exec "$setsid_bin" --id "$DATA/silo.pid" /usr/bin/env -i \
        HOME="$HOME" PATH="$PATH" TMPDIR="${TMPDIR:-/tmp}" PORT="$PORT" \
        DATABASE_URL="postgres://silo:$(cat "$DATA/password")@127.0.0.1:$((PORT + 1))/silo?sslmode=disable" \
        REDIS_URL="redis://127.0.0.1:$((PORT + 2))" SECRET_KEY="$(cat "$DATA/secret")" \
        SILO_SERVER_NAME='Astrid test server' SILO_SHUTDOWN_DELAY=0 \
        SILO_ARTWORK_STORAGE=local SILO_ARTWORK_PATH="$DATA/silo/artwork" \
        SILO_TRANSCODE_DIR="$DATA/silo/transcode" SILO_PLUGIN_CACHE_DIR="$DATA/silo/plugins" \
        SILO_BACKUP_ENABLED=false SILO_BACKUP_BEFORE_UPGRADE=false SILO_SIGNUP_ENABLED=false \
        SILO_LAN_DISCOVERY=false SILO_JELLYFIN_ENABLED=false SILO_AUDIOBOOKSHELF_ENABLED=false \
        "$INSTANCE/silo") > "$INSTANCE/silo.log" 2>&1 < /dev/null &
    until request "$url" GET /system/setup >/dev/null 2>&1; do
        tries=$((tries + 1))
        if (( tries > 240 )) || { (( tries > 10 )) && ! silo_pid "$INSTANCE" >/dev/null; }; then
            tail -n 20 "$INSTANCE/silo.log" >&2
            stop_instance "$INSTANCE"
            die "Silo did not become ready. Full log: $INSTANCE/silo.log"
        fi
        sleep 0.5
    done
}

seed() {
    local password kind name url tries=0
    password="$(cat "$DATA/password")"
    url="$(instance_url "$INSTANCE")"
    log 'Creating accounts and libraries.'
    request "$url" POST /auth/setup "$(jq -n --arg password "$password" \
        '{username: "admin", email: "admin@example.com", password: $password, create_default_profile: true}')" >/dev/null
    api_as "$INSTANCE" admin POST /admin/users "$(jq -n --arg password "$password" \
        '{username: "viewer", email: "viewer@example.com", password: $password, role: "user", create_default_profile: true}')" >/dev/null
    # Silo downloads its default metadata plugins in the background on first
    # start. Libraries scanned before then have unmatched titles and no posters.
    log 'Waiting for the default metadata plugins.'
    until api_as "$INSTANCE" admin GET /admin/plugins/installations \
        | jq -e '[.items[].plugin_id] | contains(["silo.tmdb", "silo.tvdb", "silo.theintrodb"])' >/dev/null; do
        tries=$((tries + 1))
        if (( tries > 60 )); then
            log 'Warning: the plugins did not install, so titles will have no online metadata. Check the network, then run reset and start.'
            break
        fi
        sleep 2
    done
    tries=0
    for kind in movies:Movies series:Shows; do
        name="${kind#*:}"
        api_as "$INSTANCE" admin POST /libraries "$(jq -n --arg type "${kind%:*}" --arg name "$name" --arg path "$MEDIA/$name" \
            '{type: $type, name: $name, paths: [$path]}')" >/dev/null
    done
    until api_as "$INSTANCE" admin GET /libraries | jq -e 'all(.items[]; .last_scanned_at)' >/dev/null; do
        tries=$((tries + 1))
        (( tries <= 60 )) || die "the first library scan did not finish. See $INSTANCE/silo.log."
        sleep 1
    done
}

start() {
    local dir port owner
    if dir="$(running_instance)"; then
        [[ $dir == "$INSTANCE" ]] || die "Silo ${dir##*/} is already running, but this checkout uses $REVISION. Run '$0 stop' first if nobody else needs it."
        status
        return
    fi
    require_packages
    mkdir -p "$STATE"
    build
    # Clear anything a crash left behind, then a first start that never finished.
    stop_all
    for port in "$PORT" "$((PORT + 1))" "$((PORT + 2))"; do
        if dev_port_in_use "$port"; then
            owner="$(dev_port_owners "$port")"
            die "port $port is in use by ${owner:-another process}. Set ASTRID_SILO_PORT to another port."
        fi
    done
    make_media
    if [[ ! -f $DATA/seeded ]]; then
        rm -rf "$DATA"
        (umask 077 && mkdir "$DATA" && openssl rand -hex 16 > "$DATA/password" && openssl rand -hex 32 > "$DATA/secret")
    fi
    printf '%s\n' "$PORT" > "$DATA/port"
    log 'Starting Silo.'
    start_services
    start_silo
    if [[ ! -f $DATA/seeded ]]; then
        seed
        touch "$DATA/seeded"
    fi
    status
}

status() {
    local dir
    if ! dir="$(running_instance)"; then
        echo 'Silo is not running.'
        return 3
    fi
    cat <<STATUS
URL:       $(instance_url "$dir")
Accounts:  admin and viewer
Password:  $(cat "$dir/data/password")
Media:     $MEDIA
Log:       $dir/silo.log
Revision:  ${dir##*/}
STATUS
}

# --- commands ----------------------------------------------------------------

command="${1:-}"
(( $# == 0 )) || shift
case "$command" in
    start|stop|reset)
        [[ $# == 0 ]] || { usage >&2; exit 2; }
        [[ $REVISION =~ ^[0-9a-f]{40}$ ]] || die 'ASTRID_SILO_REVISION must be a full commit hash.'
        if [[ ! $PORT =~ ^[1-9][0-9]{3,4}$ ]] || (( PORT < 1024 || PORT > 65533 )); then die "invalid port: $PORT"; fi
        # Two checkouts must not build, start or stop the server at once.
        if [[ ${ASTRID_SILO_LOCKED:-} != "$STATE" ]]; then
            mkdir -p "$STATE"
            ASTRID_SILO_LOCKED="$STATE" exec lockf -k "$STATE/.lock" "$SCRIPT" "$command"
        fi
        ;;
esac
case "$command" in
    start) start ;;
    stop) stop_all; log 'Stopped.' ;;
    reset) stop_all; rm -rf "$DATA"; log 'Deleted the test data. The next start creates a new server.' ;;
    status) status ;;
    api)
        user='admin'
        if [[ ${1:-} == --as ]]; then user="${2:-}"; shift 2 || { usage >&2; exit 2; }; fi
        if (( $# < 2 || $# > 3 )); then usage >&2; exit 2; fi
        dir="$(running_instance)" || die "Silo is not running. Run '$0 start' first."
        api_as "$dir" "$user" "$@"
        ;;
    -h|--help|help) usage ;;
    *) usage >&2; exit 2 ;;
esac
