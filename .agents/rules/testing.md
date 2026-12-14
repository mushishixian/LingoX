---
trigger: always_on
description: Skip tests for pure UI/page changes that do not affect core functionality
---

# UI-Only Changes: Skip Tests

- 当改动仅涉及页面 UI、布局、样式、文案或视觉细节，不涉及核心功能逻辑（如数据存储、云同步、Anki/墨墨集成、SRS/FSRS 算法、AI/TTS 服务、划词捕获等）时：
  - **不要运行 `flutter test`**，也不要为此新增或修改测试文件。
  - 仅在有编译风险时对改动文件运行快速静态检查（`flutter analyze <改动文件>`）。
- 仅在修改核心功能逻辑、用户明确要求跑测试，或执行发布（`release`）流程时才运行对应或全量测试。
- **测试超过 1 分钟必须干预**：任何一次测试运行超过 1 分钟还没有结束时，AI 必须立即停下来处理，而不是继续等待：先向用户报告当前进度（已跑多少、卡在哪个用例、预计还要多久），判断是正常长用例、挂死还是环境问题；确认挂死就杀掉进程，改用单文件/单用例跑定位，禁止用长 `timeout` 硬等整轮跑完。未经用户同意，不得再发起预计超过 1 分钟的验证。
