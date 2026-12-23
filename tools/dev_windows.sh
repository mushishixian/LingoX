#!/usr/bin/env bash
# Dev helper: run LingoX natively on Windows from a WSL-edited tree.
#
# Code is edited in WSL (SRC), mirrored to a Windows NTFS folder (DST), and
# `flutter run -d windows` runs there in tmux session "lingox".
# `watch` polls SRC every second and hot-reloads (lib/assets only) or fully
# relaunches (pubspec.yaml or windows/ changed).
#
# Usage: tools/dev_windows.sh [start|watch|sync|reload|restart|stop|attach]
#        (default: start)
# Env overrides: SRC, DST, DST_WIN, FLUTTER_WIN, LOG, STAMP
set -euo pipefail

SCRIPT="$(readlink -f "${BASH_SOURCE[0]}")"
ROOT="$(cd "$(dirname "$SCRIPT")/.." && pwd)"

SESSION="lingox"
SRC="${SRC:-$ROOT}"                                # WSL source tree (resolved from script location)
DST="${DST:-/mnt/c/Data/LingoX}"                   # Windows mirror, WSL path
DST_WIN="${DST_WIN:-C:\\Data\\LingoX}"             # Windows mirror, Windows path
FLUTTER_WIN="${FLUTTER_WIN:-C:\\Data\\flutter\\bin\\flutter.bat}"
LOG="${LOG:-/tmp/lingox_flutter_win.log}"          # flutter output is tee'd here
STAMP="${STAMP:-/tmp/lingox_dev_watch.stamp}"      # mtime marks the last processed change
PREV="${PREV:-/tmp/lingox_dev_watch.prev}"         # pre-sync snapshot of the mirror, used to detect structural Dart changes

# Command run in the flutter window. cmd.exe is line-buffered, so reload keys
# must be sent with Enter (see send_key).
# nuget.exe (needed by the flutter_tts Windows plugin) lives in C:\Data\tools.
FLUTTER_CMD="chcp 65001 >nul && set PATH=C:\\Data\\tools;%PATH% && cd /d ${DST_WIN} && ${FLUTTER_WIN} run -d windows ${FLUTTER_EXTRA_ARGS:-}"
WINDOW_CMD="cmd.exe /c '${FLUTTER_CMD}' 2>&1 | tee \"${LOG}\"; exec bash"

log() { echo "[$(date +%H:%M:%S)] $*"; }

# One-way mirror of SRC into DST (same excludes as AGENT.md).
do_sync() {
  rsync -a --delete --exclude=build --exclude=.dart_tool --exclude=rust/target \
    --exclude=windows/flutter/ephemeral --exclude=linux/flutter/ephemeral --exclude=.git \
    "${SRC%/}/" "${DST%/}/"
}

# Builds the Rust core DLL on the Windows host (cargo + MSVC there); the
# runner CMake copies it next to lingox.exe. Without cargo (or on failure)
# the app falls back to the Dart SQLite store. Incremental after the first
# build, so stopping at every start is cheap.
build_rust_windows() {
  log "building rust core (cargo build --release)..."
  if cmd.exe /c "set PATH=%USERPROFILE%\.cargo\bin;%PATH% && cd /d ${DST_WIN}\\rust && cargo build --release --locked" >"$LOG.rust" 2>&1; then
    log "rust core built"
  else
    log "WARNING: rust build failed (see $LOG.rust); app will use the Dart store"
  fi
}

# Files under the watched paths that are newer than STAMP (one per line).
changed_files() {
  (
    cd "$SRC"
    local paths=(lib pubspec.yaml)
    [[ -d assets ]] && paths+=(assets)
    [[ -d windows ]] && paths+=(windows)
    [[ -d browser_extension ]] && paths+=(browser_extension)
    find "${paths[@]}" \
      \( -path windows/flutter/ephemeral -o -name '*.swp' -o -name '*~' -o -name '.#*' \) -prune \
      -o -type f -newer "$STAMP" -print 2>/dev/null
  ) || true
}

# Signature of the watched tree (paths + mtimes): used to wait for a burst
# of saves to settle before syncing, so one logical edit batch lands as a
# single consistent sync instead of reloading every intermediate state
# (which may not even compile mid-edit).
tree_signature() {
  (
    cd "$SRC" || exit 0
    local paths=(lib pubspec.yaml)
    [[ -d assets ]] && paths+=(assets)
    [[ -d windows ]] && paths+=(windows)
    [[ -d browser_extension ]] && paths+=(browser_extension)
    find "${paths[@]}" \
      \( -path windows/flutter/ephemeral -o -name '*.swp' -o -name '*~' -o -name '.#*' \) -prune \
      -o -type f -printf '%p %T@\n' 2>/dev/null | sort | sha256sum | cut -d' ' -f1
  ) || true
}

# Block until the tree stops changing (two identical signatures 1s apart),
# capped at ~15s so continuous typing still syncs eventually.
wait_quiet() {
  local sig prev="" waited=0
  while (( waited < 15 )); do
    sig="$(tree_signature)"
    [[ "$sig" == "$prev" ]] && return 0
    prev="$sig"
    waited=$((waited + 1))
    sleep 1
  done
}

# Snapshot the mirror copies of changed files BEFORE rsync overwrites them.
snapshot_old() {
  local f
  while IFS= read -r f; do
    [[ -f "$DST/$f" ]] || continue
    mkdir -p "$PREV/$(dirname "$f")"
    cp -p "$DST/$f" "$PREV/$f"
  done <<<"$1"
}

# Hot reload cannot apply class/type-structure changes: a Widget turning into a
# StatelessWidget, a removed State class, new enum/typedef, changed static members,
# added/removed member fields, etc. Those leave stale State instances behind and
# reassemble throws _TypeError / _dependents.isEmpty. Detect them by diffing the
# pre-sync snapshot against the new source. Method-body and string changes reload
# fine — and reload preserves the live tree (open sheets, their text controllers),
# which a restart destroys, so restarts are reserved for true structure changes.
needs_hot_restart() {
  local f d
  while IFS= read -r f; do
    [[ "$f" == *.dart ]] || continue
    if [[ ! -f "$PREV/$f" ]]; then
      # New file: a newly added widget/state class is a structural change too.
      grep -qE '^[[:space:]]*(abstract |base |final |interface |sealed )?(class|mixin|enum|extension|typedef) ' "$SRC/$f" && return 0
      continue
    fi
    d="$(diff -U0 "$PREV/$f" "$SRC/$f" 2>/dev/null || true)"
    # Class/enum/typedef declarations, static members, and member-field
    # declarations (exactly two leading spaces = class level in dart format;
    # locals inside methods are indented deeper and do not match).
    if grep -qE '^[-+][[:space:]]*(abstract |base |final |interface |sealed )?(class|mixin|enum|extension|typedef)[[:space:]]|^[-+][[:space:]]*static |^[-+]  (late[[:space:]]+)?(final[[:space:]]+|static[[:space:]]+)?[A-Za-z_][A-Za-z0-9_<>,?]*[[:space:]]+[A-Za-z_][A-Za-z0-9_]*[[:space:]]*(=|;)' <<<"$d"; then
      return 0
    fi
  done <<<"$1"
  return 1
}

# True if lingox.exe is running on Windows.
app_running() {
  local out
  out="$(tasklist.exe </dev/null 2>/dev/null || true)"
  grep -qi 'lingox\.exe' <<<"$out"
}

# Clear leftover MSVC processes and Debug PDB locks that cause C1041 on rebuilds.
clean_msvc_locks() {
  local proc
  for proc in MSBuild.exe vctip.exe mspdbsrv.exe; do
    taskkill.exe /IM "$proc" /F </dev/null >/dev/null 2>&1 || true
  done
  rm -f "${DST%/}"/build/windows/x64/runner/lingox.dir/Debug/vc*.pdb 2>/dev/null || true
}

# Terminate leaked dart/dartvm/dartaotruntime child processes from prior runs.
clean_leaked_flutter_procs() {
  powershell.exe -NoProfile -Command "
    Get-CimInstance Win32_Process |
      Where-Object {
        \$_.Name -in @('dart.exe','dartvm.exe','dartaotruntime.exe') -and
        (\$_.CommandLine -like '*${DST_WIN}*' -or \$_.CommandLine -like '*flutter_tools*')
      } |
      ForEach-Object { Stop-Process -Id \$_.ProcessId -Force -ErrorAction SilentlyContinue }
  " </dev/null >/dev/null 2>&1 || true
}

send_key() {
  tmux send-keys -t "$SESSION:flutter" "$1" Enter
}

# Send a reload/restart key, then wait for flutter to report completion
# before the next batch can send another: keys typed while a reassemble is
# still running just queue in flutter's stdin and stack up restarts.
send_key_and_wait() {
  local key="$1" before waited=0
  before="$(wc -l < "$LOG" 2>/dev/null || echo 0)"
  send_key "$key" || return 1
  while (( waited < 30 )); do
    sleep 1
    waited=$((waited + 1))
    if tail -n "+$((before + 1))" "$LOG" 2>/dev/null | grep -qE 'Restarted application|Reloaded [0-9]+|Hot reload was rejected|Try again after fixing'; then
      return 0
    fi
  done
  log "timed out waiting for '$key' to complete; continuing"
  return 0
}

# Quit the running app, wait up to 20s for it to exit, then start flutter run again.
relaunch() {
  send_key q || true
  local i
  for ((i = 0; i < 20; i++)); do
    app_running || break
    sleep 1
  done
  if app_running; then
    # 'q' did not quit it (flutter run already dead, or the app is hung): an
    # orphan lingox.exe holds the build exe lock (LNK1168) and every later
    # relaunch then fails the same way, so kill it like cmd_start does.
    log "lingox.exe still running after 20s, killing it"
    taskkill.exe /IM lingox.exe /F </dev/null >/dev/null 2>&1 || true
    sleep 1
  fi
  clean_leaked_flutter_procs
  clean_msvc_locks
  tmux respawn-window -k -t "$SESSION:flutter" "$WINDOW_CMD"
}

watch_loop() {
  [[ -e "$STAMP" ]] || touch "$STAMP"
  log "watching lib/ assets/ pubspec.yaml windows/ browser_extension/ (poll 1s) -> $DST_WIN"
  while sleep 1; do
    [[ -n "$(changed_files)" ]] || continue
    wait_quiet                                      # debounce: let a burst of saves settle into one batch
    # Stamp = start of this batch, so anything saved after this point is caught next round.
    local t0 files count names
    t0="$(date +%s.%N)"
    files="$(changed_files)"
    [[ -n "$files" ]] || continue
    touch -d "@$t0" "$STAMP"                        # stamp before syncing
    count="$(wc -l <<<"$files")"
    names="$(head -n 5 <<<"$files" | paste -sd' ' -)"
    snapshot_old "$files"
    if ! do_sync; then
      log "rsync failed ($count file(s): $names), will retry on next change"
      continue
    fi
    # Generated plugin files churn on every WSL-side pub get (line-ending
    # flips); they need no relaunch — flutter regenerates them itself.
    local trigger_files
    trigger_files="$(grep -vE '^windows/flutter/generated_(plugin_registrant\.cc|plugins\.cmake)$' <<<"$files" || true)"
    if [[ -n "$trigger_files" ]] && ! grep -qvE '^browser_extension/' <<<"$trigger_files"; then
      log "$count changed [$names] -> synced browser_extension (extension auto-reloads)"
      continue
    fi
    if grep -qE '^(pubspec\.yaml|windows/)' <<<"$trigger_files"; then
      log "$count changed [$names] -> full relaunch"
      relaunch
    elif ! app_running; then
      # Flutter run died (e.g. a failed build): reload keys would land in the
      # shell prompt and do nothing, so bring the session back instead.
      log "$count changed [$names] -> app not running, relaunch"
      relaunch
    elif needs_hot_restart "$files"; then
      log "$count changed [$names] -> hot restart (Dart class/type structure changed)"
      send_key_and_wait R || log "flutter window not reachable (is the lingox session running?)"
    else
      log "$count changed [$names] -> hot reload"
      send_key_and_wait r || log "flutter window not reachable (is the lingox session running?)"
    fi
  done
}

wait_for_launch() {
  local start_ts now elapsed stage frame=0
  local -a frames=('⠋' '⠙' '⠹' '⠸' '⠼' '⠴' '⠦' '⠧' '⠇' '⠏')
  local is_tty=0
  [[ -t 1 ]] && is_tty=1
  start_ts="$(date +%s)"

  local interrupted=0
  trap 'interrupted=1' INT

  while (( !interrupted )); do
    now="$(date +%s)"
    elapsed=$((now - start_ts))

    if grep -q "Flutter run key commands" "$LOG" 2>/dev/null; then
      trap - INT
      if (( is_tty )); then printf "\r\033[K"; fi
      log "lingox.exe 已启动 (耗时 ${elapsed}s)"
      return 0
    fi

    if grep -qE "Error:|FAILURE|Build failed|Unable to generate build files" "$LOG" 2>/dev/null; then
      trap - INT
      if (( is_tty )); then printf "\r\033[K"; fi
      log "启动失败，最后日志："
      tail -n 20 "$LOG" >&2
      return 1
    fi

    if (( elapsed >= 180 )); then
      trap - INT
      if (( is_tty )); then printf "\r\033[K"; fi
      log "等待超时 (180s)，请查看日志: $LOG 或执行 tools/dev_windows.sh attach"
      return 1
    fi

    if grep -q "Built build" "$LOG" 2>/dev/null; then
      stage="启动 lingox.exe..."
    elif grep -q "Building Windows application" "$LOG" 2>/dev/null; then
      stage="编译 Windows 应用..."
    elif grep -qE "Resolving dependencies|Downloading packages" "$LOG" 2>/dev/null; then
      stage="同步依赖 (pub get)..."
    else
      stage="启动 Flutter..."
    fi

    if (( is_tty )); then
      printf "\r\033[K[%s] %s (%ds)" "${frames[frame % ${#frames[@]}]}" "$stage" "$elapsed"
      frame=$((frame + 1))
    fi
    sleep 0.25
  done

  trap - INT
  if (( is_tty )); then printf "\r\033[K"; fi
  log "已取消等待；后台仍在构建，可用 tools/dev_windows.sh attach 查看"
  return 0
}

cmd_start() {
  if tmux has-session -t "=$SESSION" 2>/dev/null; then
    log "stopping existing tmux session '$SESSION'"
    send_key q || true
    local i
    for ((i = 0; i < 5; i++)); do
      app_running || break
      sleep 1
    done
    tmux kill-session -t "=$SESSION" 2>/dev/null || true
  fi
  # A previous app instance can outlive its tmux pane; clear it so the new run starts clean.
  if app_running; then
    log "stopping leftover lingox.exe"
    taskkill.exe /IM lingox.exe /F </dev/null >/dev/null 2>&1 || true
  fi
  clean_leaked_flutter_procs
  clean_msvc_locks
  touch "$STAMP"
  rm -rf "$PREV" && mkdir -p "$PREV"
  log "initial sync $SRC -> $DST"
  do_sync
  build_rust_windows

  : > "$LOG"

  # The watch window inherits the paths explicitly, since the tmux server may have an older environment.
  local env_prefix watch_cmd
  env_prefix="env SRC=$(printf %q "$SRC") DST=$(printf %q "$DST") DST_WIN=$(printf %q "$DST_WIN")"
  env_prefix+=" FLUTTER_WIN=$(printf %q "$FLUTTER_WIN") LOG=$(printf %q "$LOG") STAMP=$(printf %q "$STAMP") PREV=$(printf %q "$PREV")"
  watch_cmd="$env_prefix $(printf %q "$SCRIPT") watch"

  tmux new-session -d -s "$SESSION" -n flutter "$WINDOW_CMD"
  tmux new-window -d -t "$SESSION" -n sync "$watch_cmd"
  log "session '$SESSION' started: flutter run in window 'flutter', watcher in window 'sync'"
  log "log: $LOG"
  log "attach with: tools/dev_windows.sh attach   (or: tmux attach -t $SESSION)"
  if [[ "${NO_WAIT:-0}" != "1" ]]; then
    wait_for_launch
  fi
}

cmd_stop() {
  if ! tmux has-session -t "=$SESSION" 2>/dev/null; then
    log "no tmux session '$SESSION'"
    return 0
  fi
  send_key q || true
  sleep 3
  tmux kill-session -t "=$SESSION" 2>/dev/null || true
  app_running && taskkill.exe /IM lingox.exe /F </dev/null >/dev/null 2>&1 || true
  clean_leaked_flutter_procs
  log "stopped"
}

case "${1:-start}" in
  start)   cmd_start ;;
  watch)   watch_loop ;;
  sync)    do_sync && log "synced $SRC -> $DST" ;;
  reload)  send_key r ;;
  restart) send_key R ;;
  stop)    cmd_stop ;;
  attach)  exec tmux attach -t "$SESSION" ;;
  *)
    echo "usage: $(basename "$SCRIPT") [start|watch|sync|reload|restart|stop|attach]" >&2
    exit 2
    ;;
esac
