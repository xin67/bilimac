# EXECUTION_REPORT

> Antigravity 在完成 `CURRENT_TASK.md`（或触发两步止损熔断）后，请按下方格式填写本报告，以便交回 Gemini 审查。

## 基本信息
- **任务阶段**：M5（macOS 桌面级播放体验打磨：弹幕、SponsorBlock、快捷键与菜单栏、系统媒体键与偏好设置）
- **状态**：`DONE`
- **本机工具链**：
  ```text
  swift-driver version: 1.168.6 Apple Swift version 6.4.2 (swiftlang-6.4.2.1.9 clang-2100.4.1.1)
  Target: arm64-apple-macosx27.3.0
  Xcode 27.2
  Build version 27B52
  ```
- **依赖边界与黄金测试向量完整性**：
  - 零外部第三方 SPM 依赖；`BiliWire` 与 `BiliAPI` 零 `SwiftUI` / `AppKit` / `MediaPlayer` 导入；`BiliMedia` 零 `BiliAPI` 依赖。
  - M1 黄金测试向量 `Packages/BiliAPI/Tests/BiliAPITests/Fixtures/sign_golden_vectors.json` 与 M0~M4 全部 34 个已有测试断言 100% 保持原样未修改（SHA-256: `0a16e9db5ab730b72c0e5d47683ebf96b6de77067f43d4a6fc0919543f2fe388`，修改时间维持 `Dec 10 17:14:50 2026`）。
  - 单元测试总计 **41/41** 全部通过（`BiliWire` 7/7、`BiliAPI` 22/22、`BiliMedia` 12/12）。

## 新增/修改文件清单
- 修改：`Packages/BiliAPI/Sources/BiliAPI/BiliConstants.swift`（新增 `BiliHost.sponsorBlock = "https://bsbsb.top"`）
- 新增：`Packages/BiliAPI/Sources/BiliAPI/DanmakuService.swift`（gRPC 6 分钟分片弹幕 `DmSegMobile` 编解码与分片索引工具）
- 新增：`Packages/BiliAPI/Sources/BiliAPI/SponsorBlockService.swift`（无 Cookie 独立 `URLSession` 拉取空降片段、404 静默返回 `[]`、分类枚举与 `SponsorBlockMatcher` 防循环匹配器）
- 新增：`Packages/BiliAPI/Tests/BiliAPITests/DanmakuAndSponsorBlockTests.swift`
- 新增：`Packages/BiliMedia/Sources/BiliMedia/DanmakuEngine.swift`（`DanmakuEntry`、`DanmakuRenderConfig` 与纯 Swift `DanmakuTrackScheduler` 防碰撞调度器）
- 新增：`Packages/BiliMedia/Sources/BiliMedia/DanmakuOverlayView.swift`（`DanmakuOverlayController` + `TimelineView` / `Canvas` 零事件遮挡 `.allowsHitTesting(false)` 系统字体弹幕层）
- 新增：`Packages/BiliMedia/Sources/BiliMedia/NowPlayingController.swift`（`MPNowPlayingInfoCenter` + `MPRemoteCommandCenter` 与多窗口所有权令牌隔离）
- 新增：`Packages/BiliMedia/Tests/BiliMediaTests/DanmakuSchedulerTests.swift`（滚动防碰撞/满轨降级、固定弹幕 4 秒生命周期、Seek 重置、屏蔽开关及 `NowPlayingController` 多窗口令牌测试）
- 新增：`App/AppSettings.swift`（`UserDefaults` 持久化播放/弹幕/SponsorBlock 偏好设置，零凭证写入）
- 新增：`App/SettingsView.swift`（原生 macOS `TabView` 三页签设置窗口）
- 新增：`App/PlaybackCommands.swift`（`PlaybackCommandTarget`、`FocusedValues.playbackCommandTarget` 与焦点安全「播放」菜单栏命令和快捷键）
- 修改：`App/BiliMacApp.swift`（注入 `AppSettings`、原生 `Settings` Scene (`⌘,`) 与 `.commands { PlaybackCommands() }`）
- 修改：`App/VideoDetailView.swift`（集成 6 分钟分片弹幕预取与叠加层、倍速菜单、弹幕开关、SponsorBlock 自动跳过/撤销浮层与手动跳过、`NowPlayingController` 生命周期联动及 `.focusedSceneValue` 快捷键绑定）
- 修改：`ARCHITECTURE.md`（同步更新 `BiliAPI`、`BiliMedia`、`App/` 新增核心文件清单）
- 修改：`docs/handoff/EXECUTION_REPORT.md`

## 验证门禁输出（`./Scripts/verify.sh`）
```text
Exit code: 0

=== BiliMac Verification Gates ===
Root: <repo-root>/BiliMac

--- [Gate 1] Running unit tests ---
-> swift test (Packages/BiliWire)
Building for debugging...
[1 / 5]
Build complete! (0.39秒)
Test Suite 'All tests' started at 2026-12-10 20:10:25.046.
Test Suite 'All tests' passed at 2026-12-10 20:10:25.048.
	 Executed 0 tests, with 0 failures (0 unexpected) in 0.000 (0.002) seconds
◇ Test run started.
↳ Testing Library Version: 2403
↳ Target Platform: arm64e-apple-macos14.0
◇ Test "BiliGrpcStatus decodes unpadded Base64 Grpc-Status-Details-Bin including nested Bilibili detail" started.
◇ Test "GrpcFrameCodec round-trips long payload with GZip compression (flag == 1)" started.
◇ Test "BiliGrpcMetadata generates valid non-empty Base64 headers with expected protobuf fields" started.
◇ Test "ProtoWriter and ProtoReader round-trip varint, int64, string, bytes, fixed, and nested messages" started.
◇ Test "GrpcFrameCodec round-trips short payload without compression (flag == 0)" started.
◇ Test "GrpcFrameCodec rejects invalid compression flag and truncated frames" started.
◇ Test "BiliWire version string is non-empty" started.
✔ Test "BiliWire version string is non-empty" passed after 0.001 seconds.
✔ Test "ProtoWriter and ProtoReader round-trip varint, int64, string, bytes, fixed, and nested messages" passed after 0.001 seconds.
✔ Test "BiliGrpcMetadata generates valid non-empty Base64 headers with expected protobuf fields" passed after 0.001 seconds.
✔ Test "BiliGrpcStatus decodes unpadded Base64 Grpc-Status-Details-Bin including nested Bilibili detail" passed after 0.001 seconds.
✔ Test "GrpcFrameCodec round-trips short payload without compression (flag == 0)" passed after 0.001 seconds.
✔ Test "GrpcFrameCodec round-trips long payload with GZip compression (flag == 1)" passed after 0.001 seconds.
✔ Test "GrpcFrameCodec rejects invalid compression flag and truncated frames" passed after 0.001 seconds.
✔ Test run with 7 tests in 0 suites passed after 0.001 seconds.
-> swift test (Packages/BiliAPI)
Building for debugging...
[Pre-planning 1 / 155]
[Planning deferred tasks]
[9 / 32] BiliAPI
[13 / 36] BiliAPI
[21 / 46] BiliAPI
[23 / 46] BiliAPI
[27 / 42] BiliAPI
[32 / 43] BiliAPITests-product
[40 / 51] BiliAPITests-product
[44 / 50] BiliAPITests-product
[46 / 50] BiliAPITests-product
Build complete! (2.98秒)
Test Suite 'All tests' started at 2026-12-10 20:10:29.923.
Test Suite 'All tests' passed at 2026-12-10 20:10:29.924.
	 Executed 0 tests, with 0 failures (0 unexpected) in 0.000 (0.001) seconds
◇ Test run started.
↳ Testing Library Version: 2403
↳ Target Platform: arm64e-apple-macos14.0
◇ Suite "M2 gRPC Client and Read-Only Feeds/Search/Video/Reply Services" started.
◇ Suite "M4 Dynamic, Library, and Video Interaction Services" started.
◇ Test "WbiSigner matches golden vector mixinKey, query filtering, and w_rid" started.
◇ Suite "AccountRouter, CredentialStore, and AuthService Flows" started.
◇ Test "WbiSigner caches mixinKey per calendar day and supports invalidation" started.
◇ Test "AppSigner matches golden vector query sorting and sign" started.
◇ Test "AppSigner preserves special characters and expands array parameters" started.
◇ Test "GrpcClient attaches required metadata headers, authorization, and handles Grpc-Status success & error" started.
◇ Test "BiliAPIError conforms to Sendable and Equatable" started.
◇ Test "DynamicService.fetchFeed decodes video and draw dynamics with offset and hasMore" started.
◇ Suite "M5 Danmaku gRPC and SponsorBlock Tests" started.
◇ Test "InMemoryCredentialStore reads, writes, lists, deletes, and redacts description" started.
◇ Test "DanmakuService computes 6-minute segment index and decodes DmSegMobile gRPC response" started.
◇ Suite "M3 DashSegmentBase Decoding" started.
◇ Test "VideoService.fetchPlayURL decodes both camelCase SegmentBase and snake_case segment_base" started.
✔ Test "BiliAPIError conforms to Sendable and Equatable" passed after 0.001 seconds.
✔ Test "InMemoryCredentialStore reads, writes, lists, deletes, and redacts description" passed after 0.001 seconds.
✔ Test "AppSigner preserves special characters and expands array parameters" passed after 0.001 seconds.
◇ Test "AccountRouter separates AppSign requests (no Cookie) from Web requests (with Cookie)" started.
✔ Test "AppSigner matches golden vector query sorting and sign" passed after 0.003 seconds.
✔ Test "WbiSigner matches golden vector mixinKey, query filtering, and w_rid" passed after 0.003 seconds.
✔ Test "AccountRouter separates AppSign requests (no Cookie) from Web requests (with Cookie)" passed after 0.002 seconds.
◇ Test "MockURLProtocol verifies QR poll state machine 86039 -> 86090 -> 0 and credential persistence" started.
✔ Test "WbiSigner caches mixinKey per calendar day and supports invalidation" passed after 0.003 seconds.
✔ Test "DanmakuService computes 6-minute segment index and decodes DmSegMobile gRPC response" passed after 0.009 seconds.
◇ Test "SponsorBlockService parses HTTP 200 segments, filters invalid ranges, and returns empty array on 404" started.
✔ Test "VideoService.fetchPlayURL decodes both camelCase SegmentBase and snake_case segment_base" passed after 0.009 seconds.
✔ Suite "M3 DashSegmentBase Decoding" passed after 0.009 seconds.
✔ Test "DynamicService.fetchFeed decodes video and draw dynamics with offset and hasMore" passed after 0.010 seconds.
◇ Test "LibraryService covers history cursor, WBI watch later, addToWatchLater CSRF, and favorites" started.
✔ Test "GrpcClient attaches required metadata headers, authorization, and handles Grpc-Status success & error" passed after 0.010 seconds.
◇ Test "FeedService filters non-av cards on recommended feed and decodes popular feed" started.
✔ Test "SponsorBlockService parses HTTP 200 segments, filters invalid ranges, and returns empty array on 404" passed after 0.001 seconds.
◇ Test "SponsorBlockMatcher enforces 0.5s tail guard, anti-loop UUID tracking, and seek-back reset" started.
✔ Test "SponsorBlockMatcher enforces 0.5s tail guard, anti-loop UUID tracking, and seek-back reset" passed after 0.001 seconds.
✔ Suite "M5 Danmaku gRPC and SponsorBlock Tests" passed after 0.010 seconds.
✔ Test "MockURLProtocol verifies QR poll state machine 86039 -> 86090 -> 0 and credential persistence" passed after 0.007 seconds.
◇ Test "BiliEnvelope decodes non-zero API errors and HTTP status errors" started.
✔ Test "FeedService filters non-av cards on recommended feed and decodes popular feed" passed after 0.001 seconds.
◇ Test "SearchService strips HTML highlight tags, detects v_voucher risk control, and fetches suggest" started.
✔ Test "BiliEnvelope decodes non-zero API errors and HTTP status errors" passed after 0.001 seconds.
◇ Test "Nav refreshes WbiSigner, Set-Cookie updates store, spi/buvidActive run once, and logout clears Keychain" started.
✔ Test "LibraryService covers history cursor, WBI watch later, addToWatchLater CSRF, and favorites" passed after 0.001 seconds.
◇ Test "VideoService covers relation query, like/unlike form payload, and tripleAction decoding" started.
✔ Test "Nav refreshes WbiSigner, Set-Cookie updates store, spi/buvidActive run once, and logout clears Keychain" passed after 0.001 seconds.
✔ Suite "AccountRouter, CredentialStore, and AuthService Flows" passed after 0.012 seconds.
✔ Test "VideoService covers relation query, like/unlike form payload, and tripleAction decoding" passed after 0.001 seconds.
✔ Suite "M4 Dynamic, Library, and Video Interaction Services" passed after 0.012 seconds.
✔ Test "SearchService strips HTML highlight tags, detects v_voucher risk control, and fetches suggest" passed after 0.006 seconds.
◇ Test "VideoService decodes detail, related videos, and DASH PlayStreamInfo with try_look rule" started.
✔ Test "VideoService decodes detail, related videos, and DASH PlayStreamInfo with try_look rule" passed after 0.001 seconds.
◇ Test "ReplyService supports both Web reply list and gRPC MainList" started.
✔ Test "ReplyService supports both Web reply list and gRPC MainList" passed after 0.001 seconds.
✔ Suite "M2 gRPC Client and Read-Only Feeds/Search/Video/Reply Services" passed after 0.018 seconds.
✔ Test run with 22 tests in 5 suites passed after 0.018 seconds.
-> swift test (Packages/BiliMedia)
Building for debugging...
[Planning deferred tasks]
[8 / 29] BiliMedia
[10 / 35]
[14 / 35] BiliMedia
[22 / 31] BiliMediaTests-product
[29 / 38] BiliMediaTests-product
[33 / 37] BiliMediaTests-product
[35 / 37] BiliMediaTests-product
Build complete! (2.78秒)
Test Suite 'All tests' started at 2026-12-10 20:10:34.329.
Test Suite 'All tests' passed at 2026-12-10 20:10:34.330.
	 Executed 0 tests, with 0 failures (0 unexpected) in 0.000 (0.001) seconds
◇ Test run started.
↳ Testing Library Version: 2403
↳ Target Platform: arm64e-apple-macos14.0
◇ Test "DanmakuTrackScheduler assigns non-colliding scroll tracks and drops overflow when full" started.
◇ Test "SegmentIndexParser and ByteSpan reject malformed inputs" started.
◇ Test "AVPlayerEngine initial state, playback property mutations, and idempotent shutdown" started.
◇ Test "PlaybackEngineKind covers both avplayer and mpv" started.
◇ Test "SegmentIndexParser parses ISO BMFF sidx version 1 (64-bit time and offset)" started.
◇ Test "DanmakuTrackScheduler manages top and bottom fixed danmaku 4-second lifecycle" started.
◇ Test "NowPlayingController preserves active window ownership token against stale window deactivation" started.
◇ Test "MPVLibraryLoader safely reports unavailable when pointing to non-existent path" started.
◇ Test "SegmentIndexParser parses ISO BMFF sidx version 0 accurately" started.
◇ Test "DashBridge serves HLS v7 master/media playlists, init.mp4, Range 206 segments, and closes cleanly" started.
◇ Test "DanmakuTrackScheduler resets cleanly on seek and respects block filters" started.
◇ Test "MPVPlaybackEngine throws mpvUnavailable cleanly when libmpv is absent and shuts down idempotently" started.
✔ Test "DanmakuTrackScheduler assigns non-colliding scroll tracks and drops overflow when full" passed after 0.001 seconds.
✔ Test "SegmentIndexParser parses ISO BMFF sidx version 1 (64-bit time and offset)" passed after 0.001 seconds.
✔ Test "DanmakuTrackScheduler manages top and bottom fixed danmaku 4-second lifecycle" passed after 0.001 seconds.
✔ Test "PlaybackEngineKind covers both avplayer and mpv" passed after 0.001 seconds.
✔ Test "DanmakuTrackScheduler resets cleanly on seek and respects block filters" passed after 0.001 seconds.
✔ Test "SegmentIndexParser parses ISO BMFF sidx version 0 accurately" passed after 0.001 seconds.
✔ Test "MPVLibraryLoader safely reports unavailable when pointing to non-existent path" passed after 0.001 seconds.
✔ Test "SegmentIndexParser and ByteSpan reject malformed inputs" passed after 0.001 seconds.
✔ Test "NowPlayingController preserves active window ownership token against stale window deactivation" passed after 0.011 seconds.
✔ Test "MPVPlaybackEngine throws mpvUnavailable cleanly when libmpv is absent and shuts down idempotently" passed after 0.023 seconds.
✔ Test "AVPlayerEngine initial state, playback property mutations, and idempotent shutdown" passed after 0.023 seconds.
✔ Test "DashBridge serves HLS v7 master/media playlists, init.mp4, Range 206 segments, and closes cleanly" passed after 0.024 seconds.
✔ Test run with 12 tests in 0 suites passed after 0.024 seconds.
[Gate 1] PASS: All package unit tests passed.

--- [Gate 2] Running full build ---
Building for debugging...
[Planning deferred tasks]
[12 / 35] BiliAPI
[16 / 39] BiliMedia
[18 / 45] BiliAPI
[25 / 55] BiliAPI
[27 / 55] BiliMedia
[32 / 55] BiliAPI
[36 / 53] BiliMedia
[38 / 53] BiliAPI
[44 / 50] BiliMedia
[45 / 50] BiliMacApp-product
[56 / 61] BiliMacApp-product
[57 / 61] BiliMacApp-product
[59 / 61] BiliMacApp-product
Build complete! (3.80秒)
[Gate 2] PASS: Full build succeeded.

--- [Gate 3] Checking architecture docs and module sync ---
[Gate 3] PASS: AGENTS.md and ARCHITECTURE.md exist and reference all 4 modules.

--- [Gate 4] Checking code hygiene ---
[Gate 4] PASS: No forbidden imports, print(, or TODO(blocking) found.

=== ALL 4 GATES PASSED ===
```

## 问题 / 阻塞点（如有）
- 无（全部 4 道门禁一次通过，零错误、零 Swift 6 并发警告，未修改 M1 黄金测试向量，未执行任何 `git commit` 或 `git push`）。

---

## 增量维护记录：2026-12-27 心跳上报、播放记忆与弹幕/字幕持久化修复（对照 PiliPlus-2.2.1）

### 改动文件
- `Packages/BiliAPI/Sources/BiliAPI/VideoService.swift`
- `Packages/BiliAPI/Sources/BiliAPI/LiveService.swift`
- `Packages/BiliAPI/Sources/BiliAPI/LiveTraceService.swift`
- `App/BiliMacApp.swift`
- `App/ArticleAudioViews.swift`
- `App/LiveViews.swift`
- `App/PlayerMoreSettingsSheet.swift`
- `App/VideoDetailView.swift`

### 关键修复内容
1. **视频/番剧心跳与云端续播（对齐 PiliPlus）**：
   - `VideoService.fetchPlaybackProgress` 改用 `.heartbeat` 账号角色；`reportHeartbeat` 仅在 PGC 且 `pgcType > 0` 时附带 `sub_type`。
   - `VideoDetailView` 新增 `allowServerResume` 并行云端进度同步：多 P 默认入口优先按云端 `last_play_cid` 切分 P，跨端云端进度领先本地 `> 10s` 自动更新断点；修复切分 P 异步竞态与起播 `0s` 覆盖；拖动进度条后立即落盘并上报心跳；点击“从头播放”或手动拖回 `< 5s` 清零本地进度。
   - `BiliMacApp` 新增 `biliMainWindowWillHide` 与 `applicationShouldTerminate` + `BiliAppTerminationCoordinator`，关窗隐藏到托盘时自动暂停并上报 `play_type=2`，退出应用前同步落盘并限时 450ms 完成最终心跳（`play_type=4`）。
2. **直播间与专栏历史上报补齐**：
   - 修复 `LiveService.reportRoomEntry` 的 `Origin` / `Referer` 为直播主站域名；`LiveTraceService` 优先使用 `LIVE_BUVID` Cookie，`LiveViews` 心跳失败时自动重置 `seqId` 重新握手 `x25Kn/E`。
   - 新增 `VideoService.reportHistory(aid:type:)`（`/x/v2/history/report`），在 `ArticleReaderViewModel.load()` 加载成功后按 `type=5` 上报专栏阅读历史。
3. **视频播放页弹幕与字幕设置持久化**：
   - `toggleDanmaku()` 实时回写 `settings.danmakuEnabled`。
   - `selectSubtitleTrack(_:)` 持久化 `settings.autoEnableSubtitle` 与 `settings.subtitleLanguagePreference`；新增 `setSubtitleBilingualEnabled(_:)` 使双语字幕开关持久化并立即生效。

### 验证结果
- `swift build --disable-sandbox`：通过（0 错误，无新增并发警告）。
- `./Scripts/package_app.sh`：Release 打包通过，生成 `dist/BiliMac.app`（18 MB），`Assets.car` 完整，`codesign --verify --deep --strict` 校验通过。

---

## 增量维护记录：2026-12-28 杜比/HDR 播放闪屏修复与侧边栏重载闪烁/悬停交互优化

### 改动文件
- `Packages/BiliMedia/Sources/BiliMedia/MPVVideoPlayerView.swift`
- `App/BiliMacApp.swift`

### 关键修复内容
1. **杜比视界 / HDR 播放单帧闪屏修复（`MPVVideoPlayerView.swift`）**：
   - 将离屏 `IOSurface` 缓冲槽从双缓冲（2 槽）升级为三缓冲（3 槽），避免 WindowServer 合成上一帧期间被下一帧提前覆写。
   - 渲染提交前由 `glFlush()` 改为 `glFinish()`，确保高负载杜比/HDR 色调映射着色器完全落入 `IOSurface` 后再交给 `CALayer.contents`。
   - 校验 `mpv_render_context_update` 返回标志位（仅在存在新帧或显式尺寸/重挂强制重绘时渲染并轮换槽位），并收敛 `MPVRenderContainerNSView.mount` / `layout` 的冗余 `requestRedraw()` 调用。
2. **侧边栏重载闪烁消除与模块悬停交互（`BiliMacApp.swift`）**：
   - 将 `lastSectionChangeAt` 从 `@State` 改为非响应式 `SidebarTapTracker`，避免切换或重载侧边栏时触发 `ContentView` 与 `List` 二次重绘闪烁；同时在 `MainWindowBehaviorConfigurator` 缓存窗口外观配置，避免无关设置变更重复刷新窗口背景。
   - 抽出状态隔离的 `SidebarRowView`，为每个侧边栏模块增加独立的鼠标悬停高亮胶囊交互（未选中态悬停显示 `BiliPalette.subtleFillHover` 圆角背景与轻量过渡动画，不触发整栏重绘）。

### 验证结果
- `swift build --disable-sandbox`：通过（0 错误，`Build complete! (14.37s)`）。
- `./Scripts/package_app.sh`：Release 打包通过，生成 `dist/BiliMac.app`（18 MB），`Assets.car`（1.6 MB）完整，`codesign --verify --deep --strict` 校验通过。

---

## 增量维护记录：2026-12-29 移除侧边栏自定义鼠标悬停交互

### 改动文件
- `App/BiliMacApp.swift`

### 关键修复内容
- 移除 `SidebarRowView` 及自定义的侧边栏 `.onHover` 高亮胶囊背景与额外内边距，恢复原生 `List(selection:)` 侧边栏行布局与间距。
- 保留 `SidebarTapTracker` 与 `MainWindowBehaviorConfigurator` 外观缓存，维持侧边栏重载防闪烁修复与再次点击已选模块刷新逻辑。

### 验证结果
- `swift build --disable-sandbox`：通过（0 错误，`Build complete! (14.61s)`）。
- `./Scripts/package_app.sh`：Release 打包通过，生成 `dist/BiliMac.app`（18 MB），`Assets.car`（1.6 MB）完整，`codesign --verify --deep --strict` 校验通过。
