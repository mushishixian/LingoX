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
                                                      └─ LingoX-0.2.0+2-setup.exe   (immutable)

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

From WSL, in the repo root:

```bash
# 1. write release notes (Markdown, Chinese, shown in the update dialog)
cat > /tmp/notes.md <<'EOF'
- 新增：……
- 修复：……
EOF

# 2. always dry-run first: builds + signs everything, uploads nothing, restores pubspec.yaml
tools/release.sh 0.2.0 /tmp/notes.md --dry-run

# 3. publish for real
tools/release.sh 0.2.0 /tmp/notes.md

# 4. commit the version bump the script left in pubspec.yaml
git add pubspec.yaml && git commit -m "chore: release 0.2.0"
```

- `<version>` is semver `X.Y.Z` and must be greater than the current one. The **build number** (after `+` in `pubspec.yaml`) is incremented automatically — the app compares **build numbers**, never version strings.
- Flags: `--dry-run`, `--skip-windows`, `--skip-android` (the skipped platform is left out of `latest.json`; apps on that platform then simply see no update).
- Artifacts land in `dist/` (gitignored). A full run takes ~10 minutes (APK ~5 min, Windows ~4 min).
- What the script does, in order: preflight (keys, ISCC, SSH, version check) → bump `pubspec.yaml` (CRLF kept) → release APK → rsync to the `C:\Data\LingoX` mirror and Windows release build → Inno Setup installer → `latest.json` (sha256, size, notes, `published`) → sign → verify its own signature → upload installers, then `.sig`, then `latest.json` last (temp name + `mv`, so clients never see a half-published release) → upload the download page (`index.html` via temp name + `mv`, `lingox_logo.png`) → prune to the newest 3 of each artifact → check the public URLs return 200, the remote `latest.json` matches, and `/lingox/` serves the local `index.html`.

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
