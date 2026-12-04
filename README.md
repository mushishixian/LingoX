# LingoX

响应式英语学习应用基础框架，基于 **Flutter + Forui + Rust (`flutter_rust_bridge` v2) + 本地 SQLite (`rusqlite`)** 构建，支持手机端与桌面端自适应布局。

## 功能模块

1. **AI对话 (`lib/features/ai_chat/ai_chat_page.dart`)**
   - 支持场景切换（日常对话 / 职场面试 / 旅游出行 / 雅思口语）、多会话管理与本地 SQLite 持久化。
   - 接入 OpenAI 兼容接口（在「设置」中配置 API Key），未配置时自动提供离线模拟对话。
2. **翻译练习 (`lib/features/translation/translation_page.dart`)**
   - 支持中译英 / 英译中切换、内置句库随机换题及自定义句子练习。
   - 批改结果、参考译文、收藏状态与历史记录本地存储。
3. **墨墨单词训练 (`lib/features/vocab/vocab_page.dart`)**
   - 内置 MaiMemo 风格间隔重复算法（`rust/src/domain/srs.rs`）：**认识 / 模糊 / 忘记** 三级反馈，模糊或忘记会自动重排入本轮队列强化记忆。
   - 支持自定义添加生词、统计今日待学/已学/已掌握进度。
4. **设置 (`lib/features/settings/settings_page.dart`)**
   - 深色模式、Forui 主题色板（Zinc / Slate / Blue）、每日学习目标与 AI 接口配置。
   - 当前仅使用本地 SQLite 存储，暂不启用云端同步。

## 目录结构

- `rust/`：Rust 核心业务与 SQLite 持久层（`rusqlite` bundled）
  - `src/domain/`：领域模型与 SRS 记忆算法
  - `src/db/`：连接池、WAL 模式与表结构迁移 + 初始词库种子
  - `src/api/`：暴露给 `flutter_rust_bridge` 的 API 接口
  - `tests/integration_tests.rs`：SQLite 与 SRS 集成测试
- `lib/`：Flutter + Forui 响应式前端
  - `app/`：`FTheme` 主题切换与 `LayoutBuilder` 响应式壳（手机底部导航栏 / 桌面侧边栏）
  - `core/`：模型、仓储抽象、`LocalFallbackRepository`、`RustBridgeRepository` 适配器、AI 客户端
  - `features/`：四大核心业务页面

## 环境初始化与运行

### 1. 验证 Rust 核心与 SQLite 测试
```bash
cd rust
cargo test
cargo clippy --all-targets
```

### 2. 初始化 Flutter 平台目录（Android / iOS / Windows / Linux / macOS）
在项目根目录运行：
```bash
flutter create . --platforms=android,ios,windows,linux,macos
flutter pub get
```

### 3. 生成 `flutter_rust_bridge` FFI 绑定
```bash
cargo install flutter_rust_bridge_codegen
flutter_rust_bridge_codegen generate
```
生成 `lib/src/rust/` 后，取消 `rust/src/lib.rs` 中 `mod frb_generated;` 注释，并在 `lib/core/repository/rust_bridge_repository.dart` 中对接生成的 Rust API，再将 `lib/main.dart` 中的 `LocalFallbackRepository()` 替换为 `RustBridgeRepository()`。

### 4. 运行应用
```bash
flutter run
```
