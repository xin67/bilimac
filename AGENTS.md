# BiliMac 工程规范、打包标准与防回归开发手册（AGENTS.md）

本文件是 **BiliMac**（原生 macOS 26+ SwiftUI 第三方 Bilibili 客户端）的最高级别工程约束。无论是 **Gemini**（架构师/审查员）还是 **Antigravity**（执行工程师/构建验证者），在修改任何代码或打包发布前都必须严格遵守本清单。

## 1. 双端协作与零风控文件接力约束

- **零自动化桥接**：严禁使用任何第三方桥接脚本、后台守护进程或自动化轮询工具在 Gemini 与 Antigravity 之间转发任务。双端严格通过本地 Markdown 文件（`docs/specs/` 与 `docs/handoff/`）由人工触发接力。
- **单向知识流与最小改动范围**：
  - 需求、接口契约与字段定义由 Gemini 落盘在 `docs/specs/M<n>-<topic>.md`。
  - Antigravity 严格按 `docs/handoff/CURRENT_TASK.md` 指定的文件与范围施工，**严禁在修 Bug 或做性能优化时“顺手重构”未涉及的 UI 布局、配色、圆角或图标管线**。
  - 执行完成后，Antigravity 必须将改动文件列表、`git diff --stat`、门禁输出及打包验收结果写入 `docs/handoff/EXECUTION_REPORT.md`。
- **参考仓库隔离**：Antigravity 仅在 `BiliMac/` 工作区内操作，**严禁扫描、搜索或批量读取同级的 `../LiLite` 与 `../PiliPlus` 目录**。
- **两步止损熔断**：对同一个编译、打包或运行时错误连续尝试修复超过 **2 次**仍未解决时，必须立即停止试错并回退无效修改，将完整报错与上下文写入 `docs/handoff/EXECUTION_REPORT.md` 交回审查。

## 2. 开源协议与 Clean-Room 约束

- **可以复制源码**：可以复制粘贴任一参考仓库的源码、注释或私有资产（请注意代码是否符合appkit或者Swiftui）；所有 Swift 代码尽量以 Clean-Room 方式独立编写。

## 3. Swift 6.2 与 macOS 26+ 原生工程约束

- **最低系统与工具链**：
  - 主分支 `main` 最低部署目标固定为 **`macOS 26.0`**，SwiftPM 工具链为 **`swift-tools-version: 6.2`**（全仓库 5 个 `Package.swift`、`Info.plist` `LSMinimumSystemVersion` 与 `actool --minimum-deployment-target` 必须保持一致为 `26.0`）。
  - 最后一个支持 macOS 14+ 的版本已永久归档在分支 `legacy/macos14` 与标签 `macos14-final`（提交 `3006125`）。**严禁在 `main` 分支重新引入 `if #available(macOS 26, *)`、`if #available(macOS 15, *)` 等旧系统 UI 降级分支。**
- **严格并发模型**：启用 Swift 6 严格并发检查；共享网络/缓存状态使用 `actor`，UI 状态严格标记 `@MainActor`，跨并发域模型遵守 `Sendable`。
- **严格单向依赖**：
  - `BiliMacApp` → `BiliMedia` / `BiliAPI` / `BiliDesign` → `BiliWire`。
  - 严禁循环依赖；`BiliWire` 与 `BiliAPI` 中**严禁 `import SwiftUI` 或 `import AppKit`**。
- **macOS 纯净性**：
  - 严禁引入 `UIKit`、`OpenGLES`、`CAEAGLLayer` 或 iOS 兼容宏。
  - 播放渲染层面向 macOS（`AVPlayer` + 基于 `NSViewRepresentable` / `CAMetalLayer` 的 `libmpv`）。
  - UI 排版统一使用 macOS 系统语义字体（`BiliTypography`），禁止硬编码第三方字体名。
- **资源释放**：播放页或独立播放窗口关闭时，必须显式释放播放器内核、渲染上下文、定时器与观察者，禁止后台残留音轨或内存泄漏。

## 4. macOS 26+ 液态玻璃 UI 与图标保护红线（高频踩坑区）

以下红线总结自真实回归事故，任何改动都不得突破：

1. **禁止破坏原生 Liquid Glass 体系**：
   - 所有玻璃容器、按钮、边缘模糊、工具栏间距必须复用 `Packages/BiliDesign/Sources/BiliDesign/BiliGlass.swift` 与 `BiliDesignSystem.swift` 中的原生 macOS 26 原语（`GlassEffectContainer`、`.glassEffect(...)`、`.buttonStyle(.glass)`、`.scrollEdgeEffectStyle(...)`、`.backgroundExtensionEffect()`、`.safeAreaBar`、`ToolbarSpacer`）。
   - **严禁**为了省事或“优化性能”把液态玻璃替换成手写 `.regularMaterial` / `.ultraThinMaterial`、半透明黑底 `Color.black.opacity(...)` 或 `GeometryReader + .blur(radius: 32)`。
   - **严禁**制造生硬的 UI 断开或横切分割线，过渡优先使用 Apple 官方滚动边缘模糊与同心圆角。
   - 功能控件尽量用语义清晰的图标按钮表达，避免堆砌冗余说明文字。
2. **禁止破坏浅色 / 深色自适应 App 图标**：
   - 深浅色图标依赖四处联动，缺一不可：
     1. `Scripts/generate_icons.swift` 生成 Light/Dark `.iconset` 与 `AppIcon.icns` / `AppIcon-Dark.icns`；
     2. `Resources/Assets.xcassets/AppIcon.appiconset/Contents.json`（完整 10 组 Light + Dark `luminosity` 槽位）；
     3. `Resources/Precompiled/Assets.car`（无完整 Xcode `actool` 环境时的预编译兜底，**严禁删除**）；
     4. `Info.plist` 中的 `CFBundleIconName = AppIcon` 与 `App/BiliMacApp.swift` 中的 `"AppIcon-Dark"` 运行时深色图标查找。
   - 任何时候打包完 `.app`，必须确认 `Contents/Resources/Assets.car`、`AppIcon.icns`、`AppIcon-Dark.icns` 三者齐全，且 `Info.plist` 包含 `CFBundleIconName`。
3. **核心播放页交互契约（不可回退）**：
   - 进入视频/番剧详情页加载完成后**立即自动播放**，不得停留在暂停态。
   - 点赞、关注、收藏等视频操作反馈提示（Toast）必须**居中靠上锚定在视频播放区域内**，而非整个窗口居中。
   - 番剧页发弹幕栏与视频详情页保持一致，位于视频下方；视频下方不再重复渲染播放列表。
   - 选集正序/倒序严格按**从上到下**第 1 集→末集 / 末集→第 1 集排列。

## 5. SwiftUI 流畅度与渲染性能开发经验

性能优化必须在**视觉像素零变化**的前提下实施，遵循以下已验证模式：

- **图片与头像热路径**：`BiliCachedImage` / `BiliAvatarView` 命中内存缓存时必须直接同步渲染，严禁在 `.task(id:)` 中再次修改 `@State` 引发整卡二次重绘；磁盘路径 SHA256 计算移出 `@MainActor`；在途下载绑定引用计数取消，滑出视口即中断无效解码。
- **卡片与网格 Diff 隔离**：列表与网格卡片（`VideoCardView`、`PgcCardView`、`PgcPlaylistRowView`、`LiveRoomCardView`、`RelatedVideoSidebarRow`）统一使用轻量深浅色自适应 `.biliCardHover(...)` 修饰器，**严禁在卡片内放置高频 `@State isHovered`**；配合 `nonisolated Equatable` 与 `.equatable()` 阻断无关刷新；`BiliHideScrollbarsProbeNSView` 绑定滚动条隐藏后立即短路，避免每次布局遍历 AppKit 视图树。
- **播放器、弹幕与直播间状态隔离**：
  - 弹幕渲染使用 Retina `CGImage` 精灵缓存 + 单 `Canvas` 绘制，仅在启用人像蒙版时于 `Canvas` 内合并 `.destinationIn`；无弹幕时停转 `TimelineView`。
  - 将高频交互状态拆出独立子视图（如 `PlayerScrubState`、`LiveChatTabView`、`LiveComposerBarView`、`RootCommentComposerBarView`、`SubReplyComposerBarView`），防止打字、拖动进度条或弹幕涌入导致播放器主体重绘。
  - 4 Hz 状态轮询与 1 s 定时器必须先做变化检测再写状态；侧栏拖拽宽度使用本地 `@State`，仅在松手时写入 `@AppStorage`。
  - 直播聊天区使用原生 `.onScrollGeometryChange` 支持 macOS 触控板/滚轮暂停自动滚底，禁止背景叠加 `GeometryReader + .blur`。
- **评论与信息流**：富文本表情分段解析必须带缓存与字符快筛；草稿写入防抖，图片读取/磁盘统计/着色器目录扫描全部移出 `@MainActor` 与 `body`；黑名单过滤使用 `Set<Int64>` $O(1)$ 查找。

## 6. 标准 Release 打包流程（`Scripts/package_app.sh`）

**严禁手工拼装 `.app` 或直接把 `.build/debug` 产物交付使用。** 所有可运行应用包统一由 `./Scripts/package_app.sh`（可选 `--install` 安装至 `/Applications/BiliMac.app`）生成，完整 5 步管线如下：

1. **生成双套图标**：运行 `swift Scripts/generate_icons.swift Resources/Icons`，生成 Light/Dark `.iconset` 与 Apple ImageIO 格式的 `AppIcon.icns`、`AppIcon-Dark.icns`。
2. **写入自适应 Asset Catalog**：将 10 组 Light + Dark PNG 与 `luminosity: dark` `Contents.json` 写入 `Resources/Assets.xcassets/AppIcon.appiconset`。
3. **性能与体积平衡的 Release 编译**：
   ```bash
   swift build -c release \
     --disable-sandbox \
     --cache-path /tmp/spm-cache \
     --config-path /tmp/spm-cfg \
     --security-path /tmp/spm-sec \
     -Xlinker -dead_strip
   ```
   保留默认 `-O` 优化（避免 `-Osize` 影响 60 fps 弹幕与滚动热路径），配合 `-Xlinker -dead_strip` 与下文 `strip -x`，可将包体从 ~60 MB 压缩至 **~18 MB**（主二进制 ~16 MB）。
4. **组装 `.app` 与 `Assets.car` 兜底**：
   - 拷贝 Release 二进制到 `dist/BiliMac.app/Contents/MacOS/BiliMacApp` 并执行 `strip -x` 裁剪局部符号；
   - 拷贝 `AppIcon.icns` 与 `AppIcon-Dark.icns`；
   - 优先调用本机 Xcode `actool`（`--minimum-deployment-target 26.0`）编译 `Assets.car`；若仅安装 Command Line Tools，则自动回退拷贝 `Resources/Precompiled/Assets.car`，并写入 `CFBundleIconName = AppIcon`；
   - 生成 `PkgInfo` 与 `Info.plist`（`LSMinimumSystemVersion = 26.0`），运行 `plutil -lint` 校验。
5. **Ad-hoc 签名与系统注册**：执行 `codesign --force --deep --sign -` 与 `codesign --verify --deep --strict --verbose=2`，并调用 `lsregister -f` 刷新图标缓存。

## 7. B 站接口、安全与风控约束

- **零明文凭证**：Cookie（`SESSDATA`、`bili_jct`、`DedeUserID`）、`access_key`、`refresh_token` 仅允许存储于 macOS Keychain；严禁写入 `UserDefaults`、普通文件或打印到日志。
- **三轨请求规范**：Web 敏感 REST 走 WBI 签名（`mixinKey` 按日缓存）；App REST 走 `AppSign`；gRPC 走 HTTP/2 5 字节帧头与 Protobuf 序列化。
- **账号与风控保护**：支持主账号 / 推荐 / 无痕 / 匿名分流；未登录状态下禁止发送心跳或历史记录上报请求。

## 8. 验证门禁、视觉验收与 Git 纪律

每次交付前，必须按顺序完成以下全部检查：

1. **运行 `./Scripts/verify.sh`（4 道代码门禁）**：
   - `swift test`（`BiliWire`、`BiliAPI`、`BiliMedia` 全通过，严禁弱化或注释测试断言）；
   - `swift build`（零 Error，无新增 Swift 6 并发警告）；
   - 架构文档同步（增删改核心文件必须同步 `ARCHITECTURE.md`）；
   - 代码洁净度（无 `UIKit`/`OpenGLES`、`BiliWire`/`BiliAPI` 无 UI 框架引入、无 `print(` 与 `TODO(blocking)`）。
2. **运行 `./Scripts/package_app.sh` 并核验产物**：
   - `otool -l dist/BiliMac.app/Contents/MacOS/BiliMacApp | grep -A3 LC_BUILD_VERSION` 确认 `minos 26.0`；
   - 确认 `dist/BiliMac.app/Contents/Resources/Assets.car` 存在且 `dist/BiliMac.app` 体积正常（~16 MB）；
   - `codesign --verify --deep --strict` 通过。
3. **实机启动与 UI 冒烟检查（Antigravity 防回归必做）**：
   - 启动最新打包的 `dist/BiliMac.app`，至少核查 **推荐页**、**视频播放页**、**番剧页**、**直播间**（如改动涉及对应页面），确认无布局错位、无玻璃样式退化、无深浅色图标丢失、进入播放页能自动起播。
4. **交付前自检 `git diff --stat`**：
   - 逐一确认改动文件均在本次任务范围内，无误删资源文件或附带破坏性 UI 重写。
5. **Git 工作区纪律**：
   - 所有改动**默认保留在本地 working tree**；未经用户明确指令，**严禁执行 `git commit` 或 `git push`**。
