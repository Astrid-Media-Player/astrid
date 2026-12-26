# dev-lib.sh — shared helpers for Scripts/start-dev.sh, Scripts/watch-swift.sh,
# Scripts/build-app.sh, Scripts/run.sh and Scripts/check-dev-scripts.sh. Sourced,
# never executed.
#
# Bash 3.2 compatible: macOS ships bash 3.2 at /bin/bash, and `#!/usr/bin/env
# bash` may resolve to it or to a newer Homebrew bash. Only features present in
# 3.2 are used here.
#
# Process model
# -------------
# Every long-running job — the Vite dev server, the Swift watcher, the Astrid
# app — is started as the leader of its own session and process group through
# Scripts/lib/dev-setsid.c (compiled once into build/dev/setsid). The job's
# process-group id is recorded in build/dev/pids/<name> as soon as the job
# exists, under a short lock (build/dev/pids/.lock). Signalling the group
# reaches every process the job forked (Vite → esbuild; the app → its helper
# processes), so stopping a job never leaves orphans, and there is always a
# recorded handle to stop a job that a previous launcher (or a developer)
# started. Cleanup also matches processes by the checkout's paths, so an app
# launched separately from this checkout's Debug bundle is stopped too.
#
# State lives under build/, which is ignored by Git:
#   build/dev/setsid          process-group trampoline (compiled on demand)
#   build/dev/pids/<name>     process-group id of app, vite, watcher, build
#   build/dev/pids/.lock      short state lock guarding pid recording
#   build/dev/vite.log        Vite dev server output
#   build/dev/build.log       most recent xcodebuild output
#   build/dev/watcher.log     Swift watcher output
#   build/dev/app.log         last launched Astrid output
#   build/Local/              DerivedData (Debug app + SwiftPM packages)
#   build/Local/.astrid-build.lock  serialises native builds

# --- paths -------------------------------------------------------------------

dev_derived_data() {
  printf '%s/build/Local\n' "$1"
}

dev_app_path() {
  printf '%s/build/Local/Build/Products/Debug/Astrid.app\n' "$1"
}

dev_state_dir() {
  printf '%s/build/dev\n' "$1"
}

dev_pids_dir() {
  printf '%s/build/dev/pids\n' "$1"
}

# The lock that serialises native builds (launcher, watcher, run.sh) so two
# xcodebuild processes never overlap.
dev_build_lock_path() {
  printf '%s/build/Local/.astrid-build.lock\n' "$1"
}

dev_state_lock_path() {
  printf '%s/build/dev/pids/.lock\n' "$1"
}

# --- logging -----------------------------------------------------------------

dev_log() {
  printf '[dev] %s\n' "$*" >&2
}

dev_error() {
  printf '[dev] error: %s\n' "$*" >&2
}

dev_format_duration() {
  local total="$1"
  if [ "$total" -ge 60 ]; then
    printf '%dm %02ds' "$((total / 60))" "$((total % 60))"
  else
    printf '%ds' "$total"
  fi
}

# --- locking -----------------------------------------------------------------

# True while some process holds the lock file $1. `lockf -t 0` exits 75 when
# another process holds the lock; 0 means it was free (or the file was new).
dev_lock_held() {
  local rc=0
  lockf -t 0 "$1" true >/dev/null 2>&1 || rc=$?
  [ "$rc" -eq 75 ] || [ "$rc" -eq 1 ]
}

# True while some process holds the build lock.
dev_build_locked() {
  dev_lock_held "$(dev_build_lock_path "$1")"
}

# --- process groups ----------------------------------------------------------

# The compiled setsid trampoline. Built on demand (once per checkout) into
# build/dev/setsid; the launcher does not depend on any package manager or
# pre-installed tool. Prints the binary path or returns 1 with an error.
dev_setsid_binary() {
  local root="$1"
  local state_dir binary source
  state_dir="$(dev_state_dir "$root")"
  binary="$state_dir/setsid"
  source="$root/Scripts/lib/dev-setsid.c"
  mkdir -p "$state_dir"
  if [ -x "$binary" ] && [ "$binary" -nt "$source" ]; then
    printf '%s\n' "$binary"
    return 0
  fi
  if [ ! -f "$source" ]; then
    dev_error "missing $source"
    return 1
  fi
  local temp="$binary.tmp.$$"
  if ! /usr/bin/cc -O2 -o "$temp" "$source" 2>"$state_dir/setsid-build.log"; then
    dev_error "could not compile $source (see $state_dir/setsid-build.log)."
    sed 's/^/  /' "$state_dir/setsid-build.log" >&2 || true
    rm -f "$temp"
    return 1
  fi
  mv -f "$temp" "$binary"
  printf '%s\n' "$binary"
}

# True while any process in process group $1 exists.
dev_group_alive() {
  local pgid="$1"
  [ -n "$pgid" ] || return 1
  kill -0 -- "-$pgid" 2>/dev/null
}

# Stops every process in process group $1. SIGTERM first, then SIGKILL for
# anything still alive after $2 tenths of a second (default 50 = 5s).
# Only signals a group whose processes were started as a session leader by
# this workflow; a stale id that now belongs to an unrelated process (the
# kernel never reuses a pid while our recorded process is alive, but a
# recorded process may have exited long ago) is guarded by the callers'
# command checks where relevant.
dev_stop_group() {
  local pgid="$1"
  local grace_tenths="${2:-50}"
  local waited=0
  [ -n "$pgid" ] || return 0
  dev_group_alive "$pgid" || return 0
  kill -TERM -- "-$pgid" 2>/dev/null || true
  while dev_group_alive "$pgid" && [ "$waited" -lt "$grace_tenths" ]; do
    sleep 0.1
    waited=$((waited + 1))
  done
  if dev_group_alive "$pgid"; then
    kill -KILL -- "-$pgid" 2>/dev/null || true
    waited=0
    while dev_group_alive "$pgid" && [ "$waited" -lt 20 ]; do
      sleep 0.1
      waited=$((waited + 1))
    done
  fi
  ! dev_group_alive "$pgid"
}

# Stops a process and its descendants by pid (fallback when a recorded id is
# no longer a process-group leader).
dev_stop_tree() {
  local pid="$1"
  local waited=0
  local child
  [ -n "$pid" ] || return 0
  kill -0 "$pid" 2>/dev/null || return 0
  for child in $(pgrep -P "$pid" 2>/dev/null || true); do
    dev_stop_tree "$child"
  done
  kill -TERM "$pid" 2>/dev/null || true
  while kill -0 "$pid" 2>/dev/null && [ "$waited" -lt 30 ]; do
    sleep 0.1
    waited=$((waited + 1))
  done
  if kill -0 "$pid" 2>/dev/null; then
    kill -KILL "$pid" 2>/dev/null || true
  fi
}

# Stops whatever process group a recorded id refers to, using the group when
# it still exists and the pid otherwise.
dev_stop_recorded_id() {
  local pgid="$1"
  [ -n "$pgid" ] || return 0
  if dev_group_alive "$pgid"; then
    dev_stop_group "$pgid" "${2:-40}"
  elif kill -0 "$pgid" 2>/dev/null; then
    dev_stop_tree "$pgid"
  fi
  return 0
}

# --- recorded jobs -----------------------------------------------------------
#
# Each job has a pid file build/dev/pids/<name> holding its process-group id.
# Writers hold the state lock while the process is created and its id
# recorded, so a stop from another process (the launcher) can never look at an
# empty file while the job is already running.

dev_pid_file() {
  printf '%s/%s\n' "$(dev_pids_dir "$1")" "$2"
}

dev_read_pid() {
  local file
  file="$(dev_pid_file "$1" "$2")"
  [ -f "$file" ] && cat "$file" 2>/dev/null || true
}

# Starts a job and records its process-group id.
#   dev_start_job <root> <name> <cwd> <log> <program> [args...]
# Passes the dev-server environment (ASTRID_WEB_DEV_SERVER=1,
# ASTRID_WEB_DEV_SERVER_PORT) only to the app; other programs inherit the
# environment as is. On success prints the process-group id; on failure the
# job's log is printed to stderr and the function returns 1.
dev_start_job() {
  local root="$1"
  local name="$2"
  local cwd="$3"
  local log="$4"
  shift 4
  local setsid_bin pidfile idfile pgid
  setsid_bin="$(dev_setsid_binary "$root")" || return 1
  mkdir -p "$(dev_pids_dir "$root")"
  pidfile="$(dev_pid_file "$root" "$name")"
  idfile="$pidfile.new"
  mkdir -p "$(dirname "$log")"
  : > "$log"

  # Hold the state lock while the job is created and its id recorded. The
  # section is a single pipeline so perl's flock covers the whole start;
  # perl forks the trampoline (which setsids and execs the program) and waits
  # for the id file to be written by the trampoline before releasing the lock.
  # The trampoline's output is redirected so perl does not hold the log open.
  lockf "$(dev_state_lock_path "$root")" \
    /usr/bin/perl -MPOSIX -e '
      my ($setsid, $idfile, $cwd, $log, @command) = @ARGV;
      chdir($cwd) or die "chdir $cwd: $!\n";
      open(STDIN, "<", "/dev/null") or die "stdin: $!\n";
      open(STDOUT, ">>", $log) or die "stdout $log: $!\n";
      open(STDERR, ">&", \*STDOUT) or die "stderr: $!\n";
      my $pid = fork();
      die "fork: $!\n" unless defined $pid;
      if ($pid == 0) {
        exec($setsid, "--id", $idfile, @command) or POSIX::_exit(127);
      }
      my $waited = 0;
      while (!-s $idfile && $waited < 100) {
        select(undef, undef, undef, 0.02);
        $waited++;
      }
      if (!-s $idfile) { kill("KILL", $pid); waitpid($pid, 0); exit 1; }
      exit 0;
    ' \
    "$setsid_bin" "$idfile" "$cwd" "$log" "$@" < /dev/null
  local rc=$?
  if [ "$rc" -ne 0 ] || [ ! -s "$idfile" ]; then
    rm -f "$idfile"
    dev_error "could not start $name."
    [ -s "$log" ] && sed 's/^/  /' "$log" >&2
    return 1
  fi
  pgid="$(cat "$idfile" 2>/dev/null || true)"
  rm -f "$idfile"
  if [ -z "$pgid" ]; then
    dev_error "could not start $name (no process id recorded)."
    return 1
  fi
  printf '%s\n' "$pgid" > "$pidfile.$$.tmp" && mv -f "$pidfile.$$.tmp" "$pidfile"
  printf '%s\n' "$pgid"
  return 0
}

# Stops a recorded job and forgets it. $1 root, $2 name, $3 grace in tenths.
dev_stop_job() {
  local root="$1"
  local name="$2"
  local grace="${3:-40}"
  local pgid
  pgid="$(dev_read_pid "$root" "$name")"
  rm -f "$(dev_pid_file "$root" "$name")"
  dev_stop_recorded_id "$pgid" "$grace"
}

# Stops every recorded job: app, vite, watcher, build. Also stops anything a
# previous run left running from this checkout's paths (development Astrid
# instances, this repository's Vite server and its esbuild service, this
# repository's watcher). This is what makes cleanup reliable even when the app
# was launched separately by a script or when a previous launcher crashed.
# $1 root. Returns 0 always.
dev_stop_all_jobs() {
  local root="$1"
  local name pgid pid
  # Recorded process groups first (under the state lock so a concurrent start
  # cannot slip between the check and the signal; the stop itself may take a
  # few seconds, so the lock is only held for reading the id).
  for name in build watcher app vite; do
    pgid="$(dev_read_pid "$root" "$name")"
    rm -f "$(dev_pid_file "$root" "$name")"
    dev_stop_recorded_id "$pgid" 30
  done

  # Anything still running from this checkout by path: a separately launched
  # app, a Vite server started outside the launcher, an old watcher.
  for pid in $(dev_app_pids "$root"); do
    [ "$pid" = "$$" ] && continue
    dev_stop_tree "$pid"
  done
  # Treat the checkout path literally, including any regex metacharacters.
  local cmd
  for pid in $(pgrep -f 'Frontend/dev-server.mjs|node_modules/.bin/vite|bin/esbuild --service|Scripts/watch-swift.sh' 2>/dev/null || true); do
    [ "$pid" = "$$" ] && continue
    cmd="$(ps -ww -p "$pid" -o command= 2>/dev/null || true)"
    case "$cmd" in
      *" $root/Frontend/dev-server.mjs "*|\
      *" $root/Frontend/node_modules/.bin/vite"|*" $root/Frontend/node_modules/.bin/vite "*|\
      "$root/Frontend/node_modules/@esbuild/"*"/bin/esbuild --service"*|\
      *" $root/Scripts/watch-swift.sh"|*" $root/Scripts/watch-swift.sh "*) dev_stop_tree "$pid" ;;
    esac
  done
  return 0
}

# Pids of development Astrid instances for this checkout, wherever they were
# launched from: the recorded job, the absolute bundle executable path, or a
# relative invocation of the same Debug bundle (e.g. `build/Local/.../Astrid`
# or `./build/...`). Prints one pid per line.
dev_app_pids() {
  local root="$1"
  local executable bundle_rel app
  app="$(dev_app_path "$root")"
  executable="$app/Contents/MacOS/Astrid"
  bundle_rel="${executable#"$root"/}"
  local pgid pid seen=" " cmd
  pgid="$(dev_read_pid "$root" app)"
  if dev_group_alive "$pgid"; then
    printf '%s\n' "$pgid"
    seen="$seen$pgid "
  fi
  # Match the absolute path or the same path relative to the checkout
  # ("build/Local/.../Astrid" or "./build/Local/.../Astrid"), so an app
  # launched by hand with a relative path is still recognised as ours.
  for pid in $(pgrep -f "Astrid.app/Contents/MacOS/Astrid" 2>/dev/null || true); do
    cmd="$(ps -ww -p "$pid" -o command= 2>/dev/null || true)"
    case "$cmd " in
      "$executable "*) ;;
      "$bundle_rel "*|"./$bundle_rel "*)
        /usr/sbin/lsof -a -p "$pid" -d cwd -Fn 2>/dev/null | grep -Fxq "n$root" || continue ;;
      *) continue ;;
    esac
    case "$seen" in
      *" $pid "*) ;;
      *) printf '%s\n' "$pid"; seen="$seen$pid " ;;
    esac
  done
}

# Stops the development Astrid instance only.
dev_stop_app() {
  local root="$1"
  dev_stop_job "$root" app 40
  local pid
  for pid in $(dev_app_pids "$root"); do
    [ "$pid" = "$$" ] && continue
    dev_stop_tree "$pid"
  done
  return 0
}

# True when the development Astrid instance is running.
dev_app_running() {
  local root="$1"
  [ -n "$(dev_app_pids "$root")" ]
}

# --- ports -------------------------------------------------------------------

dev_port_in_use() {
  /usr/bin/nc -z 127.0.0.1 "$1" >/dev/null 2>&1
}

# Alive processes listening on TCP port $1, one "pid name" per line.
dev_port_owners() {
  /usr/sbin/lsof -nP -iTCP:"$1" -sTCP:LISTEN 2>/dev/null \
    | awk 'NR > 1 { printf "%s %s\n", $2, $1 }' | sort -u
}

# Explains what is holding port $1 and how to resolve it.
dev_describe_port() {
  local port="$1"
  local owners
  owners="$(dev_port_owners "$port")"
  printf '  Port %s is already in use' "$port" >&2
  if [ -n "$owners" ]; then
    printf ' by:\n' >&2
    printf '%s\n' "$owners" | while IFS=' ' read -r pid name; do
      printf '    pid %s  %s\n' "$pid" "$name" >&2
    done
    printf '  Stop that process (kill <pid>) or use another port:\n' >&2
  else
    printf '.\n' >&2
    printf '  Find the process with: lsof -nP -iTCP:%s -sTCP:LISTEN\n' "$port" >&2
    printf '  Or use another port:\n' >&2
  fi
  printf '    ASTRID_WEB_DEV_SERVER_PORT=<port> Scripts/start-dev.sh\n' >&2
}

# --- Vite dev server ---------------------------------------------------------

# Starts the Vite dev server as its own job and waits until it accepts
# requests. Sets DEV_VITE_PGID and DEV_VITE_PORT. On failure prints the reason, prints Vite's
# log and returns 1 (nothing is left running).
#   dev_start_vite <root> <port>
dev_start_vite() {
  local root="$1"
  local port="$2"
  local frontend="$root/Frontend"
  local vite_bin="$frontend/node_modules/.bin/vite"
  local log
  log="$(dev_state_dir "$root")/vite.log"

  if ! command -v node >/dev/null 2>&1; then
    dev_error "Node.js was not found on PATH (required for the Vite dev server)."
    return 1
  fi
  if [ ! -x "$vite_bin" ]; then
    dev_error "frontend dependencies are missing ($vite_bin not found)."
    printf '  Install them with: (cd %s/Frontend && npm ci)\n' "$root" >&2
    return 1
  fi
  if [ -n "$port" ] && dev_port_in_use "$port"; then
    dev_error "cannot start the Vite dev server."
    dev_describe_port "$port"
    return 1
  fi

  local port_file
  port_file="$(dev_state_dir "$root")/vite.port"
  rm -f "$port_file" || return 1
  DEV_VITE_PGID="$(dev_start_job "$root" vite "$frontend" "$log" \
    /usr/bin/env node "$frontend/dev-server.mjs" "$port_file" "$port")" || return 1

  local tries=0
  while [ "$tries" -lt 160 ]; do
    if [ -s "$port_file" ] && read -r DEV_VITE_PORT < "$port_file" &&
       [[ "$DEV_VITE_PORT" =~ ^[0-9]+$ ]] && dev_group_alive "$DEV_VITE_PGID" &&
       curl -fsS --max-time 2 -o /dev/null "http://127.0.0.1:$DEV_VITE_PORT/" 2>/dev/null; then
      return 0
    fi
    if ! dev_group_alive "$DEV_VITE_PGID"; then
      dev_error "the Vite dev server exited during startup."
      [ -s "$log" ] && sed 's/^/  /' "$log" >&2
      dev_stop_job "$root" vite 20
      return 1
    fi
    sleep 0.25
    tries=$((tries + 1))
  done
  dev_error "the Vite dev server did not answer within 40s."
  [ -s "$log" ] && sed 's/^/  /' "$log" >&2
  dev_stop_job "$root" vite 20
  return 1
}

# --- Astrid app --------------------------------------------------------------

# Launches the built Debug app as its own job with the dev-server environment.
#   dev_launch_app <root> <port>
# Sets DEV_APP_PGID.
dev_launch_app() {
  local root="$1"
  local port="$2"
  local app executable log
  app="$(dev_app_path "$root")"
  executable="$app/Contents/MacOS/Astrid"
  log="$(dev_state_dir "$root")/app.log"
  if [ ! -x "$executable" ]; then
    dev_error "the app is not built: $executable is missing."
    return 1
  fi
  DEV_APP_PGID="$(dev_start_job "$root" app "$app/Contents/MacOS" "$log" \
    /usr/bin/env ASTRID_WEB_DEV_SERVER=1 ASTRID_WEB_DEV_SERVER_PORT="$port" "$executable")" || return 1
  return 0
}

# --- native build ------------------------------------------------------------

# Runs one Debug build. The build lock is held for the whole build by a perl
# wrapper (flock on the lock file, then xcodebuild as its child), so two
# builds never overlap. xcodebuild's complete output is kept at $2. Returns
# xcodebuild's real exit status; stdout stays quiet.
#
#   dev_build_app <root> <log>            stream readable progress to stderr
#   dev_build_app --quiet <root> <log>    no terminal output (caller streams)
#
# With streaming, a reader prints the readable subset of the log to stderr as
# the build proceeds:
#   - build phases: "  … compiling Swift sources", "  … linking Astrid",
#     "  … copying packaged web assets", "  … signing Astrid.app";
#   - compiler errors and warnings ("file:line: error:", "warning:");
#   - the final "** BUILD SUCCEEDED **" / "** BUILD FAILED **".
dev_build_app() {
  local quiet=0
  if [ "${1:-}" = "--quiet" ]; then
    quiet=1
    shift
  fi
  local root="$1"
  local log="$2"
  local derived app rc
  derived="$(dev_derived_data "$root")"
  app="$(dev_app_path "$root")"
  mkdir -p "$derived" "$(dev_state_dir "$root")" "$(dev_pids_dir "$root")"
  : > "$log"

  # perl holds the lock and runs xcodebuild as its child; the build status is
  # the child's exit status. The `wait` keeps the lock held until xcodebuild
  # has exited (the kernel releases it even if this shell is killed).
  lockf "$(dev_state_lock_path "$root")" \
    /usr/bin/perl -MFcntl=:flock -e '
      my ($root, $derived, $log) = @ARGV;
      open(my $lock, ">", "$root/build/Local/.astrid-build.lock") or exit 1;
      flock($lock, LOCK_EX) or exit 1;
      open(my $out, ">", $log) or exit 1;
      my $pid = fork();
      exit 1 unless defined $pid;
      if ($pid == 0) {
        open(STDIN, "<", "/dev/null");
        open(STDOUT, ">&", $out);
        open(STDERR, ">&", $out);
        exec("xcodebuild", "build",
             "-project", "$root/Astrid.xcodeproj",
             "-scheme", "Astrid",
             "-configuration", "Debug",
             "-destination", "platform=macOS,arch=arm64",
             "-derivedDataPath", "$derived");
        exit 127;
      }
      waitpid($pid, 0);
      exit($? >> 8);
    ' "$root" "$derived" "$log" < /dev/null &
  local build_pid=$!

  if [ "$quiet" -eq 0 ]; then
    # Follow the log, printing the readable subset to stderr as it grows.
    # New lines are written to a small scratch file by awk and read from the
    # file with a normal `while read` loop: this keeps the loop variables in
    # this shell (a pipe would run the loop in a subshell) and needs no
    # process substitution, so the library also works under `/bin/sh`.
    local lines=0 total new_lines line scratch
    local seen_swift=0 seen_link=0 seen_sign=0 seen_assets=0
    local scratch="$log.newlines.$$"
    : > "$scratch"
    while kill -0 "$build_pid" 2>/dev/null; do
      total="$(/usr/bin/wc -l < "$log" 2>/dev/null | tr -d ' ' || echo 0)"
      if [ "${total:-0}" -gt "$lines" ]; then
        new_lines="$lines"
        lines="$total"
        /usr/bin/awk -v from="$((new_lines + 1))" 'NR >= from' "$log" > "$scratch" 2>/dev/null
        while IFS= read -r line; do
          case "$line" in
            SwiftCompile\ *)
              if [ "$seen_swift" -eq 0 ]; then printf '  … compiling Swift sources\n' >&2; seen_swift=1; fi ;;
            Ld\ *)
              if [ "$seen_link" -eq 0 ]; then printf '  … linking Astrid\n' >&2; seen_link=1; fi ;;
            "PhaseScriptExecution Copy Web Assets"*)
              if [ "$seen_assets" -eq 0 ]; then printf '  … copying packaged web assets\n' >&2; seen_assets=1; fi ;;
            CodeSign\ *)
              if [ "$seen_sign" -eq 0 ]; then printf '  … signing Astrid.app\n' >&2; seen_sign=1; fi ;;
            Validate\ *|'') ;;
            *': error:'*|'error: '*) printf '%s\n' "$line" >&2 ;;
          esac
        done < "$scratch"
      fi
      if kill -0 "$build_pid" 2>/dev/null; then
        sleep 0.1
      fi
    done
    wait "$build_pid"
    rc=$?

    # The last lines can land between the final poll and xcodebuild exiting:
    # scan the remaining ones once for phase lines and errors.
    total="$(/usr/bin/wc -l < "$log" 2>/dev/null | tr -d ' ' || echo 0)"
    if [ "${total:-0}" -gt "$lines" ]; then
      /usr/bin/awk -v from="$((lines + 1))" 'NR >= from' "$log" > "$scratch" 2>/dev/null
      while IFS= read -r line; do
        case "$line" in
          SwiftCompile\ *)
            if [ "$seen_swift" -eq 0 ]; then printf '  … compiling Swift sources\n' >&2; seen_swift=1; fi ;;
          Ld\ *)
            if [ "$seen_link" -eq 0 ]; then printf '  … linking Astrid\n' >&2; seen_link=1; fi ;;
          "PhaseScriptExecution Copy Web Assets"*)
            if [ "$seen_assets" -eq 0 ]; then printf '  … copying packaged web assets\n' >&2; seen_assets=1; fi ;;
          CodeSign\ *)
            if [ "$seen_sign" -eq 0 ]; then printf '  … signing Astrid.app\n' >&2; seen_sign=1; fi ;;
          Validate\ *|'') ;;
          *': error:'*|'error: '*) printf '%s\n' "$line" >&2 ;;
        esac
      done < "$scratch"
    fi
    rm -f "$scratch"
  else
    wait "$build_pid"
    rc=$?
  fi

  if [ "$rc" -eq 0 ] && [ ! -d "$app" ]; then
    dev_error "xcodebuild succeeded but $app was not produced."
    return 1
  fi
  return "$rc"
}

# --- native change fingerprint -----------------------------------------------

# Lists the native inputs (relative paths, sorted) for $1. Frontend/, build/
# and per-user Xcode state are excluded: React/TypeScript/CSS edits never
# appear here. Uses absolute tool paths so it works with any PATH.
dev_native_inputs() {
  local root="$1"
  (
    cd "$root" || exit 1
    {
      /usr/bin/find Astrid AstridTests \
        \( -name '*.swift' -o -name '*.xcassets' -o -name '*.xcconfig' \
           -o -name '*.plist' -o -name '*.entitlements' -o -name '*.strings' \
           -o -name '*.xcstrings' \) \
        -type f 2>/dev/null | /usr/bin/grep -v '/xcuserdata/' | /usr/bin/grep -v '\.xcuserstate$'
      /usr/bin/find Astrid.xcodeproj -type f 2>/dev/null \
        | /usr/bin/grep -v '/xcuserdata/' | /usr/bin/grep -v '\.xcuserstate$'
      for top in Package.swift Package.resolved; do
        [ -f "$top" ] && printf '%s\n' "$top"
      done
      /usr/bin/find Astrid -type d -name '*.xcassets' 2>/dev/null
    } | LC_ALL=C /usr/bin/sort -u
  )
}

# Hashes the native inputs (Swift sources, assets, Info.plist / entitlements /
# strings, the Xcode project and SwiftPM manifests) for $1. Frontend/, build/
# and per-user Xcode state are excluded, so React/TypeScript/CSS edits never
# change this fingerprint and never trigger a native rebuild. Prints one
# SHA-256; returns non-zero on failure.
dev_native_fingerprint() {
  local root="$1"
  (
    cd "$root" || exit 1
    dev_native_inputs "$root" | while IFS= read -r path; do
      if [ -d "$path" ]; then
        printf 'dir  %s\n' "$path"
        /usr/bin/find "$path" -type f 2>/dev/null | LC_ALL=C /usr/bin/sort \
          | while IFS= read -r inner; do
              printf 'file %s %s\n' "$inner" "$(/usr/bin/stat -f '%Fm %z' "$inner" 2>/dev/null || true)"
            done
      else
        # Path + nanosecond mtime + size: cheap and precise enough to notice
        # every save, a new file or a deleted file, even within one second.
        # (A rewrite that preserves both values would not change the
        # fingerprint; the build itself still asks Xcode, which hashes content.)
        printf 'file %s %s\n' "$path" "$(/usr/bin/stat -f '%Fm %z' "$path" 2>/dev/null || true)"
      fi
    done
  ) | /usr/bin/shasum -a 256 | /usr/bin/tr -d '\r' | /usr/bin/awk '{ print $1 }'
}
