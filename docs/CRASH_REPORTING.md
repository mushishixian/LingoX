# 崩溃日志上报（Crash Reporting）

## 概览

- **客户端捕获**（`lib/core/crash/`）
  - Dart/Flutter：`FlutterError.onError`（组件/框架错误，非 silent）、`PlatformDispatcher.instance.onError`（未处理异步异常）、`main()` 外层 `runZonedGuarded`（启动阶段 zone 异常）。`captureMain` / `captureWindowMain` 两个划词翻译引擎也各自接入。
  - Android Java：`LingoXApplication` → `CrashLogging.kt` 的 `Thread.setDefaultUncaughtExceptionHandler`。
  - Android 原生：`android/app/src/main/cpp/crash_handler.cpp` 注册 `SIGSEGV/SIGABRT/SIGFPE/SIGILL/SIGBUS`，用 `_Unwind_Backtrace` + `dladdr` 写 `模块+偏移` 栈；随后链回系统原 handler（保留 debuggerd/tombstone）。
  - Windows 原生：`windows/runner/crash_handler.cpp` 用 `SetUnhandledExceptionFilter`（SEH）记录异常码、地址、`模块+RVA` 栈帧，随后返回 `EXCEPTION_CONTINUE_SEARCH` 保留 WER 行为。
  - 本地队列位于数据目录的 `crashes/` 子目录：桌面为 `~/.lingox/crashes`（Windows 为 `%USERPROFILE%\.lingox\crashes`），Android 为应用 `filesDir/crashes`；Web 预览用 `localStorage`。Dart 报告写 `dart_<reportId>.json`，原生报告写各自前缀文件及 `<base>.breadcrumbs.json` / `<base>.maps`。最多保留 30 条待上报。
  - 启动后延迟上传；网络失败/5xx/429 保留到下次启动重试，2xx 或 400/413/422 删除；服务端按 `reportId` 幂等去重。
- **面包屑**：内存环形缓冲 40 条（同时节流写入 `crashes/breadcrumbs.json` 供原生崩溃复制）。HTTP 请求通过 `CrashBreadcrumbClient` 只记录 `METHOD host/path -> status (ms)`，**不记录** query、请求头、请求体、响应体；另记录 `app started`、划词弹层打开等少量生命周期事件。
- **脱敏**：上报前统一替换 `AppSettings` 中的 AI API Key（含所有 profile）、墨墨 Token、PocketBase Token/邮箱、AnkiConnect Key，并正则清洗 `Bearer ...`、`sk-...`、JWT、`api_key/token/password/secret/authorization = ...`。字段长度有上限，超大报告会降级裁剪。
- **开关**：`AppSettings.crashReportingEnabled`（设备本地、不同步，默认开启），UI 在 **设置 → 通用外观 → 崩溃日志上报**。关闭后不再捕获/上传，并清空本地待上报队列和面包屑快照。
- **服务端**：PocketBase 自定义路由 `POST /api/lingox/crash`，写入管理员可见的 `crash_reports` 集合（集合 API 规则均为空，不提供公开读取）。请求体上限 256 KB，服务端再次截断字段。上报要求请求头 `X-Lingox-Crash-Key`（客户端内嵌固定 Key，与 hook 中常量一致；属于第一层防滥用，不是真正保密，缺失/错误返回 401）。

## 服务端文件与部署

仓库内文件：

- `server/pocketbase/pb_migrations/1797840000_created_crash_reports.js`
- `server/pocketbase/pb_hooks/lingox_crash.pb.js`

部署到现有 PocketBase（`/opt/pocketbase`，root 运行）：

```bash
sudo install -d -m 0755 -o root -g root /opt/pocketbase/pb_hooks
sudo install -m 0644 -o root -g root \
  server/pocketbase/pb_hooks/lingox_crash.pb.js \
  /opt/pocketbase/pb_hooks/lingox_crash.pb.js
sudo install -m 0644 -o root -g root \
  server/pocketbase/pb_migrations/1797840000_created_crash_reports.js \
  /opt/pocketbase/pb_migrations/1797840000_created_crash_reports.js
sudo systemctl restart pocketbase
curl -s https://pb.mushishixian.space/api/health
```

查看上报：登录 PocketBase 管理面板 <https://pb.mushishixian.space/_/>，集合 **crash_reports**（按 `created` 倒序），`report_id` 为幂等键，`source` 区分 `dart` / `flutter` / `zone` / `android_java` / `android_native` / `windows_native`。

## 注意点

- 原生栈含 `模块+偏移`，需要对应构建的符号文件（Windows PDB / Android 未裁剪 `.so`）才能符号化；Android 崩溃现场还会在设备上保留 `<base>.maps` 便于事后对照。
- iOS/Linux/macOS 目前只有 Dart/Flutter 上报，没有原生 signal/SEH handler（当前发布目标为 Android + Windows）。
- Rust core 目前未接入（`main.dart` 仍使用 `LocalFallbackRepository`）；以后切到 `RustBridgeRepository` 时，建议在 Rust 侧用 `std::panic::set_hook` 把 panic 写入同一 `crashes/` 目录（沿用 `timestampMs`/`error`/`stack`/`source` 字段）。
- 测试：`flutter test test/crash_reporter_test.dart`。
