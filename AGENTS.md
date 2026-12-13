# BiliMac 工程与双端协作约束清单（AGENTS.md）

本文件是 **BiliMac**（原生 macOS SwiftUI 第三方 Bilibili 客户端）的最高级别工程约束。无论是 **Gemini**（架构师/协议翻译官/审查员）还是 **Antigravity**（执行工程师/构建验证者），在执行任何任务前都必须严格遵守本清单。

---

## 1. 双端协作与零风控文件接力约束

- **零自动化桥接**：严禁使用任何第三方桥接脚本、后台守护进程或自动化轮询工具在 Gemini 与 Antigravity 之间转发任务。双端严格通过本地 Markdown 文件（`docs/specs/` 与 `docs/handoff/`）由人工触发接力。
- **单向知识流**：
  - 所有需求、接口契约与字段定义由 Gemini 落盘在 `docs/specs/M<n>-<topic>.md`（单文件尽量控制在 300 行以内）。
  - Antigravity 严格按 `docs/handoff/CURRENT_TASK.md` 指定的范围施工，不自行猜测未文档化的 B 站接口字段，不做超出任务单范围的发散式重构。
  - 执行完成后，Antigravity 必须将改动文件列表、验证门禁原始输出或报错信息写入 `docs/handoff/EXECUTION_REPORT.md`。
- **参考仓库隔离**：Antigravity 仅在 `BiliMac/` 工作区内操作，**严禁扫描、搜索或批量读取同级的 `../LiLite` 与 `../PiliPlus` 目录**。如需对照参考仓库的源码细节，在 `EXECUTION_REPORT.md` 中提出问题，由 Gemini 提取后写入 Spec。
- **两步止损熔断**：Antigravity 对同一个编译或运行时错误连续尝试修复超过 **2 次**仍未解决时，必须立即停止试错，将完整报错与相关代码上下文写入 `docs/handoff/EXECUTION_REPORT.md` 交回 Gemini 诊断。

---

## 2. 开源协议与 Clean-Room 约束

- **严禁复制源码**：参考仓库 `LiLite`（PolyForm Noncommercial 1.0.0）与 `PiliPlus`（GPL-3.0-or-later）许可证互斥。
- **纯净重写**：严禁直接复制粘贴任一参考仓库的源码文件、注释或私有资产；只允许提取公开接口路径、签名规则、协议字段与架构思路，所有 Swift 代码必须以 Clean-Room 方式独立编写。

---

## 3. Swift 6 与 macOS 原生工程约束

- **最低系统与并发模型**：
  - 最低部署目标：`macOS 14.0`。
  - 启用 Swift 6 严格并发检查（Strict Concurrency）；共享网络/缓存状态优先使用 `actor`，UI 状态严格标记 `@MainActor`，跨并发域传递的模型必须遵守 `Sendable`。
- **严格单向依赖**：
  - `BiliMacApp` → `BiliMedia` / `BiliAPI` / `BiliDesign` → `BiliWire`。
  - 严禁循环依赖；`BiliWire` 与 `BiliAPI` 中**严禁 `import SwiftUI` 或 `import AppKit`**。
- **macOS 纯净性**：
  - 严禁引入 `UIKit`、`OpenGLES`、`CAEAGLLayer` 或 iOS 兼容宏。
  - 播放渲染层必须面向 macOS（`AVPlayer` + 基于 `NSViewRepresentable` / `CAMetalLayer` 的 `libmpv`）。
  - UI 排版统一使用 macOS 默认系统字体（严禁硬编码第三方字体名，避免非必要使用 `.monospaced`），原生适配浅色/深色模式、多窗口与窗口缩放。
- **资源释放**：独立视频播放窗口关闭时，必须显式释放播放器内核、渲染上下文、定时器与观察者，禁止后台残留音轨或内存泄漏。

---

## 4. B 站接口、安全与风控约束

- **零明文凭证**：Cookie（`SESSDATA`、`bili_jct`、`DedeUserID`）、`access_key`、`refresh_token` 仅允许存储于 macOS Keychain；严禁写入 `UserDefaults`、普通文件或打印到日志。
- **三轨请求规范**：
  - Web 敏感 REST 接口走 WBI 签名（`mixinKey` 按日缓存）。
  - App REST 接口走 `AppSign`（`appkey` / `ts` / `sign`）。
  - gRPC 接口走 HTTP/2 5 字节帧头封装（1 字节压缩位 + 4 字节大端长度）与 Protobuf 序列化。
- **账号与风控保护**：支持主账号 / 推荐 / 无痕 / 匿名分流；未登录状态下禁止发送心跳或历史记录上报请求。

---

## 5. 验证门禁与 Git 纪律

每次任务交付前，Antigravity 必须运行 `./Scripts/verify.sh` 并确保以下 **4 道门禁**全部通过：

1. **单元测试门禁（`swift test`）**：所有模块测试与黄金测试向量全部通过。**严禁通过修改、注释或弱化测试断言来强行通过测试。**
2. **完整构建门禁（`swift build`）**：所有本地 SPM 包与 macOS App Target 无 Error 编译通过，无新增 Swift 6 并发警告。
3. **架构文档同步门禁**：凡新增、删除或重命名模块/核心文件，必须同步更新 `ARCHITECTURE.md`。
4. **代码洁净度门禁**：无硬编码密钥/Cookie、无遗留 `print(` 调试语句、无未解决的 `TODO(blocking)`。

### Git 工作区纪律
- 所有改动**一律保留在本地 working tree**。
- 未经用户明确书面指令，**严禁执行 `git commit` 或 `git push`**。
