# M0：BiliMac 工程骨架与验证门禁规格书

## 1. 目标

在 `BiliMac` 项目根目录下建立可编译、可测试、可直接在 Xcode 中运行的 **Swift 6 / macOS 14.0+** 本地多模块 Swift Package 骨架，以及自动化本地验证门禁脚本 `Scripts/verify.sh`。

## 2. 包与 Target 规范

所有 `Package.swift` 统一要求：
- `swift-tools-version: 6.0`（若本机 Xcode 工具链为 5.10，则使用 `5.10` 并开启 `.enableExperimentalFeature("StrictConcurrency")`；优先检测本机 `swift --version` 后选择最稳妥的版本）。
- 平台限制：`platforms: [.macOS(.v14)]`。

### 2.1 `Packages/BiliWire`
- Product: `.library(name: "BiliWire", targets: ["BiliWire"])`
- 职责：后续承载 SwiftProtobuf 模型与 gRPC 5 字节帧编解码。
- M0 占位内容：
  - `Sources/BiliWire/BiliWireVersion.swift`：`public enum BiliWireInfo { public static let version = "0.1.0" }`
  - `Tests/BiliWireTests/BiliWireTests.swift`：验证版本号非空的基础测试。

### 2.2 `Packages/BiliAPI`
- Product: `.library(name: "BiliAPI", targets: ["BiliAPI"])`
- 依赖：本地路径 `../BiliWire`。
- 约束：**严禁 `import SwiftUI` 或 `import AppKit`**。
- M0 占位内容：
  - `Sources/BiliAPI/BiliAPIError.swift`：定义 `public enum BiliAPIError: Error, Sendable, Equatable`（含 `.invalidURL`、`.httpStatus(Int)`、`.apiError(code: Int, message: String)`、`.decodingFailed(String)`）。
  - `Tests/BiliAPITests/BiliAPITests.swift`：验证错误类型 `Sendable` 与 `Equatable` 行为。

### 2.3 `Packages/BiliMedia`
- Product: `.library(name: "BiliMedia", targets: ["BiliMedia"])`
- 约束：仅依赖系统框架（`AVFoundation`、`Combine` 等），严禁 `UIKit` / `OpenGLES`。
- M0 占位内容：
  - `Sources/BiliMedia/PlaybackEngine.swift`：定义 `public enum PlaybackEngineKind: String, CaseIterable, Sendable { case avplayer, mpv }` 以及基础 `@MainActor public protocol PlaybackEngine: AnyObject` 占位接口（包含 `engineKind`、`play()`、`pause()`）。
  - `Tests/BiliMediaTests/BiliMediaTests.swift`：验证 `PlaybackEngineKind.allCases` 覆盖两种内核。

### 2.4 `Packages/BiliDesign`
- Product: `.library(name: "BiliDesign", targets: ["BiliDesign"])`
- 职责：macOS 通用视觉组件与间距常量。
- M0 占位内容：
  - `Sources/BiliDesign/BiliSpacing.swift`：定义标准间距枚举 `public enum BiliSpacing { public static let sm: CGFloat = 8; public static let md: CGFloat = 16; public static let lg: CGFloat = 24 }`。

### 2.5 根目录 `Package.swift` 与 `App/`
- 根包名称：`BiliMac`
- 依赖：`Packages/BiliWire`、`Packages/BiliAPI`、`Packages/BiliMedia`、`Packages/BiliDesign`。
- Executable Target：`BiliMacApp`（路径：`App/`），依赖上述 4 个 Product。
- `App/BiliMacApp.swift`：最小可运行 macOS SwiftUI 应用入口，使用 `NavigationSplitView` 展示侧边栏占位项（推荐、热门、动态、搜索）与详情欢迎页，统一使用 macOS 默认系统字体。

## 3. 验证门禁脚本 `Scripts/verify.sh`

需具有可执行权限（`chmod +x Scripts/verify.sh`），使用 `set -euo pipefail`，依次执行 4 道门禁并清晰打印每道门禁的 PASS/FAIL：
1. **Gate 1（单元测试）**：对 `Packages/BiliWire`、`Packages/BiliAPI`、`Packages/BiliMedia` 分别执行 `swift test`。
2. **Gate 2（完整构建）**：在根目录执行 `swift build`。
3. **Gate 3（架构文档存在与模块同步检查）**：检查 `AGENTS.md`、`ARCHITECTURE.md` 存在，且 `ARCHITECTURE.md` 包含所有 4 个包名（`BiliWire`、`BiliAPI`、`BiliMedia`、`BiliDesign`）。
4. **Gate 4（代码洁净度检查）**：扫描 `App/` 与 `Packages/*/Sources/`，若出现 `import UIKit`、`import OpenGLES`、`print(` 或 `TODO(blocking)` 则返回非零退出码并列出命中行。
