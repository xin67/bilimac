# M5 Specification: macOS 桌面级播放体验打磨（弹幕、SponsorBlock、快捷键与媒体键）

> **约束前提**：严格遵守 `AGENTS.md` 与 `ARCHITECTURE.md`。**Clean-Room 独立实现**，禁止引入外部 SPM 依赖，禁止在 `BiliWire` / `BiliAPI` 中导入 `SwiftUI` / `AppKit` / `MediaPlayer`，禁止硬编码非系统字体，严禁执行 `git commit` / `git push`。

---

## 1. 目标与边界

在 M4 完成多窗口播放、片库与评论互动的基础上，M5 补齐 macOS 原生桌面客户端的核心观影体验：

1. **弹幕协议层（`BiliAPI`）**：基于现有 `BiliWire`（`ProtoWriter` / `ProtoReader`）和 `GrpcClient`，实现 Bilibili 6 分钟分片弹幕 gRPC 接口 `DmSegMobile`。
2. **SponsorBlock 空降助手（`BiliAPI`）**：接入社区服务（默认 `https://bsbsb.top`），获取视频恰饭/片头/片尾等片段，提供纯函数匹配与防循环跳过状态机。
3. **弹幕调度与渲染 + 系统媒体控制（`BiliMedia`）**：
   - 实现可测试的弹幕轨道调度引擎 `DanmakuEngine` 与零事件遮挡的 SwiftUI `Canvas` 弹幕叠加层 `DanmakuOverlayView`。
   - 基于 macOS `MediaPlayer` 框架实现 `NowPlayingController`（`MPNowPlayingInfoCenter` + `MPRemoteCommandCenter`），支持 Mac 键盘媒体键、控制中心与多窗口令牌防误清。
4. **macOS 快捷键、菜单栏命令与偏好设置窗口（`App/`）**：
   - 新增「播放」菜单栏命令与标准桌面快捷键（通过 `@FocusedValue` 绑定当前活跃播放窗口，避免输入搜索词时误触发）。
   - 新增原生 `Settings` 场景（`⌘,`），持久化默认内核、默认画质、弹幕外观与 SponsorBlock 策略。
   - 在 `VideoDetailView` 集成弹幕层、倍速切换、SponsorBlock 自动跳过与「撤销跳过」浮层。

---

## 2. `BiliAPI` 新增协议与模型

### 2.1 `BiliHost` 扩展（`BiliConstants.swift`）

新增常量：
```swift
public static let sponsorBlock = "https://bsbsb.top"
```

### 2.2 弹幕服务（`DanmakuService.swift`）

- **gRPC 路径**：`/bilibili.community.service.dm.v1.DM/DmSegMobile`
- **分片规则**：每片固定 **360 秒（6 分钟）**，1-based 编号：
  ```swift
  public static let segmentDurationSeconds: Double = 360
  public static func segmentIndex(for seconds: Double) -> Int64 {
      max(1, Int64(floor(max(0, seconds) / segmentDurationSeconds)) + 1)
  }
  ```
- **请求体 `DmSegMobileReq`（手写 `ProtoWriter`）**：
  - field `1` (`int64`): `pid`（视频 `aid`，当 `aid > 0` 时写入）
  - field `2` (`int64`): `oid`（视频 `cid`）
  - field `3` (`int32`): `type`（视频弹幕默认 `1`）
  - field `4` (`int64`): `segment_index`（1-based）
- **响应体 `DmSegMobileReply`（手写 `ProtoReader`）**：
  - field `1` (`repeated DanmakuElem`, bytes): 弹幕条目列表
  - field `2` (`int32`): `state`（`1` 表示该视频弹幕已关闭）
- **`DanmakuElem` 字段映射（手写 `ProtoReader`）**：
  - field `1` (`int64`): `id`
  - field `2` (`int32`): `progress`（毫秒）
  - field `3` (`int32`): `mode`（1/2/3 滚动、4 底部、5 顶部、6 逆向）
  - field `4` (`int32`): `fontsize`（默认 25）
  - field `5` (`uint32`): `color`（24-bit RGB 整数，如 `0xFFFFFF`）
  - field `6` (`string`): `midHash`
  - field `7` (`string`): `content`
  - field `8` (`int64`): `ctime`
  - field `9` (`int32`): `weight`（0..10）
  - field `12` (`string`): `idStr`
- **模型定义（均遵守 `Sendable`, `Equatable`, `Identifiable`）**：
  - `DanmakuMode`: `.scroll`, `.bottom`, `.top`, `.reverse`, `.other(Int)`
  - `DanmakuItem`: `id: Int64`, `progressMs: Int`, `progressSeconds: Double`, `mode: DanmakuMode`, `fontSize: Int`, `colorRGB: UInt32`, `content: String`, `weight: Int`, `ctime: Int64`
  - `DanmakuSegmentPage`: `segmentIndex: Int64`, `isClosed: Bool`, `items: [DanmakuItem]`（按 `progressMs` 升序排序，过滤空 `content`）
- **接口签名**：
  ```swift
  public struct DanmakuService: Sendable {
      public let grpcClient: GrpcClient
      public init(client: BiliClient)
      public func fetchSegment(
          cid: Int64,
          aid: Int64 = 0,
          segmentIndex: Int64,
          type: Int = 1
      ) async throws -> DanmakuSegmentPage
  }
  ```

### 2.3 SponsorBlock 服务与匹配器（`SponsorBlockService.swift`）

- **API 端点**：`GET {baseURL}/api/skipSegments?videoID={bvid}&cid={cid}`（默认 `baseURL = BiliHost.sponsorBlock`）
- **状态码约定**：
  - `200`：解析 JSON 数组为 `[SponsorSegment]`。
  - `404`：无空降片段，**正常返回 `[]`**（不抛错）。
  - 其他状态码：抛出 `BiliAPIError.httpStatus(code)`（UI 层静默降级，绝不中断播放）。
- **JSON 字段映射**：
  - `UUID` (`String`) -> `uuid`
  - `category` (`String`) -> `category: SponsorSegmentCategory`
  - `actionType` (`String?`) -> `actionType: SponsorActionType`（`skip`, `mute`, `full`, `poi`, `unknown`）
  - `segment` (`[Double]`, 长度 >= 2，单位秒) -> `startTime: Double`, `endTime: Double`（过滤 `endTime <= startTime` 的无效片段，按 `startTime` 升序排列）
  - `votes` (`Int?`), `videoDuration` (`Double?`)
- **分类枚举 `SponsorSegmentCategory: String, CaseIterable, Codable, Sendable, Identifiable`**：
  - `sponsor`（赞助/恰饭）、`selfpromo`（自我推广）、`interaction`（三连提醒）、`intro`（开场动画）、`outro`（片尾）、`preview`（回顾/预览）、`padding`（填充内容）、`filler`（离题）、`music_offtopic`（非音乐部分）、`poi_highlight`（精彩时刻）、`exclusive_access`（品牌合作）、`jumpscare`（惊吓）、`unknown`（未知，不纳入 `allCases` 或单独处理）
  - 提供 `displayName: String` 与 `defaultEnabled: Bool`（默认仅 `sponsor` 为 `true`）。
- **纯函数匹配器 `SponsorBlockMatcher`（无网络依赖，便于单元测试）**：
  - `public static func matchSegment(at currentTime: Double, segments: [SponsorSegment], enabledCategories: Set<SponsorSegmentCategory>, skippedUUIDs: Set<String>) -> SponsorSegment?`
  - 规则：仅匹配 `actionType == .skip`、`enabledCategories.contains(segment.category)`、`!skippedUUIDs.contains(segment.uuid)`，且 `currentTime >= segment.startTime && currentTime < segment.endTime - 0.5`（避免在片段末尾 0.5 秒内反复触发）。
  - `public static func pruneSkippedUUIDs(for seekTime: Double, segments: [SponsorSegment], skippedUUIDs: Set<String>) -> Set<String>`：当用户手动把进度条拖回某片段 `startTime - 2.0` 之前时，移除该片段的已跳过记录，以便重新触发。

---

## 3. `BiliMedia` 弹幕引擎与系统媒体控制

### 3.1 弹幕轨道引擎与视图（`DanmakuEngine.swift` & `DanmakuOverlayView.swift`）

- **`DanmakuRenderConfig: Sendable, Equatable`**：
  - `isEnabled: Bool`（默认 `true`）
  - `opacity: Double`（范围 `0.2...1.0`，默认 `0.85`）
  - `fontSizeScale: Double`（范围 `0.7...1.5`，默认 `1.0`）
  - `speedMultiplier: Double`（范围 `0.6...1.6`，默认 `1.0`）
  - `displayAreaRatio: Double`（范围 `0.25...1.0`，默认 `0.75`）
  - `blockScroll: Bool` / `blockTop: Bool` / `blockBottom: Bool`（默认均 `false`）
- **`DanmakuEntry: Identifiable, Sendable, Equatable`**（与 `BiliAPI` 解耦，保持 `BiliMedia` 不依赖 `BiliAPI` 的单向架构！）：
  - `id: Int64`、`time: Double`（秒）、`text: String`、`style: DanmakuStyle`（`.scroll` / `.top` / `.bottom`）、`colorRGB: UInt32`、`fontSize: Double`
- **`DanmakuTrackScheduler`（纯 Swift 值类型/类，可脱离 UI 单元测试）**：
  - 给定视口尺寸 `CGSize`、配置 `DanmakuRenderConfig` 与当前时间 `currentTime`：
    - **滚动弹幕**：从右边缘进入、左边缘离开，单条穿越时长 `baseDuration = 8.0 / speedMultiplier`。分配轨道时优先选择「尾端已完全进入画面且不会追尾碰撞」的最上方空闲轨道；所有轨道均满时丢弃以避免重叠遮挡。
    - **顶部/底部固定弹幕**：居中停留 `4.0` 秒，占用对应方向顶部/底部空闲轨道。
    - **防重复发射与 Seek 重置**：`reset(to time: Double)` 清空活跃弹幕并二分定位到 `time` 附近的下一条弹幕索引。
- **`DanmakuOverlayView: View`**：
  - 使用 `TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !isPlaying || !config.isEnabled))` + `Canvas` 绘制活跃弹幕。
  - **严格使用系统默认字体**（`.system(size: ..., weight: .semibold)`），附带黑色阴影增强对比度。
  - 顶层视图必须加 `.allowsHitTesting(false)`，确保鼠标点击、双击全屏、拖拽进度条完全透传给下层 `BiliVideoPlayerView`。

### 3.2 系统媒体键与 Now Playing（`NowPlayingController.swift`）

- 放在 `BiliMedia` 中，导入 `MediaPlayer`。
- `@MainActor` 单例/协调器 `NowPlayingController.shared`：
  - 定义 `NowPlayingMetadata: Sendable, Equatable`（`title`, `artist`, `duration`, `elapsedTime`, `playbackRate`, `isPlaying`）。
  - 定义 `NowPlayingCommandHandlers`（`@MainActor` 闭包：`onPlay`, `onPause`, `onTogglePlayPause`, `onSkipForward(Double)`, `onSkipBackward(Double)`, `onSeek(Double)`）。
  - **多窗口所有权令牌**：`activate(handlers:) -> UUID` 返回当前控制器 token；`update(token:metadata:)` 仅在 `token == activeToken` 时写入 `MPNowPlayingInfoCenter.default().nowPlayingInfo`；`deactivate(token:)` 仅在 `token == activeToken` 时清空 `nowPlayingInfo` 与 handler，避免关闭后台窗口时误清当前活跃播放窗口的控制中心信息。
  - 绑定 `MPRemoteCommandCenter.shared()` 的 `playCommand`、`pauseCommand`、`togglePlayPauseCommand`、`skipForwardCommand`（15s）、`skipBackwardCommand`（15s）、`changePlaybackPositionCommand`。

---

## 4. `App/` 快捷键、菜单栏、偏好设置与播放页集成

### 4.1 偏好设置模型与 `Settings` 窗口（`App/AppSettings.swift`、`App/SettingsView.swift`）

- `@MainActor @Observable final class AppSettings`（`UserDefaults` 持久化）：
  - **播放**：`defaultEngine: PlaybackEngineKind`（默认 `.avplayer`）、`defaultQuality: Int`（默认 `80` 1080P）、`defaultPlaybackRate: Float`（默认 `1.0`）
  - **弹幕**：`danmakuEnabled: Bool`、`danmakuOpacity: Double`、`danmakuFontScale: Double`、`danmakuSpeed: Double`、`danmakuAreaRatio: Double`、`danmakuBlockTop: Bool`、`danmakuBlockBottom: Bool`、`danmakuBlockScroll: Bool`
  - **SponsorBlock**：`sponsorBlockEnabled: Bool`（默认 `true`）、`sponsorBlockServer: String`（默认 `BiliHost.sponsorBlock`）、`sponsorBlockAutoSkipCategories: Set<SponsorSegmentCategory>`（默认 `[.sponsor]`）、`sponsorBlockShowToast: Bool`（默认 `true`）
- 在 `BiliMacApp.swift` 新增原生 `Settings` Scene（`⌘,` 自动可用），采用 `TabView` 分「播放」「弹幕」「空降助手」3 个原生 macOS 设置页签。

### 4.2 播放菜单栏与快捷键（`App/PlaybackCommands.swift`）

- 定义 `@MainActor final class PlaybackCommandTarget` 并通过 `FocusedValueKey`（`\.playbackCommandTarget`）挂载到当前焦点 `VideoDetailView`。
- 在 `BiliMacApp.swift` 的主窗口与独立播放窗口上注入 `.commands { PlaybackCommands() }`，提供「播放（Playback）」菜单：
  - **播放 / 暂停**：`Space`（注：仅在窗口聚焦且 `playbackCommandTarget != nil` 时启用；Search 页面无 `playbackCommandTarget` 时菜单项自动 disabled，不会劫持搜索框空格输入！）
  - **快退 5 秒 / 快进 5 秒**：`⌘[` / `⌘]` 或 `←` / `→`（优先使用 `⌘←` / `⌘→` 或带修饰键/焦点安全策略，确保不破坏文本选择与侧边栏导航；若使用单键如 `D`、`M`、`[`、`]`，必须确保在无 `playbackCommandTarget` 时禁用）
  - **音量加 / 音量减 / 静音**：`⌘↑` / `⌘↓` / `⌘⌥M`（或 `⇧M`）
  - **倍速切换**：`0.5x / 0.75x / 1.0x / 1.25x / 1.5x / 2.0x` + 加速/减速/重置
  - **切换弹幕显示**：`⌘D`
  - **跳过当前空降片段**：`⌘J`（存在待跳过或当前命中片段时启用）

### 4.3 `VideoDetailView.swift` 集成

1. **弹幕加载与同步**：
   - 视频加载成功后按 `cid` + `aid` 加载第 1 分片弹幕，并在播放时间跨过 6 分钟边界（或提前 30 秒预取）时按需拉取对应分片并去重合并。
   - 在 `playerArea` 中将 `DanmakuOverlayView` 叠加在视频层上方（`.allowsHitTesting(false)`）。
2. **SponsorBlock 集成**：
   - 视频加载时并发调用 `SponsorBlockService.fetchSkipSegments(bvid:cid:)`（失败静默）。
   - 定时检查当前播放时间：
     - 命中自动跳过分类 -> 自动 `seek(to: segment.endTime)`，记录 `lastSkippedSegment` 与 `previousTime`，弹出轻量浮层提示「已跳过：赞助/恰饭（点击撤销）」，5 秒后自动消失。
     - 命中未开启自动跳过的有效片段 -> 显示「跳过：xxx」手动按钮。
3. **播放控制栏升级**：
   - 新增 **倍速菜单**（`0.5x` ~ `2.0x`）、**弹幕开关按钮**、以及 **SponsorBlock 片段数/状态徽章**。
4. **系统媒体控制与焦点联动**：
   - 在视图出现/开始播放时注册 `NowPlayingController` token，随播放状态/进度/标题/UP 主名更新 `NowPlayingMetadata`，`onDisappear`/`shutdown()` 时注销 token。
   - 挂载 `.focusedSceneValue(\.playbackCommandTarget, viewModel.commandTarget)`，支持主窗口与独立播放窗口无缝响应菜单栏和快捷键。

---

## 5. 测试与验收标准

### 5.1 单元测试（Swift Testing，全部 Mock 离线可跑）

1. **`Packages/BiliAPI/Tests/BiliAPITests/DanmakuAndSponsorBlockTests.swift`**：
   - `DanmakuService.fetchSegment`：构造真实 Protobuf 编码的 `DmSegMobileReply` + gRPC 帧，验证 `DmSegMobileReq` 请求路径、字段编码以及 `DanmakuItem` 解析、排序与空文本过滤。
   - `SponsorBlockService.fetchSkipSegments`：验证 HTTP 200 JSON 解析与 HTTP 404 静默返回 `[]`。
   - `SponsorBlockMatcher`：验证命中自动跳过、末尾 0.5s 保护、同一 UUID 防重复跳过、用户回拖后重置跳过状态。
2. **`Packages/BiliMedia/Tests/BiliMediaTests/DanmakuSchedulerTests.swift`**：
   - 验证滚动弹幕轨道防碰撞分配、轨道满时降级丢弃、顶部/底部固定弹幕 4 秒生命周期、Seek 重置状态与屏蔽过滤开关。

### 5.2 门禁验收

- `./Scripts/verify.sh` 4 道门禁全部 PASS（退出码 `0`），零 Swift 6 并发警告。
- M0~M4 全部已有 34 个测试原样通过，M1 黄金测试向量文件 SHA-256 不变。
- `BiliMedia` 严禁依赖 `BiliAPI`；`BiliAPI` 严禁导入 `SwiftUI` / `AppKit` / `MediaPlayer`。
- `ARCHITECTURE.md` 同步更新新增文件列表；工作区不执行 `git commit`。
