#!/usr/bin/env bash
# Release LingoX: build the Android APK and the Windows installer, write and sign
# latest.json, then publish everything to the update server. The public download
# page (tools/download_page/: index.html + logo) is published with every release.
#
# Usage: tools/release.sh [version] [notes-file] [-m "notes"] [--dry-run] [--skip-windows] [--skip-android] [--no-commit] [--no-restart]
#        tools/release.sh --page-only [--dry-run]
#   e.g. tools/release.sh                          # auto-bump patch, stop/restart dev app, commit version
#        tools/release.sh -m "- 优化：……"          # same, with inline release notes
#        tools/release.sh 0.2.0 notes.md
#
# Omitting [version] increments the patch version (X.Y.Z -> X.Y.(Z+1)).
# Build number = build number in pubspec.yaml + 1. Artifacts go to dist/ (gitignored).
#   --dry-run                 build, sign and self-check everything, but do not upload.
#                             pubspec.yaml is restored to its original version at the end.
#   --skip-windows            skip the Windows installer (its latest.json entry is omitted).
#   --skip-android            skip the APK (its latest.json entry is omitted).
#   --no-commit               skip auto-committing pubspec.yaml and docs/changelog.json.
#   --no-restart              do not auto-restart the Windows dev app after release.
#   -m, --notes <text>        inline release notes (alternative to [notes-file]).
#   --page-only               no build, no version: upload only the download page and check
#                             its public URLs (for page tweaks). Combine with --dry-run to check only.
#
# Keys (never committed, never printed):
#   $LINGOX_KEY_PROPERTIES or ~/.lingox-keys/key.properties  Android release signing
#   ~/.lingox-keys/update_ed25519.pem                         latest.json signing (Ed25519)
# Back up ~/.lingox-keys. Losing the Android key means users must reinstall.
set -euo pipefail

ROOT="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." && pwd)"
cd "$ROOT"

# --- configuration -----------------------------------------------------------
FLUTTER="${FLUTTER:-/usr/local/flutter/bin/flutter}"
KEY_DIR="$HOME/.lingox-keys"
KEY_PROPS="${LINGOX_KEY_PROPERTIES:-$KEY_DIR/key.properties}"
SIGN_PEM="$KEY_DIR/update_ed25519.pem"
PUBKEY_B64="lqeg04Ws0lptDpzvv8ENYTnDQRcjXrXFtGLWY0NCGnQ="   # public key embedded in the app
SERVER="ubuntu@43.153.142.217"
REMOTE_DIR="/var/www/lingox"
PUBLIC_BASE="https://pb.mushishixian.space/lingox"
KEEP_PER_TYPE=3                                            # newest N of each artifact type kept
DIST="$ROOT/dist"
MIRROR_WSL="${MIRROR_WSL:-/mnt/c/Data/LingoX}"             # Windows mirror (same as dev_windows.sh)
MIRROR_WIN='C:\Data\LingoX'
WIN_FLUTTER_ROOT="${WIN_FLUTTER_ROOT:-/mnt/c/Data/flutter}" # Windows host Flutter SDK
ISCC_WSL="/mnt/c/Data/tools/InnoSetup6/ISCC.exe"
ISCC_WIN='C:\Data\tools\InnoSetup6\ISCC.exe'
INSTALLER_SCRIPT='windows\installer\lingox.iss'
SSH_OPTS=(-o BatchMode=yes -o ConnectTimeout=15)
PAGE_DIR="$ROOT/tools/download_page"                       # source of the download page
PAGE_FILES=(index.html lingox_logo.png)
EXT_DIR="$ROOT/browser_extension"                          # Chrome/Edge extension source
CHANGELOG_FILE="$ROOT/docs/changelog.json"                # version history (bundled in the app)

# --- helpers -----------------------------------------------------------------
log()  { echo "[release] $*"; }
warn() { echo "[release] WARNING: $*" >&2; }
die()  { echo "[release] ERROR: $*" >&2; exit 1; }

# --- live progress for long builds -------------------------------------------
# The full build output still goes to a log file (failures keep their full
# context), but the terminal must never sit frozen for minutes: these helpers
# redraw one status line per second with an indeterminate bar, the elapsed
# time, and the last non-empty log line.
progress_bar() {
  local pct="$1" width=24 filled i bar=""
  (( pct < 0 )) && pct=0
  (( pct > 100 )) && pct=100
  filled=$(( width * pct / 100 ))
  for ((i = 0; i < width; i++)); do
    if (( i < filled )); then bar+="█"; else bar+="░"; fi
  done
  printf '%s %3d%%' "$bar" "$pct"
}

last_log_line() {
  local file="$1"
  [[ -f "$file" ]] || return 0
  tail -n 40 "$file" 2>/dev/null | awk 'NF { line = $0 } END { print line }' \
    | tr '\r\t' '  ' | cut -c1-72
}

_pid_alive() { kill -0 "$1" 2>/dev/null; }

# monitor_progress LABEL LOGFILE PID...
monitor_progress() {
  local label="$1" logfile="$2"; shift 2
  local start=$SECONDS elapsed pct line alive pid
  while :; do
    alive=0
    for pid in "$@"; do _pid_alive "$pid" && alive=1; done
    elapsed=$((SECONDS - start))
    pct=$(( (elapsed % 30) * 100 / 30 ))
    line="$(last_log_line "$logfile")"
    printf '\r[release] %-16s %s %4ds  %s' "$label" "$(progress_bar "$pct")" "$elapsed" "$line"
    (( alive == 0 )) && break
    sleep 1
  done
  printf '\n'
}

# run_with_progress LABEL LOGFILE COMMAND...
run_with_progress() {
  local label="$1" logfile="$2"; shift 2
  "$@" >"$logfile" 2>&1 &
  local pid=$!
  monitor_progress "$label" "$logfile" "$pid"
  wait "$pid"
}

# monitor_two_progress LABEL1 LOG1 PID1 LABEL2 LOG2 PID2
monitor_two_progress() {
  local label1="$1" log1="$2" pid1="$3" label2="$4" log2="$5" pid2="$6"
  local start=$SECONDS elapsed pct alive1 alive2
  while :; do
    alive1=0; alive2=0
    _pid_alive "$pid1" && alive1=1
    _pid_alive "$pid2" && alive2=1
    elapsed=$((SECONDS - start))
    pct=$(( (elapsed % 30) * 100 / 30 ))
    printf '\r[release] %-8s %s %4ds | %-8s %s %4ds' \
      "$label1" "$(progress_bar "$pct")" "$elapsed" \
      "$label2" "$(progress_bar "$pct")" "$elapsed"
    (( alive1 == 0 && alive2 == 0 )) && break
    sleep 1
  done
  printf '\n'
  log "$label1 log: $log1"
  log "$label2 log: $log2"
}

# True if semver $1 > $2 (both X.Y.Z).
semver_gt() {
  [[ "$1" != "$2" && "$(printf '%s\n%s\n' "$1" "$2" | sort -V | tail -n 1)" == "$1" ]]
}

# Print "<version> <build>" from pubspec.yaml ("version: 0.1.0+1").
read_pubspec_version() {
  sed -n 's/^version: *\([0-9.]*\)+\([0-9]*\).*/\1 \2/p' pubspec.yaml | tr -d '\r'
}

# Increment patch version: X.Y.Z -> X.Y.(Z+1).
next_patch_version() {
  local IFS=.
  read -r maj min pat <<<"$1"
  echo "${maj}.${min}.$((pat + 1))"
}

# Rewrite the version line, keeping the file's CRLF line endings.
set_pubspec_version() {
  python3 - "$1" <<'PY'
import re, sys
path = "pubspec.yaml"
data = open(path, "rb").read()
new, n = re.subn(rb"(?m)^version:[^\r\n]*", b"version: " + sys.argv[1].encode(), data, count=1)
assert n == 1, "no version line in pubspec.yaml"
open(path, "wb").write(new)
PY
}

# Lower-case SHA-256 of a file.
sha256_of() { sha256sum "$1" | cut -d' ' -f1; }

# Size in bytes of a file.
size_of() { stat -c %s "$1"; }

# Pick the newest installed Android build-tools apksigner.
find_apksigner() {
  local dirs=()
  [[ -n "${ANDROID_HOME:-}" ]] && dirs+=("${ANDROID_HOME}/build-tools"/*/apksigner)
  [[ -n "${ANDROID_SDK_ROOT:-}" ]] && dirs+=("${ANDROID_SDK_ROOT}/build-tools"/*/apksigner)
  dirs+=(/data/Android/build-tools/*/apksigner "$HOME"/android-sdk/build-tools/*/apksigner)
  { ls -1d "${dirs[@]}" 2>/dev/null || true; } | sort -V | tail -n 1
}

WIN_SYNCED=0
WIN_PUB_DONE=0

sync_windows_mirror() {
  [[ $WIN_SYNCED == 1 ]] && return 0
  log "syncing tree to Windows mirror $MIRROR_WSL"
  rsync -a --info=progress2 --delete --exclude=build --exclude=dist --exclude=.dart_tool --exclude=rust/target \
    --exclude=windows/flutter/ephemeral --exclude=linux/flutter/ephemeral --exclude=.git \
    "$ROOT/" "$MIRROR_WSL/"
  WIN_SYNCED=1
}

# Refuse an APK signed with the public Android debug key. Prints the signer digest line.
check_apk_signature() {
  local apk="$1" apksigner digest debug_ks debug_digest
  apksigner="$(find_apksigner)"
  [[ -n "$apksigner" ]] || { warn "apksigner not found, skipping signature check"; return 0; }
  digest="$("$apksigner" verify --print-certs "$apk" | grep -i 'SHA-256' | head -n 1)"
  echo "[release] $(basename "$apk"): ${digest}"
  debug_ks="$HOME/.android/debug.keystore"
  if [[ -f "$debug_ks" ]] && command -v keytool >/dev/null 2>&1; then
    debug_digest="$(keytool -list -v -keystore "$debug_ks" -alias androiddebugkey \
      -storepass android -keypass android 2>/dev/null | grep 'SHA256:' | head -n 1 \
      | awk -F': ' '{print tolower($NF)}' | tr -d ':')"
    if [[ -n "$debug_digest" ]] && grep -qi "$debug_digest" <<<"$digest"; then
      die "$(basename "$apk") is signed with the Android debug key (release key not used)"
    fi
  fi
}

# --- Rust core ---------------------------------------------------------------
# Release artifacts must carry lingox_core (storage + dictionary): without
# it the app silently falls back to the Dart SQLite store (see
# docs/RELEASING.md §10). Build it for every target before Flutter does,
# then verify it landed in the artifact. The Windows DLL build happens
# inside run_windows_build's cmd chain (cargo on the Windows host); the
# runner CMake copies the DLL next to lingox.exe.

find_ndk_dir() {
  local sdk="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-/data/Android}}" d
  d="$(ls -d "$sdk"/ndk/*/ 2>/dev/null | sort -V | tail -n 1)"
  [[ -n "$d" ]] && echo "${d%/}"
}

# WSL Android path: cross-compile arm64 and stage into jniLibs (gitignored
# build output; flutter build apk packages it as lib/arm64-v8a/).
build_rust_android() {
  command -v cargo >/dev/null 2>&1 \
    || die "cargo not found (needed for the Rust core; install rustup)"
  rustup target list --installed 2>/dev/null | grep -qx 'aarch64-linux-android' \
    || die "rust target aarch64-linux-android missing (rustup target add aarch64-linux-android)"
  local ndk clang_bin clang
  ndk="$(find_ndk_dir)"
  clang_bin="$ndk/toolchains/llvm/prebuilt/linux-x86_64/bin"
  clang="$clang_bin/aarch64-linux-android24-clang"
  [[ -x "$clang" ]] || die "Android NDK clang not found under ${ANDROID_HOME:-/data/Android}/ndk (need aarch64-linux-android24-clang)"
  log "building Rust core for Android (aarch64-linux-android)..."
  # sccache (if installed) shares compiled deps across targets/hosts.
  local rustc_wrapper=""
  command -v sccache >/dev/null 2>&1 && rustc_wrapper="sccache"
  RUSTC_WRAPPER="$rustc_wrapper" \
  CC_aarch64_linux_android="$clang" \
  CXX_aarch64_linux_android="${clang}++" \
  AR_aarch64_linux_android="$clang_bin/llvm-ar" \
  CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER="$clang" \
    cargo build --release --locked --manifest-path "$ROOT/rust/Cargo.toml" --target aarch64-linux-android \
    >"$DIST/rust-android-build.log" 2>&1 \
    || { tail -n 40 "$DIST/rust-android-build.log" >&2; die "Rust Android build failed (see dist/rust-android-build.log)"; }
  mkdir -p "$ROOT/android/app/src/main/jniLibs/arm64-v8a"
  cp "$ROOT/rust/target/aarch64-linux-android/release/liblingox_core.so" \
     "$ROOT/android/app/src/main/jniLibs/arm64-v8a/liblingox_core.so"
}

# Windows-mirror Android path: build on the Windows host (needs the android
# target + an NDK under its Android SDK there too).
build_rust_android_windows() {
  log "building Rust core for Android on the Windows host..."
  local win_cmd="set PATH=%USERPROFILE%\.cargo\bin;%PATH% && cd /d C:\\Data\\LingoX\\rust && cargo build --release --locked --target aarch64-linux-android && if not exist ..\\android\\app\\src\\main\\jniLibs\\arm64-v8a mkdir ..\\android\\app\\src\\main\\jniLibs\\arm64-v8a && copy /Y target\\aarch64-linux-android\\release\\liblingox_core.so ..\\android\\app\\src\\main\\jniLibs\\arm64-v8a\\liblingox_core.so"
  cmd.exe /c "$win_cmd" </dev/null >"$DIST/rust-android-build.log" 2>&1 \
    || { tail -n 40 "$DIST/rust-android-build.log" >&2; die "Rust Android build (Windows host) failed — install the aarch64-linux-android target there (rustup target add aarch64-linux-android) plus an NDK, or build on WSL; see dist/rust-android-build.log"; }
}

check_rust_lib_in_apk() {
  python3 -c 'import sys,zipfile; sys.exit(0 if "lib/arm64-v8a/liblingox_core.so" in zipfile.ZipFile(sys.argv[1]).namelist() else 1)' "$1" \
    || die "APK does not contain lib/arm64-v8a/liblingox_core.so (Rust core missing — the jniLibs staging in build_rust_android must run before flutter build apk)"
}

# Is lingox.exe running on Windows (e.g. the user's dev app)?
windows_app_running() {
  tasklist.exe 2>/dev/null | grep -qi 'lingox\.exe'
}

# HTTP 200 check of a public URL, optionally with the expected Content-Length.
check_url() {
  local url="$1" want_size="${2:-}" headers code size
  headers="$(curl -fsSI "$url")" || die "HTTP check failed: $url"
  code="$(head -n 1 <<<"$headers" | tr -d '\r' | awk '{print $2}')"
  size="$(tr -d '\r' <<<"$headers" | awk -F': ' 'tolower($1)=="content-length"{print $2}')"
  [[ "$code" == "200" ]] || die "HTTP $code for $url"
  if [[ -n "$want_size" && "$size" != "$want_size" ]]; then
    die "size mismatch for $url: served $size, local $want_size"
  fi
  echo "[release] 200 $url (${size:-?} bytes)"
}

check_page_files() {
  local f
  for f in "${PAGE_FILES[@]}"; do
    [[ -f "$PAGE_DIR/$f" ]] || die "missing download page file: $PAGE_DIR/$f"
  done
}

# Upload the logo, then index.html via temp name + mv (never a half-written page).
upload_page() {
  scp "${SSH_OPTS[@]}" "$PAGE_DIR/lingox_logo.png" "$SERVER:$REMOTE_DIR/lingox_logo.png"
  scp "${SSH_OPTS[@]}" "$PAGE_DIR/index.html" "$SERVER:$REMOTE_DIR/index.html.tmp"
  ssh "${SSH_OPTS[@]}" "$SERVER" "mv -f '$REMOTE_DIR/index.html.tmp' '$REMOTE_DIR/index.html'"
}

# Public page: HTTP 200, logo size, and the served index.html matches the local file.
check_page_public() {
  log "checking public download page"
  check_url "$PUBLIC_BASE/"
  check_url "$PUBLIC_BASE/lingox_logo.png" "$(size_of "$PAGE_DIR/lingox_logo.png")"
  local served local_sha
  served="$(curl -fsS "$PUBLIC_BASE/" | sha256sum | cut -d' ' -f1)"
  local_sha="$(sha256_of "$PAGE_DIR/index.html")"
  [[ "$served" == "$local_sha" ]] || die "served download page differs from tools/download_page/index.html"
  log "served download page matches local (sha256 ${served:0:12})"
}

# Sign dist/latest.json and verify against PUBKEY_B64.
sign_and_verify_manifest() {
  log "signing latest.json"
  openssl pkeyutl -sign -inkey "$SIGN_PEM" -rawin -in "$DIST/latest.json" | base64 -w0 > "$DIST/latest.json.sig"

  local self_tmp raw_pub
  self_tmp="$(mktemp -d)"
  openssl pkey -in "$SIGN_PEM" -pubout -out "$self_tmp/pub.pem" 2>/dev/null
  raw_pub="$(openssl pkey -pubin -in "$self_tmp/pub.pem" -outform DER | tail -c 32 | base64 -w0)"
  [[ "$raw_pub" == "$PUBKEY_B64" ]] || die "signing key does not match the public key embedded in the app"
  base64 -d "$DIST/latest.json.sig" > "$self_tmp/sig.bin"
  openssl pkeyutl -verify -pubin -inkey "$self_tmp/pub.pem" -rawin -in "$DIST/latest.json" \
    -sigfile "$self_tmp/sig.bin" >/dev/null 2>&1 || die "latest.json signature does not verify"
  rm -rf "$self_tmp"
  log "signature verified against the embedded public key"
}

# Prune remote artifacts, keeping the newest $KEEP_PER_TYPE per type.
prune_remote_artifacts() {
  log "pruning to the newest $KEEP_PER_TYPE per artifact type"
  ssh "${SSH_OPTS[@]}" "$SERVER" bash -s -- "$REMOTE_DIR" "$KEEP_PER_TYPE" <<'REMOTE'
dir="$1"; keep="$2"
cd "$dir" || exit 1
for pat in 'LingoX-*.apk' 'LingoX-*-setup.exe'; do
  # Names look like LingoX-<version>+<build>[-setup].<ext>; sort on the build number.
  ls -1 -- $pat 2>/dev/null | sort -t+ -k2,2n | head -n -"$keep" | while read -r old; do
    rm -f -- "$old" && echo "removed $old"
  done
done
ls -1t -- LingoX-Extension-*.zip 2>/dev/null | tail -n +"$((keep + 1))" | while read -r old; do
  rm -f -- "$old" && echo "removed $old"
done
REMOTE
}

EXT_CHANGED=0
EXT_NAME=""
EXT_JSON=""

# Check browser_extension/ against remote latest.json; only zip when changed.
prepare_extension() {
  local remote_json="$1"
  EXT_CHANGED=0
  EXT_NAME=""
  EXT_JSON=""
  [[ -f "$EXT_DIR/manifest.json" ]] || return 0
  mkdir -p "$DIST"
  local out
  out="$(python3 - "$EXT_DIR" "$DIST" "$PUBLIC_BASE" "$remote_json" <<'PY'
import hashlib, json, os, sys, zipfile
from pathlib import Path

ext_dir = Path(sys.argv[1])
dist_dir = Path(sys.argv[2])
public_base = sys.argv[3]
remote_raw = sys.argv[4]

manifest = json.loads((ext_dir / "manifest.json").read_text(encoding="utf-8"))
ext_ver = str(manifest.get("version") or "0.1.0")

files = []
for p in sorted(ext_dir.rglob("*")):
    if not p.is_file():
        continue
    rel = p.relative_to(ext_dir).as_posix()
    if any(part.startswith(".") for part in rel.split("/")) or rel.endswith(".zip"):
        continue
    files.append((rel, p))

h = hashlib.sha256()
for rel, p in files:
    h.update(rel.encode("utf-8"))
    h.update(b"\0")
    h.update(p.read_bytes())
content_hash = h.hexdigest()

remote_ext = None
if remote_raw.strip():
    try:
        remote_ext = json.loads(remote_raw).get("extension")
    except Exception:
        remote_ext = None

if (
    isinstance(remote_ext, dict)
    and remote_ext.get("contentHash") == content_hash
    and str(remote_ext.get("url", "")).startswith("https://")
):
    print("0")
    print("")
    print(json.dumps(remote_ext, ensure_ascii=False))
    sys.exit(0)

zip_name = f"LingoX-Extension-{ext_ver}-{content_hash[:8]}.zip"
zip_path = dist_dir / zip_name
with zipfile.ZipFile(zip_path, "w", compression=zipfile.ZIP_DEFLATED) as zf:
    for rel, p in files:
        zi = zipfile.ZipInfo(f"lingox-extension/{rel}", date_time=(2026, 1, 1, 0, 0, 0))
        zi.external_attr = (0o100644 & 0xFFFF) << 16
        zf.writestr(zi, p.read_bytes())

data = zip_path.read_bytes()
zip_sha = hashlib.sha256(data).hexdigest()
ext_obj = {
    "version": ext_ver,
    "url": f"{public_base}/{zip_name}",
    "sha256": zip_sha,
    "size": len(data),
    "contentHash": content_hash,
}
print("1")
print(zip_name)
print(json.dumps(ext_obj, ensure_ascii=False))
PY
)"
  EXT_CHANGED="$(sed -n '1p' <<<"$out")"
  EXT_NAME="$(sed -n '2p' <<<"$out")"
  EXT_JSON="$(sed -n '3p' <<<"$out")"
  if [[ "$EXT_CHANGED" == "1" ]]; then
    log "packaged browser extension: dist/$EXT_NAME ($(size_of "$DIST/$EXT_NAME") bytes)"
  else
    log "browser_extension unchanged, reusing existing archive"
  fi
}

# --page-only: publish just the download page, no build and no version bump.
page_only() {
  log "page-only: $PAGE_DIR -> $SERVER:$REMOTE_DIR$([[ $DRY_RUN == 1 ]] && echo ' (dry run)')"
  check_page_files
  ssh "${SSH_OPTS[@]}" "$SERVER" true || die "ssh to $SERVER failed (BatchMode, key login)"
  if [[ $DRY_RUN == 1 ]]; then
    log "dry run: skipping upload"
  else
    upload_page
    check_page_public
    echo "[release] download page published to $PUBLIC_BASE/"
  fi
  exit 0
}

# --extension-only: package & publish browser_extension.zip + download page without bumping app build.
extension_only() {
  log "extension-only: $EXT_DIR -> $SERVER:$REMOTE_DIR$([[ $DRY_RUN == 1 ]] && echo ' (dry run)')"
  [[ -f "$SIGN_PEM" ]] || die "missing update signing key: $SIGN_PEM"
  [[ -f "$EXT_DIR/manifest.json" ]] || die "missing browser extension manifest: $EXT_DIR/manifest.json"
  check_page_files
  ssh "${SSH_OPTS[@]}" "$SERVER" true || die "ssh to $SERVER failed (BatchMode, key login)"
  local remote_json
  remote_json="$(ssh "${SSH_OPTS[@]}" "$SERVER" "cat '$REMOTE_DIR/latest.json' 2>/dev/null || true")"
  [[ -n "$remote_json" ]] || die "server has no latest.json yet; run a full release first"

  prepare_extension "$remote_json"
  if [[ $EXT_CHANGED == 1 ]]; then
    python3 - "$DIST/latest.json" "$remote_json" "$EXT_JSON" <<'PY'
import json, sys
doc = json.loads(sys.argv[2])
doc["extension"] = json.loads(sys.argv[3])
with open(sys.argv[1], "w", encoding="utf-8", newline="\n") as f:
    json.dump(doc, f, ensure_ascii=False, indent=2)
    f.write("\n")
PY
    sign_and_verify_manifest
  fi

  if [[ $DRY_RUN == 1 ]]; then
    log "dry run: skipping upload"
    exit 0
  fi

  if [[ $EXT_CHANGED == 1 ]]; then
    rsync -av --info=progress2 -e "ssh -o BatchMode=yes" "$DIST/$EXT_NAME" "$SERVER:$REMOTE_DIR/"
    scp "${SSH_OPTS[@]}" "$DIST/latest.json.sig" "$SERVER:$REMOTE_DIR/latest.json.sig"
    scp "${SSH_OPTS[@]}" "$DIST/latest.json" "$SERVER:$REMOTE_DIR/latest.json.tmp"
    ssh "${SSH_OPTS[@]}" "$SERVER" "mv -f '$REMOTE_DIR/latest.json.tmp' '$REMOTE_DIR/latest.json'"
    prune_remote_artifacts
  fi
  upload_page

  log "checking public URLs"
  check_url "$PUBLIC_BASE/latest.json"
  check_url "$PUBLIC_BASE/latest.json.sig"
  if [[ $EXT_CHANGED == 1 ]]; then
    check_url "$PUBLIC_BASE/$EXT_NAME" "$(size_of "$DIST/$EXT_NAME")"
  fi
  check_page_public
  echo "[release] extension & download page published to $PUBLIC_BASE/"
  exit 0
}

# Restore pubspec.yaml after a dry run or a failed run. Set by the bump step.
PUBSPEC_BACKUP=""
CHANGELOG_BACKUP=""
NOTES_TMP=""
BUMPED=0
SUCCESS=0
cleanup() {
  if [[ "$BUMPED" == 1 && ( "$SUCCESS" != 1 || "${DRY_RUN:-0}" == 1 ) ]]; then
    cp "$PUBSPEC_BACKUP" pubspec.yaml
    log "pubspec.yaml restored to its original version"
    if [[ -n "$CHANGELOG_BACKUP" ]]; then
      cp "$CHANGELOG_BACKUP" "$CHANGELOG_FILE"
      log "docs/changelog.json restored"
    fi
  fi
  [[ -n "$PUBSPEC_BACKUP" ]] && rm -f "$PUBSPEC_BACKUP"
  [[ -n "$CHANGELOG_BACKUP" ]] && rm -f "$CHANGELOG_BACKUP"
  [[ -n "$NOTES_TMP" ]] && rm -f "$NOTES_TMP"
  return 0
}
trap cleanup EXIT

# --- arguments ---------------------------------------------------------------
DRY_RUN=0
SKIP_WINDOWS=0
SKIP_ANDROID=0
NO_COMMIT=0
NO_RESTART=0
PAGE_ONLY=0
EXTENSION_ONLY=0
INLINE_NOTES=""
POSITIONAL=()
while [[ $# -gt 0 ]]; do
  arg="$1"
  case "$arg" in
    --dry-run)        DRY_RUN=1 ;;
    --skip-windows)   SKIP_WINDOWS=1 ;;
    --skip-android)   SKIP_ANDROID=1 ;;
    --no-commit)      NO_COMMIT=1 ;;
    --no-restart)     NO_RESTART=1 ;;
    --page-only)      PAGE_ONLY=1 ;;
    --extension-only) EXTENSION_ONLY=1 ;;
    -m|--notes)
      shift
      [[ $# -gt 0 ]] || die "$arg requires a text argument"
      INLINE_NOTES="$1"
      ;;
    -h|--help)       sed -n '2,/^set -euo/{/^set -euo/d;p}' "${BASH_SOURCE[0]}"; exit 0 ;;
    --*)             die "unknown flag: $arg" ;;
    *)               POSITIONAL+=("$arg") ;;
  esac
  shift
done
if [[ $PAGE_ONLY == 1 ]]; then
  [[ ${#POSITIONAL[@]} -eq 0 ]] || die "--page-only takes no version or notes file"
  page_only
fi
if [[ $EXTENSION_ONLY == 1 ]]; then
  [[ ${#POSITIONAL[@]} -eq 0 ]] || die "--extension-only takes no version or notes file"
  extension_only
fi
[[ ${#POSITIONAL[@]} -le 2 ]] || die "usage: tools/release.sh [version] [notes-file] [-m \"notes\"] [--dry-run] [--skip-windows] [--skip-android] [--no-commit] [--no-restart] | tools/release.sh --page-only [--dry-run]"
VERSION=""
NOTES_FILE=""
if [[ ${#POSITIONAL[@]} -eq 1 ]]; then
  if [[ "${POSITIONAL[0]}" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    VERSION="${POSITIONAL[0]}"
  elif [[ -f "${POSITIONAL[0]}" ]]; then
    NOTES_FILE="${POSITIONAL[0]}"
  else
    die "expected version X.Y.Z or existing notes file, got '${POSITIONAL[0]}'"
  fi
elif [[ ${#POSITIONAL[@]} -eq 2 ]]; then
  VERSION="${POSITIONAL[0]}"
  NOTES_FILE="${POSITIONAL[1]}"
  [[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "version must be X.Y.Z, got '$VERSION'"
fi
if [[ -n "$NOTES_FILE" ]]; then
  [[ -f "$NOTES_FILE" ]] || die "notes file not found: $NOTES_FILE"
  NOTES_FILE="$(readlink -f "$NOTES_FILE")"
elif [[ -n "$INLINE_NOTES" ]]; then
  NOTES_TMP="$(mktemp)"
  printf '%s\n' "$INLINE_NOTES" > "$NOTES_TMP"
  NOTES_FILE="$NOTES_TMP"
fi

# --- 1. preflight ------------------------------------------------------------
log "preflight"
read -r CUR_VERSION CUR_BUILD < <(read_pubspec_version)
[[ -n "$CUR_VERSION" && -n "$CUR_BUILD" ]] || die "could not read version from pubspec.yaml"
if [[ -z "$VERSION" ]]; then
  VERSION="$(next_patch_version "$CUR_VERSION")"
fi
BUILD=$((CUR_BUILD + 1))
TAG="${VERSION}+${BUILD}"
log "current ${CUR_VERSION}+${CUR_BUILD} -> release ${TAG}$([[ $DRY_RUN == 1 ]] && echo ' (dry run)')"

semver_gt "$VERSION" "$CUR_VERSION" || die "version $VERSION is not newer than the pubspec version $CUR_VERSION"

if [[ -n "$(git status --porcelain 2>/dev/null)" ]]; then
  warn "git working tree is not clean (the release bump and artifacts are not committed)"
fi

[[ -f "$SIGN_PEM" ]] || die "missing update signing key: $SIGN_PEM"
if [[ $SKIP_ANDROID == 0 ]]; then
  [[ -f "$KEY_PROPS" ]] || die "missing Android key properties: $KEY_PROPS (refusing to publish a debug-signed APK)"
fi
if [[ $SKIP_WINDOWS == 0 ]]; then
  [[ -x "$ISCC_WSL" || -f "$ISCC_WSL" ]] || die "Inno Setup compiler not found: $ISCC_WSL"
  [[ -d "$MIRROR_WSL" ]] || die "Windows mirror not found: $MIRROR_WSL (run tools/dev_windows.sh sync once)"
  # The Rust core DLL is built by cargo on the Windows host before the
  # Flutter build (see run_windows_build); without it the shipped app
  # would silently fall back to the Dart store.
  cmd.exe /c "set PATH=%USERPROFILE%\.cargo\bin;%PATH% && where cargo" >/dev/null 2>&1 \
    || die "cargo not found on the Windows host (install rustup there; the release must ship lingox_core.dll)"
  # Flutter 3.50.x ships ANGLE a8d74ca3, which crashes the Windows app in
  # rx::StateManager11 when the main window and the warm capture-popup engine
  # render together (flutter/flutter#197347). The fixed ANGLE is 41c0f6c4+
  # (Flutter beta 3.52+ / main; stable fix expected in 3.51+ early 2027).
  if grep -q 'a8d74ca3e5e9e4ffa241330ceedcbe302443e472' "$WIN_FLUTTER_ROOT/DEPS" 2>/dev/null; then
    die "Windows Flutter SDK at $WIN_FLUTTER_ROOT still pins unfixed ANGLE a8d74ca3 (Flutter 3.50.x); use beta 3.52+ or main"
  fi
fi
[[ $SKIP_ANDROID == 1 && $SKIP_WINDOWS == 1 ]] && die "both platforms skipped, nothing to release"
check_page_files

ssh "${SSH_OPTS[@]}" "$SERVER" true || die "ssh to $SERVER failed (BatchMode, key login)"
REMOTE_JSON="$(ssh "${SSH_OPTS[@]}" "$SERVER" "cat '$REMOTE_DIR/latest.json' 2>/dev/null || true")"
if [[ -n "$REMOTE_JSON" ]]; then
  REMOTE_BUILD="$(python3 -c 'import json,sys; print(json.load(sys.stdin)["build"])' <<<"$REMOTE_JSON" 2>/dev/null || echo 0)"
  (( BUILD > REMOTE_BUILD )) || die "server already has build $REMOTE_BUILD, release build $BUILD is not newer"
  log "server currently at build $REMOTE_BUILD"
fi

# --- 2. bump version ---------------------------------------------------------
log "bumping pubspec.yaml to $TAG"
PUBSPEC_BACKUP="$(mktemp)"
cp pubspec.yaml "$PUBSPEC_BACKUP"
CHANGELOG_BACKUP="$(mktemp)"
cp "$CHANGELOG_FILE" "$CHANGELOG_BACKUP"
set_pubspec_version "$TAG"
BUMPED=1
mkdir -p "$DIST"

# Version history: prepend this release to docs/changelog.json before the build,
# so the app bundles its own entry. Replaces an entry with the same version.
log "adding ${VERSION} to docs/changelog.json"
python3 "$ROOT/tools/update_changelog.py" "$CHANGELOG_FILE" "$VERSION" "$BUILD" \
  "$(TZ=Asia/Shanghai date +%Y-%m-%d)" "$NOTES_FILE"
cp "$CHANGELOG_FILE" "$DIST/changelog.json"

APK_NAME="LingoX-${TAG}.apk"
SETUP_NAME="LingoX-${TAG}-setup.exe"

# --- 3 & 4. Build Android + Windows (parallel when Linux Android SDK exists) --
DEV_WAS_RUNNING=0
if [[ $SKIP_WINDOWS == 0 ]]; then
  # Gotcha: tmux matches session names by prefix unless prefixed with "=".
  # Without "=lingox", stopping the dev app can accidentally match and kill a
  # sibling session like "lingox-release".
  if tmux has-session -t =lingox 2>/dev/null; then
    DEV_WAS_RUNNING=1
    log "stopping Windows dev app"
    "$ROOT/tools/dev_windows.sh" stop || true
  fi
  if windows_app_running; then
    DEV_WAS_RUNNING=1
    log "closing running lingox.exe"
    taskkill.exe /F /IM lingox.exe >/dev/null 2>&1 || true
    sleep 1
  fi
fi

# Gotcha: non-login shells (e.g. tmux) often don't have ANDROID_HOME exported,
# and WSL setups may keep the SDK at ~/android-sdk instead of ~/Android/Sdk.
# Always detect and export ANDROID_HOME here so APK builds stay in WSL (fast
# parallel build + access to WSL's ~/.lingox-keys signing keystore) instead of
# falling back to Windows (which lacks ~/.lingox-keys and signs with debug key).
HAS_LINUX_ANDROID=0
for _sdk in "${ANDROID_HOME:-}" "${ANDROID_SDK_ROOT:-}" "/data/Android" "$HOME/Android/Sdk" "$HOME/android-sdk"; do
  if [[ -n "$_sdk" && -d "$_sdk" ]]; then
    HAS_LINUX_ANDROID=1
    export ANDROID_HOME="${ANDROID_HOME:-$_sdk}"
    break
  fi
done

run_windows_build() {
  sync_windows_mirror
  local pub_cmd=""
  if [[ $WIN_PUB_DONE == 0 ]]; then
    pub_cmd='call C:\Data\flutter\bin\flutter.bat pub get && '
    WIN_PUB_DONE=1
  fi
  # Rust first (cargo build in rust/), then Flutter (its CMake copies
  # lingox_core.dll next to lingox.exe), then verify the DLL is in the
  # Release output before Inno Setup packages the whole directory.
  # NB: no `if exist ... &&` in this chain — cmd.exe parses `if` over the
  # rest of the line, which would swallow the ISCC step. `dir <file> >nul`
  # fails the chain when the DLL is missing, which is what we want.
  local win_cmd="set PATH=C:\\Data\\tools;%USERPROFILE%\.cargo\bin;%PATH% && cd /d C:\\Data\\LingoX\\rust && cargo build --release --locked && cd /d C:\\Data\\LingoX && ${pub_cmd}call C:\\Data\\flutter\\bin\\flutter.bat build windows --release && dir build\\windows\\x64\\runner\\Release\\lingox_core.dll >nul && ${ISCC_WIN} /DAppVersion=${TAG} /DSourceDir=C:\\Data\\LingoX\\build\\windows\\x64\\runner\\Release /DOutputDir=C:\\Data\\LingoX\\build\\installer ${INSTALLER_SCRIPT}"
  log "building Windows release + installer in $MIRROR_WIN (log: dist/win-build.log)"
  local WIN_RC=0
  if [[ "${WIN_MONITOR:-1}" == 1 ]]; then
    run_with_progress "Windows build" "$DIST/win-build.log" cmd.exe /c "$win_cmd" </dev/null || WIN_RC=$?
  else
    cmd.exe /c "$win_cmd" < /dev/null >"$DIST/win-build.log" 2>&1 || WIN_RC=$?
  fi
  if [[ $WIN_RC -ne 0 ]]; then
    tail -n 40 "$DIST/win-build.log" >&2
    if windows_app_running; then
      die "Windows build failed while lingox.exe is running (your dev app?). Files in the mirror are probably locked. Stop the app (tools/dev_windows.sh stop, or close it) and re-run; the running app was not touched."
    fi
    die "Windows build or installer compile failed (see dist/win-build.log)"
  fi
  cp "$MIRROR_WSL/build/installer/$SETUP_NAME" "$DIST/$SETUP_NAME"
  # The installer packages the whole Release dir; make sure the Rust core
  # actually made it in (the app falls back to the Dart store without it).
  [[ -f "$MIRROR_WSL/build/windows/x64/runner/Release/lingox_core.dll" ]] \
    || die "lingox_core.dll missing from the Windows Release output (Rust build/CMake copy failed?)"
}

if [[ $SKIP_ANDROID == 0 && $SKIP_WINDOWS == 0 && $HAS_LINUX_ANDROID == 1 ]]; then
  # Sync before starting parallel builds so pubspec/changelog are finalized on mirror.
  sync_windows_mirror
  build_rust_android
  log "building Android APK (WSL) and Windows installer (host) in parallel (live progress below)"
  "$FLUTTER" build apk --release --target-platform android-arm64 >"$DIST/apk-build.log" 2>&1 &
  APK_PID=$!
  WIN_MONITOR=0 run_windows_build &
  WIN_PID=$!
  monitor_two_progress "Android" "$DIST/apk-build.log" "$APK_PID" "Windows" "$DIST/win-build.log" "$WIN_PID"

  APK_RC=0
  WIN_RC=0
  wait "$APK_PID" || APK_RC=$?
  wait "$WIN_PID" || WIN_RC=$?
  if (( APK_RC != 0 )); then
    tail -n 40 "$DIST/apk-build.log" >&2
    die "flutter build apk failed (exit $APK_RC)"
  fi
  if (( WIN_RC != 0 )); then
    die "Windows build failed (exit $WIN_RC)"
  fi
  cp build/app/outputs/flutter-apk/app-release.apk "$DIST/$APK_NAME"
  check_apk_signature "$DIST/$APK_NAME"
  check_rust_lib_in_apk "$DIST/$APK_NAME"
else
  if [[ $SKIP_ANDROID == 0 ]]; then
    log "building Android APK (arm64-v8a, log: dist/apk-build.log)"
    if [[ $HAS_LINUX_ANDROID == 1 ]]; then
      build_rust_android
      APK_RC=0
      run_with_progress "Android APK" "$DIST/apk-build.log" "$FLUTTER" build apk --release --target-platform android-arm64 || APK_RC=$?
      if [[ $APK_RC -ne 0 ]]; then
        tail -n 40 "$DIST/apk-build.log" >&2
        die "flutter build apk failed (exit $APK_RC)"
      fi
      cp build/app/outputs/flutter-apk/app-release.apk "$DIST/$APK_NAME"
    elif [[ -f "/mnt/c/Data/flutter/bin/flutter.bat" ]]; then
      log "no Linux Android SDK; building APK via Windows mirror $MIRROR_WSL"
      sync_windows_mirror
      # Gotchas when invoking Windows cmd.exe from WSL:
      # 1. Always close stdin (</dev/null) so cmd.exe never hangs waiting for input.
      # 2. Pass JAVA_HOME via WSLENV instead of `set JAVA_HOME=... &&` inside cmd.exe
      #    (cmd.exe absorbs trailing spaces before `&&` and mangles quotes in /c).
      # 3. Conda-installed JDKs on Windows may put bin/java.exe under Library/.
      WIN_ENV_ARGS=()
      if [[ ! -f "/mnt/d/Code/Java/bin/java.exe" && -f "/mnt/d/Code/Java/Library/bin/java.exe" ]]; then
        WIN_ENV_ARGS=(env "WSLENV=${WSLENV:+${WSLENV}:}JAVA_HOME" 'JAVA_HOME=D:\Code\Java\Library')
      fi
      build_rust_android_windows
      WIN_APK_CMD='set PATH=C:\Data\tools;%PATH% && cd /d C:\Data\LingoX && call C:\Data\flutter\bin\flutter.bat pub get && call C:\Data\flutter\bin\flutter.bat build apk --release --target-platform android-arm64'
      APK_RC=0
      run_with_progress "Android APK" "$DIST/apk-build.log" "${WIN_ENV_ARGS[@]}" cmd.exe /c "$WIN_APK_CMD" </dev/null || APK_RC=$?
      if [[ $APK_RC -ne 0 ]]; then
        tail -n 40 "$DIST/apk-build.log" >&2
        die "Windows flutter build apk failed (exit $APK_RC)"
      fi
      WIN_PUB_DONE=1
      cp "$MIRROR_WSL/build/app/outputs/flutter-apk/app-release.apk" "$DIST/$APK_NAME"
    else
      die "No Android SDK found on Linux or Windows"
    fi
    check_apk_signature "$DIST/$APK_NAME"
    check_rust_lib_in_apk "$DIST/$APK_NAME"
  else
    log "skipping Android (--skip-android)"
  fi

  if [[ $SKIP_WINDOWS == 0 ]]; then
    run_windows_build
  else
    log "skipping Windows (--skip-windows)"
  fi
fi

# --- 5. latest.json + signature ---------------------------------------------
log "writing dist/latest.json"
prepare_extension "${REMOTE_JSON:-}"
export LX_VERSION="$VERSION" LX_BUILD="$BUILD" LX_NOTES_FILE="$NOTES_FILE"
export LX_PUBLISHED="$(TZ=Asia/Shanghai date +%Y-%m-%dT%H:%M:%S%:z)"
export LX_MIN_BUILD="${MIN_SUPPORTED_BUILD:-}"
export LX_BASE="$PUBLIC_BASE"
export LX_EXT_JSON="$EXT_JSON"
export LX_APK="" LX_APK_SHA="" LX_APK_SIZE=""
export LX_EXE="" LX_EXE_SHA="" LX_EXE_SIZE=""
if [[ $SKIP_ANDROID == 0 ]]; then
  export LX_APK="$APK_NAME" LX_APK_SHA="$(sha256_of "$DIST/$APK_NAME")" LX_APK_SIZE="$(size_of "$DIST/$APK_NAME")"
fi
if [[ $SKIP_WINDOWS == 0 ]]; then
  export LX_EXE="$SETUP_NAME" LX_EXE_SHA="$(sha256_of "$DIST/$SETUP_NAME")" LX_EXE_SIZE="$(size_of "$DIST/$SETUP_NAME")"
fi
python3 - "$DIST/latest.json" <<'PY'
import json, os, sys
env = os.environ
notes = "- 常规更新"
if env.get("LX_NOTES_FILE"):
    with open(env["LX_NOTES_FILE"], encoding="utf-8") as f:
        notes = f.read().rstrip() or notes
doc = {
    "version": env["LX_VERSION"],
    "build": int(env["LX_BUILD"]),
    "published": env["LX_PUBLISHED"],
    "notes": notes,
}
if env["LX_MIN_BUILD"]:
    doc["minSupportedBuild"] = int(env["LX_MIN_BUILD"])
base = env["LX_BASE"]
if env["LX_APK"]:
    doc["android"] = {"url": f"{base}/{env['LX_APK']}", "sha256": env["LX_APK_SHA"], "size": int(env["LX_APK_SIZE"])}
if env["LX_EXE"]:
    doc["windows"] = {"url": f"{base}/{env['LX_EXE']}", "sha256": env["LX_EXE_SHA"], "size": int(env["LX_EXE_SIZE"])}
if env.get("LX_EXT_JSON"):
    doc["extension"] = json.loads(env["LX_EXT_JSON"])
with open(sys.argv[1], "w", encoding="utf-8", newline="\n") as f:
    json.dump(doc, f, ensure_ascii=False, indent=2)
    f.write("\n")
PY

sign_and_verify_manifest

# --- 6. upload ---------------------------------------------------------------
if [[ $DRY_RUN == 1 ]]; then
  log "dry run: skipping upload"
else
  log "uploading artifacts to $SERVER:$REMOTE_DIR"
  ARTIFACTS=()
  [[ $SKIP_ANDROID == 0 ]] && ARTIFACTS+=("$DIST/$APK_NAME")
  [[ $SKIP_WINDOWS == 0 ]] && ARTIFACTS+=("$DIST/$SETUP_NAME")
  [[ $EXT_CHANGED == 1 ]] && ARTIFACTS+=("$DIST/$EXT_NAME")
  # Installers first, then the signature, then the changelog, then latest.json last
  # (each via temp name + mv), so a new latest.json never points at a missing file.
  rsync -av --info=progress2 -e "ssh -o BatchMode=yes" "${ARTIFACTS[@]}" "$SERVER:$REMOTE_DIR/"
  scp "${SSH_OPTS[@]}" "$DIST/latest.json.sig" "$SERVER:$REMOTE_DIR/latest.json.sig"
  scp "${SSH_OPTS[@]}" "$DIST/changelog.json" "$SERVER:$REMOTE_DIR/changelog.json.tmp"
  ssh "${SSH_OPTS[@]}" "$SERVER" "mv -f '$REMOTE_DIR/changelog.json.tmp' '$REMOTE_DIR/changelog.json'"
  scp "${SSH_OPTS[@]}" "$DIST/latest.json" "$SERVER:$REMOTE_DIR/latest.json.tmp"
  ssh "${SSH_OPTS[@]}" "$SERVER" "mv -f '$REMOTE_DIR/latest.json.tmp' '$REMOTE_DIR/latest.json'"
  upload_page

  prune_remote_artifacts

  # Public check: HTTP 200 and sizes for every file, and the served latest.json matches.
  log "checking public URLs"
  check_url "$PUBLIC_BASE/latest.json"
  check_url "$PUBLIC_BASE/latest.json.sig"
  [[ $SKIP_ANDROID == 0 ]] && check_url "$PUBLIC_BASE/$APK_NAME" "$(size_of "$DIST/$APK_NAME")"
  [[ $SKIP_WINDOWS == 0 ]] && check_url "$PUBLIC_BASE/$SETUP_NAME" "$(size_of "$DIST/$SETUP_NAME")"
  [[ $EXT_CHANGED == 1 ]] && check_url "$PUBLIC_BASE/$EXT_NAME" "$(size_of "$DIST/$EXT_NAME")"
  SERVED_SHA="$(curl -fsS "$PUBLIC_BASE/latest.json" | sha256sum | cut -d' ' -f1)"
  [[ "$SERVED_SHA" == "$(sha256_of "$DIST/latest.json")" ]] || die "served latest.json differs from the local copy"
  log "served latest.json matches local (sha256 ${SERVED_SHA:0:12})"
  check_url "$PUBLIC_BASE/changelog.json" "$(size_of "$DIST/changelog.json")"
  SERVED_CL_SHA="$(curl -fsS "$PUBLIC_BASE/changelog.json" | sha256sum | cut -d' ' -f1)"
  [[ "$SERVED_CL_SHA" == "$(sha256_of "$DIST/changelog.json")" ]] || die "served changelog.json differs from the local copy"
  log "served changelog.json matches local (sha256 ${SERVED_CL_SHA:0:12})"
  check_page_public
fi

SUCCESS=1

COMMITTED=0
if [[ $DRY_RUN == 0 && $NO_COMMIT == 0 ]]; then
  log "committing pubspec.yaml and docs/changelog.json"
  if git commit --only pubspec.yaml "$CHANGELOG_FILE" -m "chore: release ${TAG}"; then
    COMMITTED=1
  else
    warn "git commit failed; commit pubspec.yaml and docs/changelog.json manually"
  fi
fi

if [[ $DRY_RUN == 0 && $NO_RESTART == 0 && $DEV_WAS_RUNNING == 1 && $SKIP_WINDOWS == 0 ]]; then
  log "restarting Windows dev app in background (log: /tmp/lingox_restart.log)"
  : > /tmp/lingox_flutter_win.log
  nohup "$ROOT/tools/dev_windows.sh" start >/tmp/lingox_restart.log 2>&1 </dev/null &
  disown || true
fi

# --- summary -----------------------------------------------------------------
echo
echo "=== LingoX ${TAG} release summary$([[ $DRY_RUN == 1 ]] && echo ' (DRY RUN, nothing uploaded)') ==="
[[ $SKIP_ANDROID == 0 ]] && echo "  android  dist/$APK_NAME  $(size_of "$DIST/$APK_NAME") bytes  sha256 $(sha256_of "$DIST/$APK_NAME" | cut -c1-12)"
[[ $SKIP_WINDOWS == 0 ]] && echo "  windows  dist/$SETUP_NAME  $(size_of "$DIST/$SETUP_NAME") bytes  sha256 $(sha256_of "$DIST/$SETUP_NAME" | cut -c1-12)"
if [[ $EXT_CHANGED == 1 ]]; then
  echo "  ext      dist/$EXT_NAME  $(size_of "$DIST/$EXT_NAME") bytes  sha256 $(sha256_of "$DIST/$EXT_NAME" | cut -c1-12) (new)"
elif [[ -n "$EXT_JSON" ]]; then
  echo "  ext      reused unchanged archive"
fi
echo "  manifest dist/latest.json  sha256 $(sha256_of "$DIST/latest.json" | cut -c1-12)  signature dist/latest.json.sig (verified)"
echo "  changelog dist/changelog.json  (docs/changelog.json, ${TAG} entry)"
if [[ $DRY_RUN == 1 ]]; then
  echo "  pubspec.yaml restored to ${CUR_VERSION}+${CUR_BUILD}; docs/changelog.json restored"
else
  echo "  pubspec.yaml is now ${TAG} ($([[ $COMMITTED == 1 ]] && echo 'committed' || echo 'not committed'))"
  echo "  published to $PUBLIC_BASE/latest.json (download page: $PUBLIC_BASE/)"
fi
