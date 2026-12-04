# LingoX — Agent & Developer Guide

## 1. Project Overview
- **Goal**: Responsive English learning application supporting mobile and desktop layouts.
- **Tech Stack**:
  - **Frontend**: Flutter (`>=3.41.0`, Dart `>=3.11.0`) + **Forui (`^0.21.3`)** UI framework.
  - **Core / Storage**: Rust (`rust/lingox_core`) + `rusqlite` (bundled SQLite) + `flutter_rust_bridge` (`2.13.0`).
  - **Sync**: Local-only persistence (cloud sync intentionally omitted for now).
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
- **Optional Web Preview** (fallback only):
  - `flutter run -d web-server --web-hostname 0.0.0.0 --web-port 18080`
  - Web builds cannot load native SQLite (`localStorage` is used instead) and require `tools/maimemo_dev_proxy.py` (`localhost:18081`) to bypass browser CORS for MaiMemo API.

---

## 3. Architecture & Module Conventions
- **Responsive Shell** (`lib/app/app.dart`, `lib/app/responsive_shell.dart`):
  - Breakpoint `768.0`: `< 768` uses `FTheme` `.touch` + `FBottomNavigationBar`; `>= 768` uses `FTheme` `.desktop` + `FSidebar`.
  - Keep `forui 0.21.3` API conventions (`typography.md`, `FCircularProgressSizeVariant.sm`, `FTextFieldControl.managed(...)`, `FTabs(expands: false, ...)`).
- **AI Conversation** (`lib/features/ai_chat/ai_chat_page.dart`):
  - Left/right chat bubble layout.
  - Input composer includes **纠正 / 润色**, **表达评估**, and **帮我接话** assistants.
  - Supports injecting MaiMemo today words (`get_today_items`) and sticking words (`query_study_records` with `tags: 'STICKING'`) into the AI prompt, plus syncing saved words + example sentences back to MaiMemo.
- **Translation Practice** (`lib/features/translation/translation_page.dart`, `lib/features/translation/translation_diff.dart`):
  - Modeled after `/data/project/PolyKoto` Writing -> Translation (`TaskCard` + `WritingEditor` + `CorrectionPanel` + `CorrectionIssues` + searchable `History`).
  - Default direction is **fixed to `zh2en` (中译英)** and only changes when manually toggled.
  - Every correction persists `correctedText`, `feedback` (总评), `issues`, and per-issue `WritingQa` (`question`, `answer`, `typingAnswer`) for future **Anki** export.
  - Do **not** add a built-in "加入卡片" button to `CorrectionIssues` (reserved for Anki integration).
- **Vocabulary Training** (`lib/features/vocab/vocab_page.dart`):
  - MaiMemo-style SRS (`认识 / 模糊 / 忘记`) + 拼写巩固 mode + AI mnemonic generation (`notes` writeback) + `advance_study` + notepad export.
- **MaiMemo API Constraints**:
  - `open.maimemo.com` does **not** expose any endpoint to modify word familiarity or submit review ratings; only `add_words` and `advance_study` can mutate study state.
  - Respect rate limits: 20 req/10s, 40 req/60s.
  - **Security**: Never commit real MaiMemo tokens or AI API keys into the repository.
