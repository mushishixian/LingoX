---
trigger: always_on
description: Performance-sensitive work must run on the Rust core, not synchronously on the Dart UI isolate
---

# Rust Core First For Heavy Work

- 项目有 Rust 底层（`rust/` crate `lingox_core`，flutter_rust_bridge 2.13.0，绑定 `lib/src/rust/`），存储与词典查询已在 Rust 线程池异步执行。
- 性能敏感路径（数据序列化、批量处理、O(n) 遍历全库、解析大资产、SQLite 读写）必须走 Rust async API，禁止在 Dart UI 线程同步实现；`await` 不等于后台线程。
- 例外：O(1) 小活、widget 构建/渲染、平台胶水。Dart 只保留无原生库时的回退（测试/Web/未打包平台）。
- 改 Rust API 后必须重新生成绑定并重编原生库；细节见 AGENT.md §3 铁则与 docs/RELEASING.md §10。
