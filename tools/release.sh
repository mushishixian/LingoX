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
ISCC_WSL="/mnt/c/Data/tools/InnoSetup6/ISCC.exe"
ISCC_WIN='C:\Data\tools\InnoSetup6\ISCC.exe'
INSTALLER_SCRIPT='windows\installer\lingox.iss'
SSH_OPTS=(-o BatchMode=yes -o ConnectTimeout=15)
PAGE_DIR="$ROOT/tools/download_page"                       # source of the download page
PAGE_FILES=(index.html lingox_logo.png)
CHANGELOG_FILE="$ROOT/docs/changelog.json"                # version history (bundled in the app)

# --- helpers -----------------------------------------------------------------
log()  { echo "[release] $*"; }
warn() { echo "[release] WARNING: $*" >&2; }
die()  { echo "[release] ERROR: $*" >&2; exit 1; }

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
  rsync -a --delete --exclude=build --exclude=dist --exclude=.dart_tool --exclude=rust/target \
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
INLINE_NOTES=""
POSITIONAL=()
while [[ $# -gt 0 ]]; do
  arg="$1"
  case "$arg" in
    --dry-run)       DRY_RUN=1 ;;
    --skip-windows)  SKIP_WINDOWS=1 ;;
    --skip-android)  SKIP_ANDROID=1 ;;
    --no-commit)     NO_COMMIT=1 ;;
    --no-restart)    NO_RESTART=1 ;;
    --page-only)     PAGE_ONLY=1 ;;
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
  if tmux has-session -t lingox 2>/dev/null; then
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

HAS_LINUX_ANDROID=0
if [[ -d "${ANDROID_HOME:-}" || -d "${ANDROID_SDK_ROOT:-}" || -d "/data/Android" || -d "$HOME/Android/Sdk" ]]; then
  HAS_LINUX_ANDROID=1
fi

run_windows_build() {
  sync_windows_mirror
  local pub_cmd=""
  if [[ $WIN_PUB_DONE == 0 ]]; then
    pub_cmd='call C:\Data\flutter\bin\flutter.bat pub get && '
    WIN_PUB_DONE=1
  fi
  local win_cmd="set PATH=C:\\Data\\tools;%PATH% && cd /d C:\\Data\\LingoX && ${pub_cmd}call C:\\Data\\flutter\\bin\\flutter.bat build windows --release && ${ISCC_WIN} /DAppVersion=${TAG} /DSourceDir=C:\\Data\\LingoX\\build\\windows\\x64\\runner\\Release /DOutputDir=C:\\Data\\LingoX\\build\\installer ${INSTALLER_SCRIPT}"
  log "building Windows release + installer in $MIRROR_WIN (log: dist/win-build.log)"
  if ! cmd.exe /c "$win_cmd" < /dev/null >"$DIST/win-build.log" 2>&1; then
    tail -n 40 "$DIST/win-build.log" >&2
    if windows_app_running; then
      die "Windows build failed while lingox.exe is running (your dev app?). Files in the mirror are probably locked. Stop the app (tools/dev_windows.sh stop, or close it) and re-run; the running app was not touched."
    fi
    die "Windows build or installer compile failed (see dist/win-build.log)"
  fi
  cp "$MIRROR_WSL/build/installer/$SETUP_NAME" "$DIST/$SETUP_NAME"
}

if [[ $SKIP_ANDROID == 0 && $SKIP_WINDOWS == 0 && $HAS_LINUX_ANDROID == 1 ]]; then
  # Sync before starting parallel builds so pubspec/changelog are finalized on mirror.
  sync_windows_mirror
  log "building Android APK (WSL) and Windows installer (host) in parallel"
  "$FLUTTER" build apk --release --target-platform android-arm64 >"$DIST/apk-build.log" 2>&1 &
  APK_PID=$!
  run_windows_build &
  WIN_PID=$!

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
else
  if [[ $SKIP_ANDROID == 0 ]]; then
    log "building Android APK (arm64-v8a, log: dist/apk-build.log)"
    if [[ $HAS_LINUX_ANDROID == 1 ]]; then
      if ! "$FLUTTER" build apk --release --target-platform android-arm64 >"$DIST/apk-build.log" 2>&1; then
        tail -n 40 "$DIST/apk-build.log" >&2
        die "flutter build apk failed"
      fi
      cp build/app/outputs/flutter-apk/app-release.apk "$DIST/$APK_NAME"
    elif [[ -f "/mnt/c/Data/flutter/bin/flutter.bat" ]]; then
      log "no Linux Android SDK; building APK via Windows mirror $MIRROR_WSL"
      sync_windows_mirror
      WIN_APK_CMD='set PATH=C:\Data\tools;%PATH% && cd /d C:\Data\LingoX && call C:\Data\flutter\bin\flutter.bat pub get && call C:\Data\flutter\bin\flutter.bat build apk --release --target-platform android-arm64'
      if ! cmd.exe /c "$WIN_APK_CMD" < /dev/null >"$DIST/apk-build.log" 2>&1; then
        tail -n 40 "$DIST/apk-build.log" >&2
        die "Windows flutter build apk failed"
      fi
      WIN_PUB_DONE=1
      cp "$MIRROR_WSL/build/app/outputs/flutter-apk/app-release.apk" "$DIST/$APK_NAME"
    else
      die "No Android SDK found on Linux or Windows"
    fi
    check_apk_signature "$DIST/$APK_NAME"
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
export LX_VERSION="$VERSION" LX_BUILD="$BUILD" LX_NOTES_FILE="$NOTES_FILE"
export LX_PUBLISHED="$(TZ=Asia/Shanghai date +%Y-%m-%dT%H:%M:%S%:z)"
export LX_MIN_BUILD="${MIN_SUPPORTED_BUILD:-}"
export LX_BASE="$PUBLIC_BASE"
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
with open(sys.argv[1], "w", encoding="utf-8", newline="\n") as f:
    json.dump(doc, f, ensure_ascii=False, indent=2)
    f.write("\n")
PY

# Sign the exact bytes of latest.json (Ed25519, raw message), base64 on one line.
log "signing latest.json"
openssl pkeyutl -sign -inkey "$SIGN_PEM" -rawin -in "$DIST/latest.json" | base64 -w0 > "$DIST/latest.json.sig"

# Self-check: the key must match the one embedded in the app, and the signature must verify.
SELF_TMP="$(mktemp -d)"
openssl pkey -in "$SIGN_PEM" -pubout -out "$SELF_TMP/pub.pem" 2>/dev/null
RAW_PUB="$(openssl pkey -pubin -in "$SELF_TMP/pub.pem" -outform DER | tail -c 32 | base64 -w0)"
[[ "$RAW_PUB" == "$PUBKEY_B64" ]] || die "signing key does not match the public key embedded in the app"
base64 -d "$DIST/latest.json.sig" > "$SELF_TMP/sig.bin"
openssl pkeyutl -verify -pubin -inkey "$SELF_TMP/pub.pem" -rawin -in "$DIST/latest.json" \
  -sigfile "$SELF_TMP/sig.bin" >/dev/null 2>&1 || die "latest.json signature does not verify"
rm -rf "$SELF_TMP"
log "signature verified against the embedded public key"

# --- 6. upload ---------------------------------------------------------------
if [[ $DRY_RUN == 1 ]]; then
  log "dry run: skipping upload"
else
  log "uploading artifacts to $SERVER:$REMOTE_DIR"
  ARTIFACTS=()
  [[ $SKIP_ANDROID == 0 ]] && ARTIFACTS+=("$DIST/$APK_NAME")
  [[ $SKIP_WINDOWS == 0 ]] && ARTIFACTS+=("$DIST/$SETUP_NAME")
  # Installers first, then the signature, then the changelog, then latest.json last
  # (each via temp name + mv), so a new latest.json never points at a missing file.
  rsync -av -e "ssh -o BatchMode=yes" "${ARTIFACTS[@]}" "$SERVER:$REMOTE_DIR/"
  scp "${SSH_OPTS[@]}" "$DIST/latest.json.sig" "$SERVER:$REMOTE_DIR/latest.json.sig"
  scp "${SSH_OPTS[@]}" "$DIST/changelog.json" "$SERVER:$REMOTE_DIR/changelog.json.tmp"
  ssh "${SSH_OPTS[@]}" "$SERVER" "mv -f '$REMOTE_DIR/changelog.json.tmp' '$REMOTE_DIR/changelog.json'"
  scp "${SSH_OPTS[@]}" "$DIST/latest.json" "$SERVER:$REMOTE_DIR/latest.json.tmp"
  ssh "${SSH_OPTS[@]}" "$SERVER" "mv -f '$REMOTE_DIR/latest.json.tmp' '$REMOTE_DIR/latest.json'"
  upload_page

  # Prune: keep the newest $KEEP_PER_TYPE of each artifact type, by build number.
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
REMOTE

  # Public check: HTTP 200 and sizes for every file, and the served latest.json matches.
  log "checking public URLs"
  check_url "$PUBLIC_BASE/latest.json"
  check_url "$PUBLIC_BASE/latest.json.sig"
  [[ $SKIP_ANDROID == 0 ]] && check_url "$PUBLIC_BASE/$APK_NAME" "$(size_of "$DIST/$APK_NAME")"
  [[ $SKIP_WINDOWS == 0 ]] && check_url "$PUBLIC_BASE/$SETUP_NAME" "$(size_of "$DIST/$SETUP_NAME")"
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
echo "  manifest dist/latest.json  sha256 $(sha256_of "$DIST/latest.json" | cut -c1-12)  signature dist/latest.json.sig (verified)"
echo "  changelog dist/changelog.json  (docs/changelog.json, ${TAG} entry)"
if [[ $DRY_RUN == 1 ]]; then
  echo "  pubspec.yaml restored to ${CUR_VERSION}+${CUR_BUILD}; docs/changelog.json restored"
else
  echo "  pubspec.yaml is now ${TAG} ($([[ $COMMITTED == 1 ]] && echo 'committed' || echo 'not committed'))"
  echo "  published to $PUBLIC_BASE/latest.json (download page: $PUBLIC_BASE/)"
fi
