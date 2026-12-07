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
FLUTTER_CMD="chcp 65001 >nul && set PATH=C:\\Data\\tools;%PATH% && cd /d ${DST_WIN} && ${FLUTTER_WIN} run -d windows"
WINDOW_CMD="cmd.exe /c '${FLUTTER_CMD}' 2>&1 | tee \"${LOG}\"; exec bash"

log() { echo "[$(date +%H:%M:%S)] $*"; }

# One-way mirror of SRC into DST (same excludes as AGENT.md).
do_sync() {
  rsync -a --delete --exclude=build --exclude=.dart_tool --exclude=rust/target \
    --exclude=windows/flutter/ephemeral --exclude=linux/flutter/ephemeral --exclude=.git \
    "${SRC%/}/" "${DST%/}/"
}

# Files under the watched paths that are newer than STAMP (one per line).
changed_files() {
  (
    cd "$SRC"
    local paths=(lib pubspec.yaml)
    [[ -d assets ]] && paths+=(assets)
    [[ -d windows ]] && paths+=(windows)
    find "${paths[@]}" \
      \( -path windows/flutter/ephemeral -o -name '*.swp' -o -name '*~' -o -name '.#*' \) -prune \
      -o -type f -newer "$STAMP" -print 2>/dev/null
  ) || true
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
# etc. Those leave stale State instances behind and reassemble throws _TypeError.
# Detect them by diffing the pre-sync snapshot against the new source.
needs_hot_restart() {
  local f d
  while IFS= read -r f; do
    [[ "$f" == *.dart ]] || continue
    # Any file declaring a State/StatefulWidget subclass must use a hot restart:
    # hot reload keeps stale State instances and disposed controllers alive,
    # which cascades into framework assertions (_dependents.isEmpty, etc.).
    if grep -qE 'extends[[:space:]]+(State<|StatefulWidget)' "$SRC/$f"; then
      return 0
    fi
    if [[ ! -f "$PREV/$f" ]]; then
      # New file: a newly added widget/state class is a structural change too.
      grep -qE '^[[:space:]]*(abstract |base |final |interface |sealed )?(class|mixin|enum|extension|typedef) ' "$SRC/$f" && return 0
      continue
    fi
    d="$(diff -U0 "$PREV/$f" "$SRC/$f" 2>/dev/null || true)"
    if grep -qE '^[-+][[:space:]]*(abstract |base |final |interface |sealed )?(class|mixin|enum|extension|typedef)[[:space:]]|^[-+][[:space:]]*static ' <<<"$d"; then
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

send_key() {
  tmux send-keys -t "$SESSION:flutter" "$1" Enter
}

# Quit the running app, wait up to 20s for it to exit, then start flutter run again.
relaunch() {
  send_key q || true
  local i
  for ((i = 0; i < 20; i++)); do
    app_running || break
    sleep 1
  done
  app_running && log "WARNING: lingox.exe still running after 20s, relaunching anyway"
  clean_msvc_locks
  tmux respawn-window -k -t "$SESSION:flutter" "$WINDOW_CMD"
}

watch_loop() {
  [[ -e "$STAMP" ]] || touch "$STAMP"
  log "watching lib/ assets/ pubspec.yaml windows/ (poll 1s) -> $DST_WIN"
  while sleep 1; do
    [[ -n "$(changed_files)" ]] || continue
    sleep 0.4                                       # debounce: let editors finish writing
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
    if grep -qE '^(pubspec\.yaml|windows/)' <<<"$files"; then
      log "$count changed [$names] -> full relaunch"
      relaunch
    elif needs_hot_restart "$files"; then
      log "$count changed [$names] -> hot restart (Dart class/type structure changed)"
      send_key R || log "flutter window not reachable (is the lingox session running?)"
    else
      log "$count changed [$names] -> hot reload"
      send_key r || log "flutter window not reachable (is the lingox session running?)"
    fi
  done
}

cmd_start() {
  if tmux has-session -t "$SESSION" 2>/dev/null; then
    log "killing existing tmux session '$SESSION'"
    tmux kill-session -t "$SESSION"
  fi
  # A previous app instance can outlive its tmux pane; clear it so the new run starts clean.
  if app_running; then
    log "stopping leftover lingox.exe"
    taskkill.exe /IM lingox.exe /F </dev/null >/dev/null 2>&1 || true
  fi
  clean_msvc_locks
  touch "$STAMP"
  rm -rf "$PREV" && mkdir -p "$PREV"
  log "initial sync $SRC -> $DST"
  do_sync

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
}

cmd_stop() {
  if ! tmux has-session -t "$SESSION" 2>/dev/null; then
    log "no tmux session '$SESSION'"
    return 0
  fi
  send_key q || true
  sleep 3
  tmux kill-session -t "$SESSION" 2>/dev/null || true
  app_running && taskkill.exe /IM lingox.exe /F </dev/null >/dev/null 2>&1 || true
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
