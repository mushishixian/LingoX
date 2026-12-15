# LingoX Bridge（浏览器扩展）

极简 Chrome / Edge 扩展（Manifest V3）：**扩展内不渲染任何弹出框 UI**，只负责在浏览器里采集单词、完整原句和网页/YouTube 时间戳链接，直接唤起 **LingoX 桌面端原生划词弹窗**。

## 安装（仅需加载一次）

1. 启动 LingoX 桌面端（会监听本地 `127.0.0.1:38471`）。
2. 在 Chrome 或 Edge 打开 `chrome://extensions`（Edge 为 `edge://extensions`）。
3. 打开右上角 **开发者模式**。
4. 点击 **加载已解压的扩展程序**：
   - 若使用 `tools/dev_windows.sh` 开发同步到 Windows 镜像目录，直接选中 `C:\Data\LingoX\browser_extension`（推荐，修改 WSL 文件后脚本会自动 `rsync` 过去，LingoX 立即检测到并触发扩展自动热重载）。
   - 或直接选中 WSL 路径 `\\wsl.localhost\ubuntu\data\project\LingoX\browser_extension`。

## 使用方式

- **YouTube 看视频**：打开视频字幕（CC）后，直接点击字幕中的英文单词，会自动暂停视频并弹出 LingoX 原生词典弹窗；保存卡片时会自动记录当前字幕原句与带 `?t=...s` 时间戳的播放链接。
- **浏览网页文章**：
  - 按住 `Alt` + 单击任意英文单词，直接取词并带上所在完整原句和网页 URL 唤起 LingoX 弹窗。
  - 选中任意英文后按 `Alt + L`（或在扩展弹窗开启「划词自动弹窗」）同样唤起 LingoX 弹窗。

## 实时热重载（无需重新安装扩展）

扩展默认开启「开发自动热重载」：
- LingoX 桌面端 `/health` 接口会计算 `browser_extension/` 目录内文件的修改时间与大小签名。
- 当你修改扩展文件（如 `content.js`、`background.js`、`manifest.json`）后，扩展后台会在几秒内检测到签名变化并自动调用 `chrome.runtime.reload()` 完成自我重载（如果刚改了页面注入逻辑，刷新一下当前网页标签即可生效）。
