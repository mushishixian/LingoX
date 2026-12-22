# Releasing LingoX updates

How LingoX updates itself online (Android and Windows), and how to publish a new version. Read this before touching versioning, signing, the installer, the update server or `lib/core/update/`.

## 1. Overview

```
 developer machine (WSL)                          VPS 43.153.142.217 (also runs PocketBase)
 ───────────────────────                          ─────────────────────────────────────────
 tools/release.sh 0.2.0 notes.md                  nginx: https://pb.mushishixian.space/lingox/
   ├─ flutter build apk --release (release key)    └─ /var/www/lingox/
   ├─ Windows release build + Inno Setup              ├─ latest.json        (no-cache)
   ├─ latest.json  ── signed (Ed25519) ──▶            ├─ latest.json.sig    (no-cache)
   └─ rsync/ssh upload ─────────────────────▶         ├─ LingoX-0.2.0+2.apk         (immutable)
                                                      ├─ LingoX-0.2.0+2-setup.exe   (immutable)
                                                      ├─ changelog.json     (no-cache, 更新日志)
                                                      ├─ index.html + lingox_logo.png (download page)
                                                      └─ tts/  offline voice models (see §9)

 app (Android / Windows)
   startup (≤ every 12 h) or 设置 → 本地数据 → 关于 LingoX → 检查更新
   → GET latest.json + latest.json.sig → verify signature → build > mine?
   → download artifact → verify sha256 + size → install
```

- **Android**: downloads the APK into the app cache, then opens the system installer (the user taps 安装 once). Android itself also refuses an APK signed with a different key.
- **Windows**: downloads `…-setup.exe` to `%TEMP%\LingoX-updates\`, runs it silently (`/SILENT /SUPPRESSMSGBOXES /NORESTART /CLOSEAPPLICATIONS`) and exits; the installer updates `%LOCALAPPDATA%\Programs\LingoX` and relaunches the app. No admin/UAC prompt (per-user install).
- **Download page**: https://pb.mushishixian.space/lingox/ (source `tools/download_page/index.html` + `lingox_logo.png`). A static page for manual downloads: it reads `latest.json` and offers the Android and Windows files with their SHA-256. `release.sh` uploads it on every release; for page-only changes see §2.
- User data is never touched by updates: Windows keeps it in `%USERPROFILE%\.lingox`, Android in the app's private storage.
- Other platforms (web, Linux, iOS) show only the version, no update UI.

## 2. Publishing a version

### Rules for agents
- **Release only when the user explicitly asks** ("release", "commit rebuild release", …). A finished feature is not a request to release.
- **Never push** unless asked. Committing is fine when the user's request includes "commit".
- A release request by itself does not require a full test run; do not run the full suite just to release. Publish directly unless the user explicitly asks for tests.
- Never print, copy or commit anything from `~/.lingox-keys/`.
- The user often commits their own work before asking for a release. Start with `git status` and `git log`, and only commit what is still uncommitted.
- **Keep agent-run releases watchable**: run `tools/release.sh` in a tmux session (e.g. `lingox-release`) so the live progress bar is actually visible, tell the user the attach command (`tmux attach -t lingox-release`), and post milestone snapshots in chat (preflight / building / uploading / checking). Background tool output only reaches the chat after the command ends, so redirecting a whole release to a log and going silent leaves the user with a frozen screen for minutes — think about the person watching.

### Checklist (what "commit rebuild release" means)

```bash
cd /mnt/d/Project/LingoX

# 1. Commit what is still uncommitted (skip if the tree is clean). End the message
#    with the Co-Authored-By line the session asks for.
git status --short
git add <files> && git commit -m "..."

# 2. Release notes (see "Release notes" below), outside the repo.
cat > /tmp/notes-0.1.14.md <<'NOTES'
- 新增：……
- 优化：……
- 修复：……
NOTES

# 3. Publish in a watchable tmux session so the progress bar stays live
#    (one-command mode: omitting version auto-bumps patch, stops/restarts dev app, and commits pubspec/changelog).
#    Takes ~10 min. Tell the user: tmux attach -t lingox-release
tmux new-session -d -s lingox-release "bash tools/release.sh /tmp/notes-0.1.14.md 2>&1 | tee /tmp/release.log"
tail -12 /tmp/release.log      # the "release summary" block must be there
```

- **Version**: the next patch version unless the user says otherwise. Read `version:` in `pubspec.yaml` (`0.1.13+14` → release `0.1.14`). `<version>` is semver `X.Y.Z` and must be greater than the current one. The **build number** (after `+`) is incremented by the script. The app compares **build numbers**, never version strings.
- Flags: `--dry-run` (builds and signs everything, uploads nothing, restores `pubspec.yaml`), `--skip-windows`, `--skip-android` (the skipped platform is left out of `latest.json`; apps on that platform then see no update).
- Artifacts land in `dist/` (gitignored). APK ~5 min, Windows ~4 min.
- **Success** = exit code 0 and a final `=== LingoX <v>+<b> release summary ===` block listing the APK, the setup.exe, `latest.json` (signature verified) and the changelog entry. Before that block, the log shows `200` for every public URL and "served latest.json matches local". Report the summary (versions, sizes) to the user.
- What the script does, in order:
  1. Preflight: keys, ISCC, SSH, and a check that the version is newer than the one in `pubspec.yaml`.
  2. Bump `pubspec.yaml` (CRLF kept) and add the release to `docs/changelog.json` via `tools/update_changelog.py`.
  3. Build the release APK.
  4. rsync to the `C:\Data\LingoX` mirror, run the Windows release build, and build the Inno Setup installer.
  5. Write `latest.json` (sha256, size, notes, `published`), sign it and verify its own signature.
  6. Upload the installers, then `.sig`, `changelog.json`, and `latest.json` last. The `.json` files go up under a temp name and are then moved, so clients never see a half-published release.
  7. Upload the download page.
  8. Prune to the newest 3 of each artifact type. Only `LingoX-*.apk` and `LingoX-*-setup.exe` are pruned; `tts/` is never touched.
  9. Check that the public URLs return 200 and that the served `latest.json`, `changelog.json` and page match the local copies.

### Release notes
- Markdown bullets in Chinese, user-facing, one change per line, each starting with a category prefix: `- 新增：…`, `- 优化：…` or `- 修复：…` (改进 and 修正 are also accepted). The update dialog and the 更新日志 page group lines by these prefixes (`lib/core/update/release_notes.dart`).
- Describe what the user notices, not the code: "修复：Windows 上使用离线语音时程序崩溃", not "preload onnxruntime.dll".
- Cover every user-visible change since the last release: `git log --oneline <last "chore: release" commit>..HEAD`. Changes committed after the last release but never released belong in the next notes.
- An empty or missing notes file publishes "- 常规更新".
- The same text goes into `latest.json` (the update dialog) and `docs/changelog.json` (the 更新日志 page). `changelog.json` is also uploaded as `/lingox/changelog.json`; the app falls back to its bundled copy.

### Rebuilding the dev app
The user keeps a Windows dev build running from the `C:\Data\LingoX` mirror. After a release, or after any native change (a new plugin, `windows/runner/*`, new assets), do a full restart:

```bash
tools/dev_windows.sh stop
: > /tmp/lingox_flutter_win.log          # truncate first, or you will grep the old run's output
tools/dev_windows.sh start               # backgrounds `flutter run -d windows`
# wait until the log has "Flutter run key commands." (or an error / BUILD FAILED)
```

For Dart-only changes `tools/dev_windows.sh restart` (hot restart) is enough; look for "Restarted application" in the log. Don't screenshot or click the user's desktop to check the app; ask the user to try it.

### Changing only the download page
Edit `tools/download_page/index.html` (single file, inline CSS/JS, no external resources; keep it under ~15 KB), then:

```bash
tools/release.sh --page-only --dry-run   # SSH check only, uploads nothing
tools/release.sh --page-only             # upload index.html + lingox_logo.png, check the public URL
```

No build, no version bump, `latest.json` untouched. The page is also uploaded by every full release (after `latest.json`).

### Forcing an update
`latest.json` may contain `"minSupportedBuild": N`. Apps with a build below `N` get the dialog without 稍后. `release.sh` doesn't set it; edit `dist/latest.json` before publishing only if a release must be mandatory (then re-sign — easiest is to add support for it to the script).

## 3. `latest.json` format

```json
{
  "version": "0.2.0",
  "build": 2,
  "published": "2026-12-07T12:00:00+08:00",
  "notes": "- 新增 …\n- 修复 …",
  "minSupportedBuild": 1,
  "android": {"url": "https://pb.mushishixian.space/lingox/LingoX-0.2.0+2.apk", "sha256": "<hex>", "size": 62959222},
  "windows": {"url": "https://pb.mushishixian.space/lingox/LingoX-0.2.0+2-setup.exe", "sha256": "<hex>", "size": 14709200}
}
```

`latest.json.sig` is the base64 Ed25519 signature over the **exact bytes** of `latest.json` (never reformat the file after signing):

```bash
openssl pkeyutl -sign -inkey ~/.lingox-keys/update_ed25519.pem -rawin -in latest.json | base64 -w0 > latest.json.sig
```

The public key (raw 32 bytes, base64) `lqeg04Ws0lptDpzvv8ENYTnDQRcjXrXFtGLWY0NCGnQ=` is embedded in `lib/core/update/update_service.dart` and in `tools/release.sh`.

## 4. Keys — back them up

All keys live in `~/.lingox-keys/` on the WSL developer machine (mode 700/600). They are **never** committed (`.gitignore` covers `key.properties`, `*.jks`, `*.keystore`, `*.pem`) and must never be printed in logs or chats.

| File | Purpose | If lost |
|---|---|---|
| `lingox-release.jks` + `key.properties` | Signs the Android APK (alias `lingox`). | Android refuses every future update; all users must uninstall and reinstall. |
| `update_ed25519.pem` | Signs `latest.json`. | Installed apps reject every new `latest.json`; users must install a new build (with a new embedded key) manually. |

- **Copy `~/.lingox-keys` somewhere safe off this machine** (password manager / encrypted USB).
- `android/app/build.gradle.kts` reads the signing properties from `$LINGOX_KEY_PROPERTIES` or `~/.lingox-keys/key.properties`; without them it falls back to the debug key, so other machines can still build (but those APKs cannot update a release install).
- One-time migration: APKs built before 2026-12-07 were signed with the Flutter debug key. The first release-key APK must be installed manually after uninstalling the old app (Android won't update across keys).

## 5. Update server (VPS)

- SSH: `ssh ubuntu@43.153.142.217` — **key-only** (password login is disabled). Access works from a machine whose public key is in the server's `~/.ssh/authorized_keys`; `ubuntu` has passwordless sudo.
- Files: `/var/www/lingox/` (owned by `ubuntu`, so uploads need no sudo): `latest.json*`, the artifacts, and the download page `index.html` + `lingox_logo.png` (both from `tools/download_page/`).
- nginx: `/etc/nginx/conf.d/pb.conf`, inside the `443` server block for `pb.mushishixian.space`:
  ```nginx
  location ^~ /lingox/ {
      alias /var/www/lingox/;
      autoindex off;
      location ~ \.(json|xml)$ { add_header Cache-Control "no-cache"; }
      location ~ \.(apk|exe|zip)$ { add_header Cache-Control "public, max-age=31536000, immutable"; }
  }
  ```
  Because artifacts are cached as immutable, **file names must contain the version** (the script does this). The rest of the site proxies to PocketBase on `127.0.0.1:8090` — don't break it; after any change run `sudo nginx -t && sudo systemctl reload nginx` and check `https://pb.mushishixian.space/api/health` returns 200.
- TLS: certbot (`certbot.timer`) renews the `pb.mushishixian.space` certificate.

## 6. Windows packaging

- Installer script: `windows/installer/lingox.iss` (Inno Setup 6). Per-user (`PrivilegesRequired=lowest`), installs to `{localappdata}\Programs\LingoX`, Start-menu shortcut, optional desktop icon, uninstaller, relaunches the app after a silent install (`[Run]` postinstall **without** `skipifsilent`).
- **Never change the `AppId`** (`28758E4C-E4E0-4033-977A-A30C7F2ED135`) — a new AppId installs a second copy instead of updating.
- Tools on the Windows host (installed per-user, no admin):
  - `C:\Data\tools\InnoSetup6\ISCC.exe` — installer compiler.
  - `C:\Data\tools\nuget.exe` — required on `PATH` when building Windows at all (the `flutter_tts` plugin fetches CppWinRT through NuGet). `tools/dev_windows.sh` and `tools/release.sh` add `C:\Data\tools` to `PATH`.
- **Windows Flutter SDK**: `C:\Data\flutter` must carry the fixed ANGLE (`41c0f6c4+`; currently Flutter beta 3.52.x / main). Flutter 3.50.x ships ANGLE `a8d74ca3`, which crashes the Windows app in `rx::StateManager11` with the two-engine capture popup (`flutter/flutter#197347`); `tools/release.sh` refuses that pin in preflight. See AGENT.md §2.
- The release build reuses the mirror `C:\Data\LingoX` and its `build\windows\x64` tree; the running dev app (`tools/dev_windows.sh`) normally doesn't block it. If the build fails with a locked file, stop the dev app (`tools/dev_windows.sh stop`) and retry.
- Installer UI is English only (the installed Inno Setup has no ChineseSimplified `.isl`); silent updates show only a progress window.

## 7. App side (code map)

| Path | Role |
|---|---|
| `lib/core/update/update_service.dart` | Check (fetch, verify signature, compare build), download with progress, sha256/size check, install per platform; base URL + public key constants. |
| `lib/core/update/update_manifest.dart` | `latest.json` model. |
| `lib/core/update/update_sheet.dart` | Update dialog (notes, progress, 稍后 / 立即更新 / 取消). |
| `lib/core/update/update_files*.dart` | dart:io seam (conditional import) for downloads, process start, exit. |
| `lib/core/state/app_controller.dart` | `update` service, `checkForUpdatesOnStartup` (12 h throttle via `AppSettings.lastUpdateCheck`). |
| `lib/main.dart` | Starts the startup check 5 s after launch. |
| `lib/app/responsive_shell.dart` | Toast "发现新版本" with 查看 → dialog. |
| `lib/features/settings/settings_page.dart` | 本地数据 → 关于 LingoX: version, 自动检查更新, 检查更新. |
| `tools/download_page/index.html` | Public download page at `/lingox/` (no CDN, no fonts). Fetches `latest.json` (`cache: 'no-store'`), shows the Android/Windows cards (platform-first by user agent), SHA-256 click-to-copy, minimal Markdown notes (escaped, never raw HTML), install tips. Logo: `lingox_logo.png` (copy of `assets/brand/lingox_logo.png`). |
| `tools/release.sh` | Build, sign and publish a release; `--page-only` uploads just the page. |
| `android/.../MainActivity.kt` | Channel `lingox/update` → `installApk({path})` → `started` / `needsPermission`. |
| `android/app/src/main/AndroidManifest.xml`, `res/xml/update_file_paths.xml` | `REQUEST_INSTALL_PACKAGES`, FileProvider `${applicationId}.update.fileprovider` (cache `updates/`). |

Settings `autoCheckUpdates` and `lastUpdateCheck` are device-local (not synced).

## 8. Troubleshooting

| Symptom | Cause / fix |
|---|---|
| 检查更新 → 更新信息校验失败 | `latest.json` was edited after signing, or signed with another key. Re-run the release (or re-sign) — never hand-edit the published file. |
| 已是最新版本 although you just published | The app compares **build numbers**: the published build must be higher than the installed one. A debug/dev install has build `1`. |
| Android: 请允许 LingoX 安装应用 | Android 8+ needs "install unknown apps" for LingoX; the app opens the settings page — enable it, return, tap 立即更新 again. |
| Android: "App not installed" / package conflict | The installed APK was signed with a different key (e.g. the old debug-key build). Uninstall once, install the new APK manually. |
| `release.sh` preflight: SSH failed | This machine's key isn't in the server's `authorized_keys`, or the VPS is down. `ssh -o BatchMode=yes ubuntu@43.153.142.217 true` to test. |
| Windows build: `nuget.exe not found` | `C:\Data\tools` not on `PATH` for that command; use the scripts or `set PATH=C:\Data\tools;%PATH%` first. |
| Windows build: file in use | Stop the dev app (`tools/dev_windows.sh stop`) and retry. |
| Update downloads but won't install on Windows | Check `%TEMP%\LingoX-updates\`; run the setup manually to see the Inno Setup error. |
| `/lingox/` returns 404 | nginx block missing or `/var/www/lingox` permissions changed — see §5. |
| `release.sh`: "version X is not newer than the pubspec version Y" | Pick a higher version. If Y is a release that was never published, an earlier run failed after bumping `pubspec.yaml`: check `git diff pubspec.yaml` and the server's `latest.json` before choosing. |
| Full test run fails only in `update_changelog_test` / `update_history_test` | They read the real `docs/changelog.json`. Keep them independent of which release is newest. |
| Windows: the app crashes the first time an offline voice speaks | Windows' own, older `System32\onnxruntime.dll` got into the process. `PreloadBundledOnnxRuntime` in `windows/runner/main.cpp` loads the bundled copy first: keep it, and keep `onnxruntime.dll` + `sherpa-onnx-c-api.dll` next to `lingox.exe` in the installer. To check, run `(Get-Process lingox).Modules \| ? ModuleName -like 'onnx*'` in PowerShell: it must show the app folder and version 1.28+. |
| APK much bigger than expected | Universal APKs ship native libraries (`sherpa-onnx` and ONNX Runtime, ~20–32 MB per ABI) for every Android ABI. `tools/release.sh` passes `--target-platform android-arm64` by default to keep only 64-bit ARM. |

## 9. Offline voice models (`/lingox/tts/`)

The offline voices (设置 → 本地数据 → 离线语音) download their models from the same server. The models are **not** part of a release: they only change when the bundled manifest changes.

- Server: `/var/www/lingox/tts/` → `https://pb.mushishixian.space/lingox/tts/<file>.zip`. nginx serves Range requests, so downloads can resume.
- Files today:
  - `kokoro-v1_0-int8-r2.zip` (Android, 127 MB)
  - `kokoro-v1_0-fp32-r2.zip` (Windows, 339 MB)
  - `kitten-nano-v0_8-int8-r2.zip` (both platforms, 34 MB)
  - The older names without `-r2` are still on the server for builds before 0.1.14; delete them once nobody runs those.
- Each is a flat zip: `model.onnx`, `voices.bin`, `tokens.txt`, `espeak-ng-data/`, `lexicon-us.txt` (Kokoro also has `lexicon-gb.txt`) and `LICENSE` (Apache-2.0). The `-r2` packages are the first with `espeak-ng-data/`; the engine refuses a model folder without it.
- **The speech engine is pinned to sherpa-onnx 1.13.8** (`pubspec.yaml`). 2.0.0 removed espeak-ng, which reads every word the lexicons lack (names, brands, typos); with 2.x those words are dropped or the sentence falls back to the system voice. Don't upgrade sherpa-onnx without solving that. espeak-ng is GPL-3.0 and is compiled into the sherpa-onnx library the app ships; the owner accepted that LingoX is distributed under GPL-compatible terms (2026-12-08).
- espeak-ng voice names: `en-us` for American, `en` for British. `en-gb` does not exist in the packaged data and makes every sentence silent.
- The bundled manifest `assets/tts/tts_models.json` lists, per platform, the file name, size, sha256 and installed size. The app refuses a file whose sha256 differs, so **a zip on the server must never change under the same name**.

To add or change a model:
1. Edit `tools/package_tts_models.py` (its sources are the sherpa-onnx `tts-models` GitHub release), then run it. It writes the zips to `dist/tts-models/` and regenerates `assets/tts/tts_models.json`.
2. Upload under the new names and verify:
   ```bash
   rsync -a --partial -e "ssh -o BatchMode=yes" dist/tts-models/<new>.zip ubuntu@43.153.142.217:/var/www/lingox/tts/
   ssh ubuntu@43.153.142.217 sha256sum /var/www/lingox/tts/<new>.zip   # must equal the manifest
   curl -sI https://pb.mushishixian.space/lingox/tts/<new>.zip          # 200, Accept-Ranges: bytes
   ```
3. Commit the manifest and release the app as usual. Keep the old zips on the server until no supported build references them.
