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
   - 支持通过自建 **PocketBase** 进行跨设备增量云同步（在「设置 -> 云同步」登录账号后自动同步对话、翻译、生词、卡片与配置）。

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

## PocketBase 云同步与安全建议

LingoX 支持使用自建 **PocketBase** 实例作为跨设备云同步后端（统一集合 `sync_items`，按 `owner = @request.auth.id` 隔离用户数据，采用基于时间戳的 LWW 合并与软删除墓碑）。

### 自建部署要点
1. 在服务端部署 PocketBase，并创建 `sync_items` 集合（包含 `owner`、`entity_type`、`sync_key`、`payload`、`deleted`、`client_updated_at`、`device_id`、`created`、`updated` 字段，以及 `(owner, entity_type, sync_key)` 唯一索引）。
2. 客户端在「设置 -> 云同步」填写服务器地址并登录（或注册）账号后，即可开启启动自动同步与变更后 5 秒防抖自动同步。

### 安全建议（个人自用推荐）
- **关闭公开注册**：在自己常用的同步账号注册/登录完成后，建议登录 PocketBase 管理后台（`/_/`），进入 `users` 集合的 **API Rules**，将 `Create rule` 设为 **Locked**（留空表示允许任何人注册，设为 Locked 可禁止他人注册占用服务器资源）。
- **定期修改密码**：可在 PocketBase 管理后台（`/_/`）中随时修改同步账号或管理员账号密码。
- **启用 HTTPS**：如有绑定域名，建议在 Nginx / Caddy 反向代理层配置 TLS 证书并使用 `https://` 地址，避免明文传输 Token 与学习数据。
- **妥善保管凭证**：切勿将 PocketBase 管理员密码、用户密码、Auth Token、AI API Key 或墨墨 Token 提交到代码仓库。
