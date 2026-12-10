# LingoX — Agent & Developer Guide

## 1. Project Overview
- **Goal**: Responsive English learning application supporting mobile and desktop layouts.
- **Tech Stack**:
  - **Frontend**: Flutter (`>=3.41.0`, Dart `>=3.11.0`) + **Forui (`^0.21.3`)** UI framework.
  - **Core / Storage**: Rust (`rust/lingox_core`) + `rusqlite` (bundled SQLite) + `flutter_rust_bridge` (`2.13.0`).
  - **Sync**: Optional PocketBase cloud sync (`lib/core/services/pocketbase_client.dart`, `pocketbase_sync_service.dart`; Settings -> `云同步`), using a unified owner-scoped `sync_items` collection with LWW conflict resolution, tombstones, and 5s debounced auto-sync. Default server: `https://pb.mushishixian.space` (Nginx HTTPS vhost -> PocketBase `127.0.0.1:8090`).
  - **External Integrations**: 
    - OpenAI-compatible AI endpoints (multi-profile configuration in Settings -> `AI 配置`).
    - MaiMemo Open API (`https://open.maimemo.com/open/api/v1/memo/...`) in Settings -> `墨墨 API`.

---

## 2. WSL + Windows Host Development Workflow
- **Code editing, Rust tests, and Dart static analysis** run in WSL (`/data/project/LingoX`):
  - Rust tests & lint: `cd /data/project/LingoX/rust && cargo test && cargo clippy --all-targets`
  - Flutter static analysis: `cd /data/project/LingoX && /usr/local/flutter/bin/flutter analyze`
- **Desktop runtime & Stateful Hot Reload** run natively on **Windows GPU (`C:\Data\LingoX`, `windows` target)**:
  - Why mirror to `C:\Data\LingoX` (`/mnt/c/Data/LingoX`):
    1. WSLg software GL (`llvmpipe`) is sluggish for `BackdropFilter` Gaussian blur, and WSLg hardware D3D12 triggers GPU crashes.
    2. Windows `flutter.bat` cannot create NTFS symlinks on `\\wsl.localhost\...` (9P share), but works natively on `C:\Data\LingoX`.
  - After editing code in `/data/project/LingoX`, sync to Windows NTFS and run with full Windows GPU acceleration + Hot Reload (`r` / `R`):
    ```bash
    rsync -a --delete --exclude=build --exclude=.dart_tool --exclude=rust/target --exclude=windows/flutter/ephemeral --exclude=linux/flutter/ephemeral /data/project/LingoX/ /mnt/c/Data/LingoX/
    ```
  - On Windows `cmd.exe`:
    ```bat
    cd /d C:\Data\LingoX && C:\Data\flutter\bin\flutter.bat pub get && C:\Data\flutter\bin\flutter.bat run -d windows
    ```
  - **Recommended one-command flow:** `tools/dev_windows.sh start|stop|attach|reload|restart|sync`. `start` mirrors the tree, runs `flutter run -d windows` in tmux session `lingox`, and a `sync` window watches WSL edits (hot reload for `lib/`/`assets/`, full relaunch for `pubspec.yaml`/`windows/`). Use `attach` to view it; the flutter log is at `/tmp/lingox_flutter_win.log`.
- The flutter_tts Windows plugin needs nuget.exe on PATH at build time: it lives in C:\Data\tools (tools/dev_windows.sh adds it to PATH; add it for release builds too: `set PATH=C:\Data\tools;%PATH%`).
- **Optional Web Preview** (fallback only):
  - `flutter run -d web-server --web-hostname 0.0.0.0 --web-port 18080`
  - Web builds cannot load native SQLite (`localStorage` is used instead) and require `tools/maimemo_dev_proxy.py` (`localhost:18081`) to bypass browser CORS for MaiMemo API.

---

## 3. Architecture & Module Conventions
- **铁则：所有新增或修改的功能都必须同时考虑手机端**，不允许只做桌面交互。
  - 任何交互先想清楚 `LxScope.of(context).compact` 下怎么操作：桌面右键菜单 = 手机长按，桌面 hover 提示 = 手机点按/底部弹层，桌面多列布局 = 手机单列。
  - 操作弹层统一走 `showLxSheet`（手机底部 sheet、桌面对话框），不要直接用 `showFDialog`、`showMenu` 等只适配桌面的 API。
  - 手机端触屏目标 >= 40px，文字不小于 12px；主操作放在页面头部下方一排，次要操作收进 header 图标或 sheet。
  - 改完必须同时检查手机预览（`tools/dev_windows.sh` 的窗口或 `flutter run -d web-server`）下能否操作，不能只看桌面。
- **Responsive Shell** (`lib/app/app.dart`, `lib/app/responsive_shell.dart`):
  - Breakpoint `768.0` (or phone preview): `< 768` = touch theme (`buildLingoTheme(..., touch: true)`) + floating labelled bottom nav, no global header; `>= 768` = desktop theme + 240px sidebar.
- **UI Design System** (`lib/core/ui/tokens.dart`, `lib/core/ui/components.dart`):
  - Colors only via `LxColors.of(context)` (light/dark/glass + accent from `settings.themeColor`: `indigo` default, `blue`, `slate`, `zinc`); spacing/radii via `LxSpace` / `LxRadius`. No hard-coded `Color(0x…)` in pages.
  - Phone vs desktop via `LxScope.of(context).compact`. Every page starts with `LxPageHeader`; use `LxCard`, `LxChip`/`LxChipBar` (scrolls on phone), `LxSegmented`, `LxStatRow`, `LxEmptyState`, `LxIconAction`, `showLxSheet` (bottom sheet on phone, dialog on desktop).
  - Phone rules: touch targets >= 40px, no text < 12px, one row of primary controls under the header, secondary actions in header icons or sheets, primary CTA = full-width 48px button.
  - Screenshot review: `test/screenshots/run.sh <out_dir>` renders all tabs x {light,dark,glass} x {phone,desktop} + a component gallery (`SCREENSHOT_FILTER=tab2` to narrow).
  - Theme: `buildLingoTheme(...)` in `lib/app/app.dart` is memoized per (themeMode, themeColor, brightness, touch, fontFamily). forui's `FTheme` is implicitly animated, so a fresh `FThemeData` on every rebuild re-runs a 200ms lerp that rebuilds the whole app each frame. Any new setting that affects the theme must be added to the cache key.
  - UI font: `AppSettings.fontFamily` (installed system font name, '' = Inter + CJK fallback). It is device-local (excluded from `toSyncJson`, kept by `mergeFromSyncJson`). Desktop-only: `lxFontPickerSupported()` hides the picker and ignores the saved font on Android/iOS (mobile Flutter can't resolve system fonts by name). Presets per platform live in `lib/core/ui/font_options.dart`; picker in Settings -> 通用外观 -> 界面字体.
  - Smooth scrolling: `AppSettings.smoothScroll` (device-local like `fontFamily`, desktop-only via `lxSmoothScrollSupported()`). `main.dart` must use `LxBinding.ensureInitialized()` (lib/core/ui/smooth_scroll.dart): it intercepts mouse-wheel `PointerScrollEvent`s and replays them eased over frames, so every scroll view is smoothed. Don't add per-widget wheel handling.
  - Copyable text: wrap content blocks (card bodies, chat bubbles, results) in `LxSelectable` from lib/core/ui/selectable.dart, and buttons/action rows inside them in `LxNoSelect`. Never wrap a whole page or a tappable/long-pressable row (selection's long-press would fight the row's action); keep action rows outside the selectable where possible.
  - Android: build with `/usr/local/flutter/bin/flutter build apk --release` in WSL (SDK at ~/android-sdk, set via `flutter config --android-sdk`). applicationId `com.lingox.lingox`; release is still signed with the debug key (android/app/build.gradle.kts). The main manifest declares INTERNET (release builds need it) and allows cleartext HTTP for user-configured endpoints. On Android/iOS the kv store lives in the app support dir (`initKvStore()` in main.dart, via path_provider), because mobile apps have no usable home directory; desktop keeps ~/.lingox.
  - Keep `forui 0.21.3` API conventions (`typography.md`, `FCircularProgressSizeVariant.sm`, `FTextFieldControl.managed(...)`, `FTabs(expands: false, ...)`).
- **AI Conversation** (`lib/features/ai_chat/ai_chat_page.dart`):
  - Left/right chat bubble layout.
  - Input composer includes **纠正 / 润色**, **表达评估**, and **帮我接话** assistants.
  - Supports injecting MaiMemo today words (`get_today_items`) and sticking words (`query_study_records` with `tags: 'STICKING'`) into the AI prompt, plus syncing saved words + example sentences back to MaiMemo.
- **AI Query / AI查询** (`lib/features/ai_query/`, tab index `LxTabs.query`):
  - Types: built-in `kBuiltInAiQueryModes` (查词 / 语法 / 纠错 / 自由问) + user templates. The user never picks a type: `AiClient.query` lists every type (id, name, `hint` = 适用场景) in the system prompt, the AI returns `"type"` with its answer, and the record stores that `modeId` (unknown -> `free`, else first). Built-in prompts are overridable via `AppSettings.aiQueryPromptOverrides`; custom types in `AppSettings.aiQueryCustomModes` (both synced). The JSON output contract (`type`, `answer` + 1-3 `cards`) is appended by `AiClient.query` and is not user-editable.
  - Answers can be saved whole or per suggested card as StudyCards (`source: 'query'`); history is local-only (`listAiQueries`/`saveAiQuery`, kv `lingox_ai_queries_v1`, max 300, not cloud-synced).
- **Settings sync & secrets**: AI keys (`aiApiKey`, `aiProfiles[].apiKey`) and `maimemoToken` are synced with the other settings, but an EMPTY key never overwrites a set one (`AppSettings.fillSecretsFrom`, used by `mergeFromSyncJson`, by the repository when local settings win, and by `PocketBaseSyncService` before uploading newer local settings). Reason: a fresh device (e.g. a new phone install) that changed any setting used to upload key-less settings and wipe the keys everywhere. Settings page text fields refresh from synced values (`_refreshSrsFields`) and must keep doing so, or saving stale empty fields would wipe keys again.
- **Card Review / 卡片复习** (own tab 卡片复习 = `LxTabs.review`, `lib/features/review/review_page.dart`; `lib/features/cards/card_review_view.dart`, `card_editor_page.dart`):
  - FSRS-6 in `lib/core/srs/fsrs.dart`, a port of py-fsrs 6 verified against its output (`test/fixtures/fsrs_expected.json`, `test/fsrs_test.dart`). Daily queue (learning -> reviews -> new, daily limits, day starts at `srsDayStartHour`) in `lib/core/srs/review_queue.dart`. Settings: `AppSettings.srs*` (synced), Settings -> 卡片复习.
  - State lives on the card: `StudyCard.srs` (`CardSchedule`, null = new) + `StudyCard.reviewLogs` (max 100 per card), so it rides the existing `study_card` cloud-sync item (no new PocketBase entity type). Write it ONLY via `saveCardReview` / `undoCardReview` / `resetCardSchedule`: they bump the sync timestamp but not `updatedAt` or the Anki status. On sync pull, review logs are unioned by id and the Anki note is marked dirty only when the content changed.
  - Anki coexists: Anki sync uploads content only; LingoX and Anki keep separate review progress.
  - Card front/back are Markdown: render with `LxMarkdown`, previews with `markdownToPlainText`, Anki fields/TSV with `markdownToAnkiHtml` (`lib/core/ui/markdown_view.dart`; single newlines are line breaks; raw HTML is escaped). Edit cards only through `openCardEditor` (full-screen page).
  - Word/phrase cards from every creator (capture, 墨墨错词， AI对话收词， AI查询， practice modules) are built by `buildWordCardDraft` (`lib/core/cards/word_card_draft.dart`: phonetic/inflection/countability → senses → confusables (+ 易混组 tip, irregular forms, exact-phrase meaning from `DictEntry.resources`) → header lines → examples (blockquote format, context > AI > dictionary, max 2) → mnemonics/note → extra lines) and saved via `addWordCard`; do not hand-assemble front/back at call sites. The word detail (`DictEntryView`) also renders those resources in full: 易混词 groups (starter + LanguageTool + Lexkite sets; per-word examples, notes, tips), phrases and irregular-verb info, indexed by headword in `WordResourcesIndex` (`lib/core/dictionary/word_resources.dart`) and attached by `OfflineDictionary` at lookup (index loads in the background after the TSV indexes, so lookups never block on it). `dict_extras.tsv` confusables come from LanguageTool core + extended (both words in ECDICT top-20k) + homophone lists (sts10 Wiktionary pairs, pimentel), capped at 3 per word (tools/build_dict_extras.py). Practice quiz fronts pass `frontQuestion`, module notes pass header/extra lines. The four rating buttons are the shared `LxRatingButton` (`lib/core/ui/rating_button.dart`), used by card review (with interval sublabels) and the 墨墨单词 page.
- Tab indexes: always use `LxTabs` (`lib/core/state/app_controller.dart`), never literal numbers. After adding StudyCards anywhere, call `controller.notifyCardsChanged()` so 卡片整理 refreshes (don't bump `dataVersion`, that reloads every page).
- **划词翻译 / Capture** (`lib/features/capture/`; settings tab 划词翻译 in `settings_page.dart`):
  - Windows: global hotkeys (`RegisterHotKey`) on the `lingox/capture` MethodChannel in `windows/runner/flutter_window.cpp`, wrapped by `lib/core/platform/capture_channel.dart` (accelerator helpers there too: `formatAccelerator`, `acceleratorFromKeyEvent`, `displayAccelerator`). `captureSelection` sends Ctrl+C to the foreground app and restores the clipboard text; `enterPopup`/`exitPopup({show})` turn the MAIN window into a topmost popup near the cursor and back (placement and previous foreground app restored). `CaptureService` (`controller.capture`) owns hotkeys and popup state; `CaptureHost` in `lib/app/app.dart` keeps the shell mounted (Offstage) while the popup shows. Call `capture.suspendHotkeys()`/`resumeHotkeys()` around any UI that records a shortcut.
  - Android: `CaptureActivity` (PROCESS_TEXT, "LingoX 翻译", translucent, own engine, Dart entry `captureMain` in `lib/main.dart`). The popup engine must NEVER write the kv store or repository (two engines → the main app would overwrite it): 加入卡片 appends to `capture_inbox.json`, which the main app imports on start and resume (`importCaptureInbox`).
  - UI `CapturePopup` + AI `AiClient.captureTranslate` (JSON: translation, isTerm, phonetic, senses, exampleEn/exampleZh, note); cards via `captureCardDraft`, source `'capture'` (label 划词翻译). Hotkeys/position/clipboard/close-on-blur settings (`captureHotkey`, `captureClipboardHotkey`, `captureInputHotkey`, `capturePosition`, `captureRestoreClipboard`, `captureCloseOnBlur`) are device-local; `captureTarget`/`captureShowDetails`/`captureAutoCopy` sync.
- **Translation Practice** (`lib/features/translation/translation_page.dart`, `lib/features/translation/translation_diff.dart`):
  - Modeled after `/data/project/PolyKoto` Writing -> Translation (`TaskCard` + `WritingEditor` + `CorrectionPanel` + `CorrectionIssues` + searchable `History`).
  - Default direction is **fixed to `zh2en` (中译英)** and only changes when manually toggled.
  - Every correction persists `correctedText`, `feedback` (总评), `issues`, and per-issue `WritingQa` (`question`, `answer`, `typingAnswer`) for future **Anki** export.
  - Do **not** add a built-in "加入卡片" button to `CorrectionIssues` (reserved for Anki integration).
- **MaiMemo / 墨墨**: the token in Settings (synced; see the secrets rule above) drives the AI对话 picker (today/sticking/upcoming words, collected words + examples synced back), 卡片整理 （墨墨今日错词 → cards via `addMaiMemoMistakeCards`, 加入墨墨 batch, per-word 墨墨 status badges), AI查询 own-notes mnemonics, and the Settings plan card plus sticking sync (`fetchAllStickingWords` → repository `maimemo_sticking`, cloud-synced). The 英语练习 墨墨单词/墨墨顽固词 pages (`MaiMemoWordsPage`, session-only ratings that never write back — there is no API for it) read today's planned 墨墨 queue live (`getTodayItems` limit 1000 due pool sliced to the first `getStudyProgress.total` by queue order — the daily cap; 全部今日/待复习/今日错词 chips, unfinished first in session order) and the local sticking list; the sticking page adds triage (全部/只练弱词/停车场 chips, sort by 下次复习/学习次数/最近反馈） with parked vocIds in the `maimemo_parked` collection (schema v7), cloud-synced like the sticking list itself via the `maimemo_parked` sync entity (unparking tombstones). Dictionary misses (loanwords like cheongsam) show an AI完善/AI助记 action row in review and the word sheet instead of a bare 词典未收录： AI完善 (`AiClient.enrichWord`) generates the detail categories (rendered by `AiWordInfoSections` with an AI 生成 badge on every block, in `DictEntryView` and in the miss panel), AI助记 (`generateMnemonic`) appends memory hooks separately; both persist in the cloud-synced `word_ai_info` collection/entity (schema v8) keyed by normalized word, the detail badges 墨墨顽固词 from the synced sticking list, and 加入卡片 on a dictionary miss builds the card from the stored AI senses/examples. The old session-only AI补释义 fallback is gone. The old 墨墨背词 page was replaced by the 卡片复习 tab; the local VocabWord list is kept in storage/sync but has no UI.
- **Anki Sync** (`lib/core/services/anki_connect_client.dart`, `anki_sync_service.dart`, `anki_fields.dart`; UI in Settings -> `Anki 同步` and Cards page):
  - Desktop only (`AnkiConnectClient.isSupportedPlatform`); talks to the AnkiConnect add-on (`2055492159`, `http://127.0.0.1:8765`, API v6, batched via `multi` with `version: 6` per sub-action).
  - One-way LingoX -> Anki. `ankiNoteId == null` -> addNote; has id and not `synced` -> updateNote (recreated if `notesInfo` returns `{}`); deleting a card with `deleteInAnki` queues a tombstone (`lingox_anki_deletions_v1`) applied as `deleteNotes` on the next sync.
  - Field mapping: `AppSettings.ankiModelFields` + `ankiFieldMap` (Anki field -> column key from `kAnkiColumns`); values are HTML-escaped with `\n` -> `<br>`. Use `setStudyCardAnkiState` (not `updateStudyCard`) to record sync results so cards aren't re-marked dirty.
  - Tests use `LocalFallbackRepository.inMemory()` + a `MockClient` fake AnkiConnect (`test/anki_sync_test.dart`).
- **MaiMemo API Constraints**:
  - `open.maimemo.com` does **not** expose any endpoint to modify word familiarity or submit review ratings; only `add_words` and `advance_study` can mutate study state.
  - Respect rate limits: 20 req/10s, 40 req/60s.
  - **Security**: Never commit real MaiMemo tokens, AI API keys, or PocketBase passwords/tokens into the repository. For single-user PocketBase deployments, lock the `users` collection `Create rule` in the admin UI (`/_/`) after account setup to disable public registration.

---

## 4. Releasing an update
- **Full guide: [docs/RELEASING.md](docs/RELEASING.md)** — read it before touching versioning, signing, the installer, the update server or `lib/core/update/`.
- **Command** (WSL): `tools/release.sh <version> [notes-file]` (always `--dry-run` first). The app compares build numbers; the script bumps the build.
- **Keys** live in `~/.lingox-keys` (never commit or print them; back them up). Losing the Android key forces every user to reinstall.
- **Server**: `ubuntu@43.153.142.217:/var/www/lingox/` (SSH key only) → `https://pb.mushishixian.space/lingox/`, next to PocketBase.
- **Windows installer AppId** in `windows/installer/lingox.iss` must never change.

## 5. Testing: test what you changed
- **Pure UI / layout / styling changes: skip tests.** If a change only adjusts page UI, layout, spacing, colors, or copy without touching core functionality (storage, sync, SRS/FSRS, AI/TTS services, Anki/MaiMemo, capture), do NOT run `flutter test` or add/update widget tests; only run `flutter analyze` on the edited files when needed.
Running the whole project's checks is slow here (the repo sits on the Windows drive; a full `flutter analyze` takes ~2 min and the full `flutter test` ~45 s), so **verify only the code you modified**. Subagents follow the same rule.
- **Analyze** only the files or folders you changed: `flutter analyze lib/features/practice/phrases test/phrases`, not a bare `flutter analyze`.
- **Test** only the tests that cover your change: your feature's test folder or files, plus tests of shared code you touched directly (e.g. changing `lib/core/storage/` also runs the persistence and sync tests). Example: `flutter test test/phrases test/english_practice_page_test.dart`.
- **Run each check once** at the end, and once more after a fix. No full-suite runs "to be safe", no background monitors or wait loops.
- **Add or update tests** for the behaviour you changed, in the matching `test/` folder; that is what gets run.
- **Parallel work:** when several agents edit the repo at once, a compile error in another agent's files is not yours; don't wait on it or fix it, and keep to your own paths.
- **Before a release** (`tools/release.sh`), the person releasing decides whether a wider run is needed.
