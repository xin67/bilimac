# M3：macOS 原生双内核播放引擎规格书（BiliMedia）

> **适用模块**：`Packages/BiliAPI`（向后兼容字段扩展）、`Packages/BiliMedia`、`App/`  
> **严格约束**：严禁引入 `UIKit` / `OpenGLES` / `CAEAGLLayer`；严禁在编译期硬链接外部 `libmpv.dylib`（必须通过 `dlopen` 运行时动态加载，保证未安装 Homebrew `mpv` 的机器 100% 离线编译与测试通过）；窗口/视图关闭时必须显式调用 `shutdown()` 释放端口与播放器资源。

---

## 1. `BiliAPI` 向后兼容扩展

### 1.1 `DashSegmentBase` 与 `DashMediaStream` 扩展
- 在 `VideoModels.swift` 中新增：
  ```swift
  public struct DashSegmentBase: Codable, Sendable, Equatable {
      public let initialization: String
      public let indexRange: String
  }
  ```
- 为 `DashMediaStream` 增加可选属性 `public let segmentBase: DashSegmentBase?`（默认 `nil`，不破坏 M2 已有构造与测试）。
- 在 `VideoService.swift` 的 `DashStreamPayload` 中兼容 `SegmentBase` / `segment_base`、`Initialization` / `initialization`、`indexRange` / `index_range` 双命名风格解码。

---

## 2. `BiliMedia` 核心架构与双内核实现

### 2.1 统一播放契约（`PlaybackEngine.swift`）
- 定义 `public enum PlaybackState: Sendable, Equatable`：`idle`、`loading`、`ready`、`playing`、`paused`、`ended`、`failed(String)`。
- 定义 `public struct MediaTrackDescriptor: Sendable, Equatable`：`urls: [URL]`（主地址 + 备用地址）、`bandwidth: Int`、`codecs: String`、`width: Int`、`height: Int`、`initializationRange: String?`、`indexRange: String?`。
- 定义 `public struct MediaPlaybackSource: Sendable, Equatable`：`video: MediaTrackDescriptor`、`audio: MediaTrackDescriptor?`、`referer: URL`、`userAgent: String`、`startTime: Double`。
- 完善 `@MainActor public protocol PlaybackEngine: AnyObject`：
  - 状态属性：`engineKind: PlaybackEngineKind`、`state: PlaybackState`、`currentTime: Double`、`duration: Double`、`bufferedRanges: [ClosedRange<Double>]`、`videoSize: CGSize`、`rate: Float`、`volume: Float`、`isMuted: Bool`。
  - 控制方法：`load(_ source: MediaPlaybackSource) async throws`、`play()`、`pause()`、`seek(to seconds: Double) async -> Bool`、`shutdown()`。

### 2.2 MP4 `sidx` 索引盒解析器（`SegmentIndexParser.swift`）
- 定义 `public struct ByteSpan: Sendable, Equatable`（解析 `"lower-upper"` 字符串，提供 `lower`、`upper`、`count`）。
- 定义 `public struct IndexedSegment: Sendable, Equatable`（`bytes: ByteSpan`、`seconds: Double`）。
- 实现 `SegmentIndexParser.parse(_ data: Data, beginning: Int64) throws -> (start: Double, segments: [IndexedSegment])`：
  - 遍历 ISO BMFF Box 查找 `sidx`（`0x73696478`），支持 `version == 0`（32 位时间/偏移）与 `version == 1`（64 位时间/偏移）。
  - 计算每个分片的绝对字节范围（`cursor` 从 `beginning + boxEnd + firstOffset` 累加）与秒级时长（`Double(ticks) / Double(timescale)`）。
  - 边界与溢出校验不通过时抛出 `SegmentIndexError.malformed`。

### 2.3 macOS 本地 Loopback HLS 代理（`DashBridge.swift`）
将 B 站分离的 DASH 音视频流无损转换为 `AVPlayer` 原生支持的本地 HLS v7 流：
- 使用 `Network.framework`（`NWListener`）仅绑定 `127.0.0.1` 随机端口，路径前缀包含随机 `UUID` Token 防止本机越权访问。
- `start(source: MediaPlaybackSource) async throws -> URL`：
  1. 并行拉取视频轨与音频轨（如有）的 `indexRange` 字节（附带 `Referer`、`User-Agent`、`Range: bytes=...`），经 `SegmentIndexParser` 生成分片表。
  2. 启动本地监听器并返回 `http://127.0.0.1:<port>/<token>/master.m3u8`。
- 路由处理（支持 `GET` 与 `HEAD`，支持 `Range` 206 响应与 `backupURL` 自动回退）：
  - `/<token>/master.m3u8`：输出 `#EXTM3U` / `#EXT-X-VERSION:7`，含 `#EXT-X-MEDIA:TYPE=AUDIO,...`（当存在独立音轨）与 `#EXT-X-STREAM-INF` 指向 `v/index.m3u8`。
  - `/<token>/v/index.m3u8` 与 `/<token>/a/index.m3u8`：输出 `#EXT-X-PLAYLIST-TYPE:VOD`、`#EXT-X-MAP:URI="init.mp4"` 与各 `#EXTINF` + `{i}.m4s`。
  - `/<token>/{v|a}/init.mp4` 与 `/<token>/{v|a}/{i}.m4s`：按需向 B 站 CDN 拉取对应 `ByteSpan` 并回传（`video/mp4` / `audio/mp4`）。
- `close()`：立即取消 `NWListener`、所有活跃 `NWConnection` 与上游下载 `Task`，确保零端口与连接泄漏。

### 2.4 `AVPlayerEngine.swift`（主力原生低功耗内核）
- 标记 `@MainActor @Observable`（或 `ObservableObject`）并遵守 `PlaybackEngine`。
- `load(_ source:)`：先关闭旧的 `DashBridge`；若 `source` 包含 `initializationRange` 与 `indexRange`，启动 `DashBridge` 得到本地 `master.m3u8` 创建 `AVPlayerItem`；否则使用带 `AVURLAssetHTTPHeaderFieldsKey`（含 `Referer`/`User-Agent`）的 `AVURLAsset` 直接加载。
- 通过 `addPeriodicTimeObserver`（0.25s 间隔）与 KVO 更新 `currentTime`、`duration`、`bufferedRanges`、`videoSize`、`state`。
- `shutdown()`：移除时间观察者、清空 `AVPlayerItem`、关闭 `DashBridge` 并重置状态为 `.idle`。

### 2.5 `MPVLibraryLoader.swift` & `MPVPlaybackEngine.swift`（运行时动态插件化内核）
- **`MPVLibraryLoader`**：使用 `dlopen` / `dlsym` 运行时按序探测环境变量 `BILIMAC_LIBMPV_PATH`、`/opt/homebrew/lib/libmpv.dylib`、`/usr/local/lib/libmpv.dylib`。
  - 暴露 `public static var isAvailable: Bool` 与 `resolvedPath: String?`。
  - 绑定核心 C 符号：`mpv_create`、`mpv_set_option_string`、`mpv_initialize`、`mpv_command`、`mpv_set_property_string`、`mpv_get_property`、`mpv_wait_event`、`mpv_terminate_destroy`、`mpv_error_string`。
- **`MPVPlaybackEngine`**：遵守 `PlaybackEngine`；初始化时配置 macOS 推荐参数（`hwdec=videotoolbox`、`ao=audiounit`、`vo=libmpv`、`keep-open=yes`、`cache=yes`、`video-sync=audio`、`sub-auto=no`），支持通过 `audio-file` 加载独立音轨并通过 `http-header-fields` 注入 `Referer` 与 `User-Agent`。
  - 若本机未检测到 `libmpv.dylib`，`load(_:)` 抛出清晰错误 `BiliMediaError.mpvUnavailable`（提示安装 `brew install mpv`），上层可自动无缝回退到 `AVPlayerEngine`。

### 2.6 macOS 原生播放器视图（`BiliVideoPlayerView.swift`）
- 提供 `NSViewRepresentable` 封装 `AVKit.AVPlayerView`（`controlsStyle = .inline`、`allowsPictureInPicturePlayback = true`、`showsFullScreenToggleButton = true`）。
- 仅使用 AppKit / AVKit / SwiftUI 原生组件，无任何 `UIKit` 或 `OpenGLES` 依赖。

---

## 3. `App/` 真实播放接入

- 将 `VideoDetailPlaceholderView.swift` 升级（或替换为 `VideoDetailView.swift`）：
  - 加载详情后自动调用 `VideoService.fetchPlayURL` 获取当前分 P 的 DASH 流。
  - 实现流选择逻辑（优先匹配当前选定画质 `qn`，默认兼容 AVC/HEVC 供 `AVPlayer` 硬解，音频取最高码率）。
  - 顶部嵌入 16:9 的 `BiliVideoPlayerView`，下方工具栏提供**画质切换菜单**、**播放内核选择（AVPlayer / mpv，未检测到 libmpv 时显示状态并自动回退 AVPlayer）**、**分 P 切换**。
  - 在 `.onDisappear` 中必须调用 `engine.shutdown()`。

---

## 4. 单元测试要求（`BiliMediaTests` & `BiliAPITests`）

1. **`BiliAPITests`**：验证 `VideoService.fetchPlayURL` 正确解码 `SegmentBase`（含驼峰与下划线双命名）。
2. **`BiliMediaTests`**：
   - `SegmentIndexParserTests`：构造标准 ISO BMFF `sidx` version 0 与 version 1 二进制数据，断言分片数量、每个分片的精确字节区间与秒级时长，以及畸形数据抛出 `.malformed`。
   - `DashBridgeTests`：使用自定义注入的模拟字节读取器（不依赖公网），启动真实本地 `127.0.0.1` 端口，用 `URLSession` 请求 `master.m3u8`、`v/index.m3u8`、`v/init.mp4`、`v/0.m4s` 并校验 HLS 标签与 `Range` 206 响应，随后验证 `close()` 正常释放端口。
   - `MPVLibraryLoaderTests`：验证指向不存在路径时安全返回不可用且不崩溃。
   - `AVPlayerEngineTests`：验证初始状态、音量/静音/倍速属性变更及 `shutdown()` 幂等清理。
