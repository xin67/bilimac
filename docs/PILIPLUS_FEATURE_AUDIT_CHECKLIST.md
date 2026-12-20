# BiliMac × PiliPlus 全量功能分阶段核查清单（双 Agent 独立审查版）

> **来源对照**：PiliPlus 功能清单（`feat` / `opt` / `fix` / `功能` 全量条目）  
> **目标项目**：`BiliMac`（macOS 原生 Swift 6 / SwiftUI + Liquid Glass 客户端）  
> **创建日期**：2026-12-18  

---

## 一、防失焦分阶段核查与双 Agent 独立审查协议

为避免单次核查条目过多导致模型注意力衰减、漏检或“假阳性打勾”，全量功能按业务域拆分为 **7 个独立阶段（Phase 1 – Phase 7）**，每阶段控制在 **5–34 项** 内，并强制执行 **执行 + 独立审查** 双 Agent 闭环：

### 1. 阶段执行纪律
- **单次只查一个阶段**：每次核查任务仅限处理当前 1 个 Phase，未通过独立审查前不得进入下一 Phase。
- **证据驱动，禁止口头确认**：每一条标记为 `✅` 或 `🟡` 的条目，必须填写精确代码证据（`文件路径:行号` + 关键符号名 + UI 入口到 API/行为的完整链路）。
- **明确区分平台差异**：原清单含少量 Android/移动端专属项（如横屏适配、安卓 `loudnorm`），在 macOS 上需明确评估是否已有等价桌面体验（如窗口自适应、mpv 响度归一化、触控板触觉反馈），确属移动端独占才可标为 `➖`。

### 2. 双 Agent 角色与审查门禁

| 角色 | 职责 | 隔离要求 |
| :--- | :--- | :--- |
| **Agent A（执行核查 Agent）** | 逐条检查本阶段清单，定位源码与 UI 绑定链路，填写状态、代码证据与缺口说明；如需修复则完成修复与编译验证。 | 只专注当前 Phase，逐项落盘到本文件。 |
| **Agent B（独立审查 Agent）** | **必须在新上下文 / 独立子 Agent 中启动**，不信任 Agent A 的口头结论，独立读取源码进行**对抗式复核**，重点抓假阳性与脱钩按钮。 | 严禁复用 Agent A 对话上下文；必须独立读文件核验。 |

### 3. Agent B 独立审查必查清单（4 条红线）
1. **防脱钩检查**：UI 按钮是否存在空回调（`{}` / `{ _ in }`）、未绑定 `@Action`、或仅弹出未实现提示？
2. **防半成品检查**：`BiliAPI` 层写了 Service 方法，但 `App/` 视图层是否真正调用并渲染了结果？
3. **防状态不同步检查**：点赞、投币、收藏、追番、拉黑、置顶等写操作后，UI 状态与再次进入后的 API 读取是否一致？
4. **防误标 N/A 检查**：标记为 `➖ macOS 不适用` 的条目，是否真的无法在 macOS 上通过桌面交互等价实现？

### 4. 状态图例
- `⬜ 待核查`：尚未开始
- `✅ 已实现`：UI 入口 + 业务逻辑 + API/本地能力全链路闭环且已验证
- `🟡 部分实现`：核心可用，但缺少子功能、交互细节或存在已知缺陷（需在备注写明缺口）
- `❌ 未实现`：尚未开发或按钮完全脱钩
- `➖ macOS 不适用`：移动端专属能力且无桌面端等价场景（需说明理由）

---

## 二、总进度看板

| 阶段 | 模块主题 | 条目数 | Agent A 核查 | Agent B 独立审查 | 审查结论 |
| :--- | :--- | :---: | :---: | :---: | :---: |
| **Phase 1** | 推荐流、发现页、搜索与全局模式 | 16 | ✅ 已完成（16✅ / 0🟡） | ✅ 已独立复核并完成修复 | ✅ PASS（全量闭环） |
| **Phase 2** | 视频播放核心、手势控制与高级播放特性 | 31 | ✅ 已完成修复与打包实测（23✅ / 6🟡 / 2❌） | ✅ 独立复核 + Computer Use 实测验证 | ✅ 核心闭环（余 6🟡 / 2❌ 高成本/平台项） |
| **Phase 3** | 弹幕、字幕与视频/番剧详情页互动 | 21 | ✅ 已完成全量修复与打包实测（21✅ / 0🟡 / 0❌） | ✅ 独立复核 + Computer Use 实测验证 | ✅ PASS（14 项缺口全量闭环） |
| **Phase 4** | 评论系统与楼中楼互动 | 16 | ✅ 已完成全量修复与打包实测（16✅ / 0🟡 / 0❌） | ✅ 独立复核 + Computer Use 实测验证 | ✅ PASS（15 项缺口全量闭环） |
| **Phase 5** | 动态、专栏与图文内容生态 | 14 | ✅ 已完成全量修复与打包实测（14✅ / 0🟡 / 0❌） | ✅ 独立复核 + Computer Use 实测验证 | ✅ PASS（全量闭环，含 3 项缺陷修复） |
| **Phase 6** | 直播模块 | 5 | ✅ 已完成全量修复与打包实测（5✅ / 0🟡 / 0❌） | ✅ 独立复核 + Computer Use 实测验证 | ✅ PASS（5 / 5 全部闭环） |
| **Phase 7** | 账号安全、个人中心、收藏/历史、私信与设置 | 36 | ✅ 已完成全量修复与打包实测（36✅ / 0🟡 / 0❌） | ✅ 独立复核 + Computer Use 实测验证 | ✅ PASS（36 / 36 全部闭环） |

---

## Phase 1：推荐流、发现页、搜索与全局模式（16 项）

> **重点核查目录**：`App/FeedViews.swift`、`App/PgcViews.swift`、`App/LiveViews.swift`、`App/SettingsView.swift`、`Packages/BiliAPI/`

| ID | 来源 | 功能条目 | 状态 | 代码证据（文件:行号） | 缺口 / 备注 | Agent B 复核 |
| :--- | :---: | :--- | :---: | :--- | :--- | :---: |
| P1-01 | 功能 | 推荐视频列表 (app端) | ✅ | `App/FeedViews.swift:199-218,336-355`; `Packages/BiliAPI/Sources/BiliAPI/FeedService.swift:238-295`; `App/SettingsView.swift:583`; `App/BiliMacApp.swift:739` | 接入 `app.bilibili.com/x/v2/feed/index` 与 App 签名，设置页支持开关切换并触发刷新，失败/空结果自动回退 Web 端（含 `loadMore`）。 | ✅ |
| P1-02 | 功能 | 最热视频列表（综合热门/排行/每周必看/入站必刷） | ✅ | `App/FeedViews.swift:21-28,246-285,358-363`; `Packages/BiliAPI/Sources/BiliAPI/FeedService.swift:315-415` | 4 个子标签完整接入，含分页缓存、排行榜分区切换与每周必看期数选择。 | ✅ |
| P1-03 | 功能 | 热门直播 | ✅ | `App/LiveViews.swift:11-18,147-168,202`; `Packages/BiliAPI/Sources/BiliAPI/LiveService.swift:203` | 直播「推荐」页完整接入分页加载与卡片直达直播间。 | ✅ |
| P1-04 | 功能 | 番剧列表 | ✅ | `App/PgcViews.swift:8-80,174` | 支持索引发现（按番剧/国创/电影/纪录片等分类）、放送时间表、我的追番/追剧。 | ✅ |
| P1-05 | 功能 | 屏蔽黑名单内用户视频 | ✅ | `App/AppSettings.swift:949-972`; `App/BiliMacApp.swift:723-726,760,813-825`; `App/FeedViews.swift:93-100,127-138`; `Packages/BiliAPI/Sources/BiliAPI/AccountSecurityService.swift:439` | **已修复**：启动及登录态切换时自动分页拉取 B 站服务端黑名单（最多 5 页/250 人）并合并至 `blockedUpMids` / `blockedUpNames`，与推荐流及详情页相关视频过滤全链路打通。 | ✅ 已修闭环 |
| P1-06 | 功能 | 无痕模式（播放视为未登录） | ✅ | `App/AccountSecurityViews.swift:54,302-303,403,437`; `Packages/BiliAPI/Sources/BiliAPI/AccountRouter.swift:106-115,160-165,198-203,249,468-478`; `Packages/BiliAPI/Sources/BiliAPI/BiliCredentials.swift:37-39`; `Packages/BiliAPI/Sources/BiliAPI/VideoService.swift:517,652,707,748,790,1043,1085` | `.anonymousOverride` 阻断回退 `.main`、剥离 App `Cookie` 与 `access_key` 并拦截心跳上报；已按 Agent B 建议加固 `BiliCredentials.isAnonymousOverride` 同时校验 `accessKey` 为空。 | ✅ |
| P1-07 | 功能 | 游客模式（推荐视为未登录） | ✅ | `App/AccountSecurityViews.swift:302-303,437`; `Packages/BiliAPI/Sources/BiliAPI/AccountRouter.swift:106-115,468-478`; `Packages/BiliAPI/Sources/BiliAPI/FeedService.swift:212,261,329,348` | 通过分域路由将 `.recommend` 设为 `.anonymousOverride`，推荐/热门流全部经 `role: .recommend` 路由，不携带主账号登录态。 | ✅ |
| P1-08 | 功能-搜索 | 热搜（含完整榜单与刷新） | ✅ | `App/FeedViews.swift:669-672,777-810,1655-1715,1930-2025` | 双栏发现页展示热搜前 10、支持独立刷新，并有 `SearchFullTrendingSheetView` 展示 30 条完整置顶/热搜榜。 | ✅ |
| P1-09 | 功能-搜索 | 搜索历史（记录/删除/清空/无痕/导入导出） | ✅ | `App/FeedViews.swift:678-687,882,970-1015,1750-1840,2027-2110` | 支持记录、单条删除、清空确认、无痕搜索开关及 JSON 合并/覆盖导入导出。 | ✅ |
| P1-10 | 功能-搜索 | 默认搜索词 | ✅ | `App/FeedViews.swift:673,689-695,779-781,874-877` | 接入 `SearchM27Service.fetchSearchDefaultWord()`，展示为搜索框占位词并在空输入提交时自动搜索该词。 | ✅ |
| P1-11 | 功能-搜索 | 投稿、番剧、直播间、用户搜索（含影视/专栏） | ✅ | `App/FeedViews.swift:640-649,890-951,1490-1580` | 6 类标签（视频/番剧/影视/直播间/用户/专栏）均已接入分页搜索、卡片渲染与详情页导航。 | ✅ |
| P1-12 | 功能-搜索 | 视频搜索排序、按时长筛选 | ✅ | `App/FeedViews.swift:651-656,891-901,1276-1298` | `SearchOrder` 与 `SearchDurationFilter` 选择器完整绑定 `.onChange` 触发重搜与分页透传。 | ✅ |
| P1-13 | feat | 筛选搜索（发布时间/分区/用户类型/专栏分类等） | ✅ | `App/FeedViews.swift:654-663,891-950,1287-1370` | 补齐视频发布时间/分区、用户排序/类型、专栏排序/分区多维度筛选器并绑定重搜。 | ✅ |
| P1-14 | feat | 搜索用户动态 | ✅ | `Packages/BiliAPI/Sources/BiliAPI/DynamicService.swift:426-456`; `App/Batch4Views.swift:225-256,315-332`; `App/UserSpaceView.swift:335-355,468-484`; `App/BiliMacApp.swift:646-650` | **已修复**：新增 `DynamicService.fetchDynamicDetail(id:)`，空间搜动态结果项支持点击拉取完整动态详情（含兜底构造）并通过 `onOpenDynamic` 推入 `DynamicDetailView`。 | ✅ 已修闭环 |
| P1-15 | feat | 视频 TAG（展示与点击检索） | ✅ | `App/VideoDetailView.swift:183,533,554,3677-3701`; `App/BiliMacApp.swift:622-627`; `Packages/BiliAPI/Sources/BiliAPI/VideoService.swift:1100-1145` | 详情页拉取并渲染视频 TAG，点击重置导航栈切至搜索页并自动执行该 TAG 搜索（无回调时兜底复制）。 | ✅ |
| P1-16 | feat | 屏蔽带货动态/评论（及推荐流推广过滤） | ✅ | `App/DynamicFeedView.swift:1262-1275`; `App/ArticleAudioViews.swift:12-38,81-89,165-171`; `App/BiliMacApp.swift:666-682`; `App/CommentsPanelView.swift:38-68` | **已修复**：`DynamicDetailView` 与 `ArticleReaderView` / `ArticleReaderViewModel` 均已注入 `settings`，动态与专栏评论区现已完整应用 `blockCommercialComments` 及自定义屏蔽词策略。 | ✅ 已修闭环 |

**Phase 1 签收区**
- Agent A 初查：`14✅ / 2🟡`
- Agent B 独立审查：`REJECT -> 纠偏为 13✅ / 3🟡`（拦截 P1-14 交互断层）
- 修复后最终状态：**`✅ PASS（16 / 16 全部闭环）`**，已通过 `swift build --product BiliMacApp` 编译验证（未打包 `.app`）。

---

## Phase 2：视频播放核心、手势控制与高级播放特性（31 项）

> **重点核查目录**：`App/VideoDetailView.swift`、`App/LiquidGlassPlayerOverlay.swift`、`App/PlayerFullscreenHost.swift`、`App/PlaybackCommands.swift`、`App/PlaybackQueueManager.swift`、`App/DownloadCastViews.swift`、`App/PlayerM21M23Views.swift`、`App/Batch4Views.swift`、`Packages/BiliMedia/`

| ID | 来源 | 功能条目 | 状态 | 代码证据（文件:行号） | 缺口 / 备注 | Agent B 复核 |
| :--- | :---: | :--- | :---: | :--- | :--- | :---: |
| P2-01 | 功能-播放 | 双击快进/快退（或键盘/触控板等价操作） | 🟡 | `App/PlaybackCommands.swift:68-78`; `App/VideoDetailView.swift:956-961`; `App/LiquidGlassPlayerOverlay.swift:364-371` | 已有 `Cmd+←/→` 快退/快进 5 秒及 Toast 提示，但画面双击仅绑定全屏，缺少左右侧双击快进/快退与自定义步长。 | 🟡 维持 |
| P2-02 | 功能-播放 | 双击播放/暂停（及单击/空格） | ✅ | `App/LiquidGlassPlayerOverlay.swift:372-374,513`; `App/PlaybackCommands.swift:60-64`; `App/VideoDetailView.swift:922-930` | 单击画面（非弹幕命中时）与空格键均可切换播放/暂停，双击切换全屏，符合 macOS 桌面播放器交互规范。 | ✅ |
| P2-03 | 功能-播放 | 垂直方向调节亮度/音量（macOS 音量/快捷键） | 🟡 | `App/PlaybackCommands.swift:82-117`; `App/VideoDetailView.swift:963-975`; `App/LiquidGlassPlayerOverlay.swift:1075-1083` | **已增强**：现已完整支持 `Cmd+↑/↓` 调音量、`Cmd+Opt+M` 静音及 `Cmd+Opt+↑/↓/0` 调节/重置画面亮度（桌面端快捷键闭环，仅无触屏垂直滑动手势）。 | 🟡 已增强 |
| P2-04 | 功能-播放 | 垂直方向上滑全屏、下滑退出全屏（macOS 全屏切换） | ✅ | `App/LiquidGlassPlayerOverlay.swift:364-371,1020-1049`; `App/PlayerFullscreenHost.swift:14-23,358-402` | macOS 桌面端完整支持双击画面、底栏按钮、`F`/`Shift+F`/`Esc` 进入与退出全屏。 | ✅ |
| P2-05 | 功能-播放 | 水平方向手势快进/快退 | 🟡 | `App/LiquidGlassPlayerOverlay.swift:288-303` | 仅支持底部进度条区域 `DragGesture` 拖动跳转，未支持在视频画面区域水平拖动手势快进/快退。 | 🟡 维持 |
| P2-06 | 功能-播放 | 全屏方向设置（macOS 原生全屏/窗口内全屏） | ✅ | `App/PlayerFullscreenHost.swift:14-49,358-453`; `App/LiquidGlassPlayerOverlay.swift:1034-1049` | 支持原生独立 Space 全屏（`inAppOnly: false`）与窗口内无边框全屏（`inAppOnly: true`），支持右键菜单及 `Shift+F` 无缝互切。 | ✅ |
| P2-07 | 功能-播放 | 倍速选择 / 长按 2 倍速 | ✅ | `App/LiquidGlassPlayerOverlay.swift:366-390,948-977`; `App/VideoDetailView.swift:942-955`; `App/PlaybackCommands.swift:102-118`; `App/PlayerM21M23Views.swift:246-298` | **已修复**：新增画面长按（0.35s）临时 2.0x 倍速播放与顶部 Clear Glass「2.0x 倍速播放中」胶囊提示，松手自动恢复原倍速。 | ✅ 已修闭环 |
| P2-08 | 功能-播放 | 硬件加速（VideoToolbox 硬解） | ✅ | `Packages/BiliMedia/Sources/BiliMedia/MPVPlaybackEngine.swift:64,241`; `Packages/BiliMedia/Sources/BiliMedia/PlayerM22MediaExtras.swift:213-223`; `App/VideoDetailView.swift:735` | libmpv 支持 `hwdec=auto-safe`/`no` 及自定义硬解模式配置，AVPlayer 默认原生 VideoToolbox 硬解。 | ✅ |
| P2-09 | 功能-播放 | 画质选择（含大会员/高清画质切换） | ✅ | `App/LiquidGlassPlayerOverlay.swift:980-1003,1068-1073`; `App/VideoDetailView.swift:2383-2387` | 支持播放浮层实时切换清晰度并保持当前进度重载，支持默认画质预设与 1080P 试用策略。 | ✅ |
| P2-10 | 功能-播放 | 音质选择（Hi-Res / 杜比 / 标准等） | ✅ | `App/VideoDetailView.swift:704-708,2356-2377`; `App/PlayerMoreSettingsSheet.swift:298-328` | 支持 DASH 独立音轨（Hi-Res / 杜比 / 标准）选择并保持进度切换，支持音频忽略 CDN 策略。 | ✅ |
| P2-11 | 功能-播放 | 解码格式选择（AVC / HEVC / AV1） | ✅ | `App/LiquidGlassPlayerOverlay.swift:923-945,1059-1066`; `App/VideoDetailView.swift:700-702` | 浮层支持自动/AVC/HEVC/AV1 实时切换并保持当前进度重载。 | ✅ |
| P2-12 | 功能-播放 | 记忆播放（断点续播与进度上报） | ✅ | `App/VideoDetailView.swift:47-48,502-517,573-578,645-659,949-954,1287-1293,1494-1496,1531-1552` | `PlaybackMemoryStore` 本地持久化分P/番剧进度，支持续播提示与“从头播放”，并按 5s 节流及暂停/结束时上报 B 站心跳。 | ✅ |
| P2-13 | 功能-播放 | 视频比例：高度/宽度适应、填充、包含等 | ✅ | `Packages/BiliMedia/Sources/BiliMedia/MPVPlaybackEngine.swift:12-60`; `App/VideoDetailView.swift:249-265,2055-2075`; `App/LiquidGlassPlayerOverlay.swift:1005-1035` | **已修复并实测**：对齐 PiliPlus 实现 5 档比例（自动适应 / 裁剪铺满 / 拉伸填充 / 16:9 / 4:3），同步驱动 MPV（`keepaspect`/`panscan`/`video-aspect-override`）与 AVPlayer，底栏升级为 Liquid Glass 下拉菜单。 | ✅ 已修实测 |
| P2-14 | feat | 播放全部 / 继续播放 / 倒序播放 | ✅ | `App/PlaybackQueueManager.swift:11-175`; `App/LibraryViews.swift:551-595,996-1040`; `App/PgcViews.swift:411,432,1511-1531` | **已修复并实测**：`PlaybackQueueManager` 新增 `isReversed` 与 `toggleReverseOrder()`；稍后再看与收藏夹新增 Liquid Glass「倒序播放」胶囊按钮，实测点击后直接从末位倒序起播并显示「稍后再看 (倒序) 1 / 3」。 | ✅ 已修实测 |
| P2-15 | opt | PIP（系统原生画中画） | 🟡 | `Packages/BiliMedia/Sources/BiliMedia/PlayerM22MediaExtras.swift:8-60`; `App/VideoDetailView.swift:2026-2043,2626` | **Agent B 纠偏降级**：仅 AVPlayer 接入 `AVPictureInPictureController` 原生画中画，默认 MPV 内核仅回退置顶迷你窗而非系统原生 PiP。 | 🟡 降级 |
| P2-16 | opt | 亮度调节 | ✅ | `Packages/BiliMedia/Sources/BiliMedia/MPVPlaybackEngine.swift:66,245-252`; `App/VideoDetailView.swift:256,966-975,2630-2645`; `App/PlayerMoreSettingsSheet.swift:158-192`; `App/PlaybackCommands.swift:99-117` | **已修复并实测**：MPV（`brightness` -50...50）与 AVPlayer（`.brightness()`）双内核接入；「更多设置 -> 画面与线路」新增原生滑块与重置按钮，实测拖动至 `+25%` 画面实时变亮且点击「重置」恢复默认，并支持 `Cmd+Opt+↑/↓/0`。 | ✅ 已修实测 |
| P2-17 | opt | 视频播放（流畅度/音画同步/切集稳定性） | ✅ | `Packages/BiliMedia/Sources/BiliMedia/MPVPlaybackEngine.swift:233-299`; `App/VideoDetailView.swift:1237-1270,1640-1662` | 采用 `edl://` 原子合流 DASH 音视频与 `video-sync=audio`，切集/退出时完整取消异步任务并重置弹幕/空降/状态机。 | ✅ |
| P2-18 | opt | 防止 bottomsheet 遮挡全屏视频（macOS 弹窗/面板适配） | ✅ | `App/PlayerFullscreenHost.swift:14-60`; `App/VideoDetailView.swift:2840-2885` | **已修复**：`VideoPlayerModalSheetsModifier` 增加 `isFullscreenHost` 路由门禁并同时挂载至 `FullscreenPlayerRootView`，全屏状态下触发「更多设置/投屏/GIF/倍速」等弹窗直接在全屏 Space 内正确弹出，不再掉到后台主窗口。 | ✅ 已修闭环 |
| P2-19 | feat | DLNA 投屏 | ✅ | `App/DownloadCastViews.swift:1322-1660`; `App/VideoDetailView.swift:2085-2094` | 完整实现 UDP SSDP 多播设备发现、XML `AVTransport` 解析（含乐播兼容）、SOAP `SetAVTransportURI` + `Play`、手动输入及 AirPlay 路由选择。 | ✅ |
| P2-20 | feat | 离线缓存/播放 | ✅ | `App/DownloadCastViews.swift:12-70,821-986`; `App/VideoDetailView.swift:2096-2120` | 支持有界并发（2）双轨 DASH 下载、AVAssetExportSession 合成 MP4、同步存档弹幕/字幕、失败批量重试及 `LocalVideoPlayerSheet` 离线播放。 | ✅ |
| P2-21 | feat | 播放音频（后台听音频/纯音频模式/音频区） | ✅ | `Packages/BiliMedia/Sources/BiliMedia/MPVPlaybackEngine.swift:65,244,310-316`; `App/VideoDetailView.swift:2018-2040,2645-2661`; `App/M27M28Views.swift:9-155` | **已修复并实测**：对齐 PiliPlus `onlyPlayAudio` 逻辑，切换纯音频时同步下发 MPV `vid=no` 并禁用 AVPlayer 视频轨，实测弹出「已切换为纯音频模式（已关闭视频解码轨）」并可一键「恢复视频画面」。 | ✅ 已修实测 |
| P2-22 | feat | 跳过番剧片头/片尾 | ✅ | `App/AppSettings.swift:198-202,408-416`; `App/SettingsView.swift:828-855`; `App/VideoDetailView.swift:1395-1415,1770-1785` | **已修复并实测**：新增 `skipIntroOutroOnlyForBangumi`（默认开启）与设置页「仅对番剧/影视自动跳过片头/片尾」开关，精准门禁仅对番剧/影视生效（避免误跳普通投稿视频）。 | ✅ 已修实测 |
| P2-23 | feat | 安卓端 `loudnorm` 适配（核查 macOS 响度归一化支持） | ✅ | `Packages/BiliAPI/Sources/BiliAPI/PlayerM22Services.swift:95-146`; `Packages/BiliMedia/Sources/BiliMedia/PlayerM22MediaExtras.swift:207,242-243`; `App/SettingsView.swift:735-736`; `App/VideoDetailView.swift:727-729`; `Packages/BiliMedia/Sources/BiliMedia/MPVPlaybackEngine.swift:256-260` | macOS libmpv 内核已完整接入 `af=lavfi=[loudnorm=...]` 响度均衡滤镜与设置页开关/自定义参数。 | ✅ |
| P2-24 | feat | 视频截取动图（GIF / 片段导出） | 🟡 | `App/PlayerM21M23Views.swift:11-95`; `Packages/BiliMedia/Sources/BiliMedia/PlayerMediaExtras.swift:146-185`; `App/PlayerMoreSettingsSheet.swift:57-65` | 已接入起止时间/FPS/宽度配置及 ImageIO GIF 导出；但仅支持 AVPlayer `AVAsset` 抽帧，默认 MPV 内核下 `asset == nil` 无法直接导出（提示切换 AVPlayer）。 | 🟡 维持 |
| P2-25 | feat | AI 原声翻译 | ❌ | 全局检索 `aiAudio\|原声翻译\|dubbing\|translateAudio` 无命中 | 未实现 B 站 AI 原声翻译音轨拉取、切换与 UI 入口。 | ❌ 维持 |
| P2-26 | feat | 播放课堂视频（Cheese 课程） | ❌ | `App/Batch4Views.swift:97-109,535-536`; `Packages/BiliAPI/Sources/BiliAPI/SpaceExtendedService.swift:112-144`; `Packages/BiliAPI/Sources/BiliAPI/LibraryExtendedService.swift:302-334` | 仅在空间/收藏扩展弹窗中静态展示课程标题文本列表，无点击跳转、无课程分集列表、无 `/pugv/player/web/playurl` 播放接口。 | ❌ 维持 |
| P2-27 | feat | 互动视频（分支剧情选择） | ✅ | `App/PlayerM21M23Views.swift:197-242`; `App/VideoDetailView.swift:591-600,1385-1388,2689-2697` | 完整支持剧情节点拉取、片尾前 6 秒弹出 Clear Glass 分支选择浮层并按所选分支切换 `cid` 续播。 | ✅ |
| P2-28 | feat | 高能进度条 | ✅ | `App/VideoDetailView.swift:1645,1681`; `Packages/BiliAPI/Sources/BiliAPI/VideoService.swift:1147-1198`; `App/LiquidGlassPlayerOverlay.swift:64-65,100,209-216` | 自动拉取高能曲线数据并在播放进度条上方叠加绘制实时高能曲线。 | ✅ |
| P2-29 | feat | 滑动跳转预览视频缩略图（雪碧图预览） | ✅ | `App/VideoshotPreviewView.swift:11-80`; `App/LiquidGlassPlayerOverlay.swift:304-329`; `App/VideoDetailView.swift:1259,1649,1679` | 完整实现雪碧图预取缓存、按时间戳裁剪帧图，悬停或拖动进度条时实时浮现缩略图预览卡片。 | ✅ |
| P2-30 | feat | 显示视频分段信息（章节标记） & SponsorBlock 空降助手 | ✅ | 章节：`App/PlayerAdvancedViews.swift:40-87`, `App/VideoDetailView.swift:1680`；空降：`App/PlayerBatch2Views.swift:9-65`, `App/VideoDetailView.swift:937-941,1042-1054,1674-1676` | 章节看点条支持当前章节高亮与点击跳转；SponsorBlock 支持片段拉取、自动/手动跳过、撤销跳过 Toast、提交新片段与投票统计。 | ✅ |
| P2-31 | feat | 超分辨率（Metal / mpv 着色器超分） | 🟡 | `Packages/BiliMedia/Sources/BiliMedia/MPVPlaybackEngine.swift:66-76,87-99,284-287,318-323`; `App/VideoDetailView.swift:717-745,2642-2643`; `App/PlayerMoreSettingsSheet.swift:147-157`; `App/SettingsView.swift:770-777` | **Agent B 纠偏降级**：未内置 `.glsl` 超分着色器，仅在用户手动配置着色器目录时生效；开箱默认仅执行 `sharpen` + SwiftUI 对比度/饱和度微调。 | 🟡 降级 |

> 注：P2-30 已合并「显示视频分段信息」与「SponsorBlock」为独立子项核查，核查时已分别给出两者的代码证据；总计 31 行（原清单 30+ 独立条目）。

**Phase 2 签收区**
- Agent A 初查：`20✅ / 8🟡 / 3❌`
- Agent B 独立审查：`REJECT -> 纠偏为 16✅ / 12🟡 / 3❌`（拦截 P2-15、P2-21、P2-22、P2-31 四项假阳性）
- 修复与实测后状态：**`✅ 核心闭环（23✅ / 6🟡 / 2❌）`**，已修复 P2-07 / P2-13 / P2-14 / P2-16 / P2-18 / P2-21 / P2-22（同步增强 P2-03），完成 Release 打包（`dist/BiliMac.app`）并通过 Computer Use 视觉实测验证。

---

## Phase 3：弹幕、字幕与视频/番剧详情页互动（21 项）

> **重点核查目录**：`App/VideoDetailView.swift`、`App/PgcViews.swift`、`Packages/BiliMedia/`、`App/Danmaku*`

| ID | 来源 | 功能条目 | 状态 | 代码证据（文件:行号） | 缺口 / 备注 | Agent B 复核 |
| :--- | :---: | :--- | :---: | :--- | :--- | :---: |
| P3-01 | 功能-播放 | 弹幕（开关/加载/渲染/发送/屏蔽词） | ✅ | `DanmakuService.swift:92-193`, `DanmakuEngine.swift:35-380`, `DanmakuOverlayView.swift:133-200`, `VideoDetailView.swift:3415-3560`, `PlayerBatch2Views.swift:155-296` | 分段加载/60Hz 渲染/防挡蒙版/样式选色发送/云端屏蔽词全链路闭环 | ✅ |
| P3-02 | feat | 高级弹幕 | ✅ | `Packages/BiliMedia/Sources/BiliMedia/PlayerMediaExtras.swift:58-120`, `DanmakuEngine.swift`, `DanmakuOverlayView.swift`, `VideoDetailView.swift` | **已修复**：统一 `AdvancedDanmakuSpec`（Mode 7 定位/插值/透明度/Z轴旋转），接入引擎 `.advanced` 样式与 Overlay 渲染 | ✅ 已修闭环 |
| P3-03 | feat | 合并弹幕（重复弹幕折叠计数） | ✅ | `Packages/BiliMedia/Sources/BiliMedia/DanmakuEngine.swift`, `DanmakuOverlayView.swift`, `PlayerMoreSettingsSheet.swift` | **已修复**：开启 `mergeDuplicate` 时累加 `ActiveDanmaku.repeatCount`，并在渲染层绘制 `×N` 折叠计数角标 | ✅ 已修闭环 |
| P3-04 | feat | 会员彩色弹幕 | ✅ | `Packages/BiliAPI/Sources/BiliAPI/DanmakuService.swift`, `DanmakuOverlayView.swift`, `App/VideoDetailView.swift` | **已修复并实测**：解析 protobuf field 24 (`colorful=60001`) 并支持 VIP 渐变渲染与发送；发送栏新增 Liquid Glass 样式/6色/大会员渐变彩色下拉菜单，实测展示完整 | ✅ 已修实测 |
| P3-05 | feat | 调节全屏弹幕大小 | ✅ | `App/AppSettings.swift`, `App/SettingsView.swift`, `App/PlayerMoreSettingsSheet.swift`, `App/VideoDetailView.swift` | **已修复并实测**：新增独立 `danmakuFullscreenFontScale`（70%–200%，默认 125%），弹幕设置与全局设置均提供独立滑块并按全屏态生效，实测显示正常 | ✅ 已修实测 |
| P3-06 | feat | 点击弹幕悬停，点赞、复制、举报（桌面端交互） | ✅ | `DanmakuEngine.swift`, `DanmakuOverlayView.swift`, `App/PlayerM21M23Views.swift`, `App/LiquidGlassPlayerOverlay.swift` | **已修复并实测**：点击弹幕即高亮冻结悬停；`likedDanmakuIDs` 持久回显且点赞不关闭气泡；举报升级为 12 项 PiliPlus 对齐理由菜单，实测全部正常 | ✅ 已修实测 |
| P3-07 | 功能-播放 | 字幕（加载/多语言切换/AI 字幕） | ✅ | `App/VideoDetailView.swift`, `App/PlayerMoreSettingsSheet.swift` | **已修复**：新增 `secondarySubtitleTrack` / `secondarySubtitleCues` 真实双语副轨拉取、渲染及设置页「第二语言副字幕」选择器 | ✅ 已修闭环 |
| P3-08 | feat | 调节字幕大小 | ✅ | `AppSettings.swift:214-216,457-464`, `SettingsView.swift:876-883`, `PlayerMoreSettingsSheet.swift:565-573`, `VideoDetailView.swift:2631,2643` | 支持 60%–200% 缩放、背景透明度、底部边距滑块及画内拖拽，全屏自动 1.25x 放大 | ✅ |
| P3-09 | 功能-详情 | 视频选集 (分P) 切换 | ✅ | `VideoDetailView.swift:562-586,3745-3800` | 支持分P列表渲染、切换、单P进度记忆与列表顺序自动连播 | ✅ |
| P3-10 | 功能-详情 | 点赞、投币、收藏/取消收藏 | ✅ | `VideoDetailView.swift:1076-1179,3596-3622`, `VideoInteractionSheets.swift:4-205` | 完整接入点赞/投币弹窗/收藏夹勾选保存 API，操作后同步刷新三连状态与计数 | ✅ |
| P3-11 | feat | 投币动画 | ✅ | `App/VideoDetailView.swift` (`coinAnimationTrigger`, `CompactVideoActionButton`) | **已修复**：新增 `coinAnimationTrigger` 与 `.symbolEffect(.bounce)` 原生投币弹性动效及状态联动 | ✅ 已修闭环 |
| P3-12 | feat | 三连动画 | ✅ | `App/VideoDetailView.swift` (`tripleAnimationTrigger`, `CompactVideoActionButton`) | **已修复**：新增 `tripleAnimationTrigger` 联动弹性动画与 0.85s 长按点赞环形粉色充能触发一键三连交互 | ✅ 已修闭环 |
| P3-13 | feat | 番剧三连 | ✅ | `App/PgcViews.swift` (`pgcActionBarCard`) | **已修复并实测**：番剧操作栏升级为 7 按钮 Liquid Glass 工具条，新增「三连」按钮并支持长按点赞蓄力三连，实测渲染完整 | ✅ 已修实测 |
| P3-14 | fix | 番剧分集点赞/投币/收藏 | ✅ | `App/PgcViews.swift` (`switchToEpisode`, `pgcActionBarCard`) | **已修复并实测**：切集自动拉取分集 `VideoDetail` 并优先绑定 `playerVM.detail?.stat`，实测《鬼灭之刃》第1话→第2话计数实时独立刷新（77.4万→31.4万等） | ✅ 已修实测 |
| P3-15 | feat | 取消/追番，更新追番状态（想看/在看/看过） | ✅ | `PgcViews.swift:583-633,1019-1095`, `PgcService.swift:411-572` | 支持追番/取消追番及 Liquid Glass 菜单切换「想看/在看/看过」并即时刷新状态 | ✅ |
| P3-16 | feat | 取消/订阅合集 | ✅ | `Packages/BiliAPI/Sources/BiliAPI/LibraryExtendedService.swift` (`subscribeSeason`), `App/VideoDetailView.swift` (`ugcSeasonCard`) | **已修复**：补齐 `/x/v3/fav/season/fav` 与 `unfav` 接口，视频详情页 `ugcSeasonCard` 接入 Liquid Glass「订阅合集 / 已订阅合集」按钮 | ✅ 已修闭环 |
| P3-17 | feat | 显示视频完整合集 | ✅ | `VideoDetailView.swift:3406-3409,3803-3940` | 详情页展示合集标题、集数进度、多分组切换及全量分集网格 | ✅ |
| P3-18 | 功能-详情 | 相关视频查看 | ✅ | `VideoDetailView.swift:532,3944-4012` | 右侧栏展示相关推荐视频，支持点击跳转与右键队列操作 | ✅ |
| P3-19 | opt | 视频封面（查看/保存原图） | ✅ | `App/VideoDetailView.swift` (`isPresentingCoverPreview`, `MediaSavePanelView`), `App/PlayerMoreSettingsSheet.swift`, `App/LiquidGlassPlayerOverlay.swift` | **已修复并实测**：接入原生 Liquid Glass `MediaSavePanelView` 高清封面预览与原图保存弹窗，实测从更多设置点击正常弹出 | ✅ 已修实测 |
| P3-20 | opt | 视频 staff（联合投稿成员列表与跳转空间） | ✅ | `Packages/BiliAPI/Sources/BiliAPI/VideoModels.swift` (`VideoStaffMember`), `VideoService.swift`, `App/VideoDetailView.swift` (`authorAndActionsCard`) | **已修复**：解码 `staff` 字段并在详情页渲染可横向滚动的 Liquid Glass 联合投稿成员胶囊（头像/昵称/分工标签），支持点击直达成员空间 | ✅ 已修闭环 |
| P3-21 | feat | 记笔记（视频笔记查看与编辑） | ✅ | `App/VideoDetailView.swift` (`isPresentingNotesSheet`, `VideoNotesSheetView`), `App/PlayerMoreSettingsSheet.swift`, `App/LiquidGlassPlayerOverlay.swift` | **已修复并实测**：统一详情页、更多设置与播放器顶栏入口均直接打开原生 Liquid Glass `VideoNotesSheetView`（不再跳浏览器），实测正常 | ✅ 已修实测 |

**Phase 3 签收区**
- Agent A 初查：`11✅ / 3🟡 / 7❌`
- Agent B 独立审查：`REJECT -> 纠偏为 7✅ / 7🟡 / 7❌`（拦截 P3-06、P3-07、P3-14、P3-21 四项假阳性）
- 修复与实测后状态：**`✅ PASS（21 / 21 全部闭环）`**，已对照 PiliPlus-2.2.1 修复全部 14 项缺口并保持 macOS 26+ Liquid Glass 规范，完成 Release 打包（`dist/BiliMac.app`，53 MB，已签名）并通过 Computer Use 视觉实测验证。

---

## Phase 4：评论系统与楼中楼互动（16 项）

> **重点核查目录**：`App/CommentsPanelView.swift`、`App/CommentsDynamicM24M25Views.swift`、`Packages/BiliAPI/Sources/BiliAPI/ReplyService.swift`、`Packages/BiliAPI/Sources/BiliAPI/ReplyDynamicM24M25Services.swift`、`Packages/BiliAPI/Sources/BiliAPI/VideoModels.swift`

| ID | 来源 | 功能条目 | 状态 | 代码证据（文件:行号） | 缺口 / 备注 | Agent B 复核 |
| :--- | :---: | :--- | :---: | :--- | :--- | :---: |
| P4-01 | 功能-详情 | 评论（排序）查看、二楼评论查看 | ✅ | `ReplyService.swift`, `App/CommentsPanelView.swift` (`refresh`, `loadMore`) | **已优化**：`hasMore = fetched.count >= 20`，消除末页不足 20 条时的多余空分页请求。 | ✅ 已修闭环 |
| P4-02 | 功能-详情 | 主楼、二楼评论回复功能 | ✅ | `App/CommentsPanelView.swift` (`syncRootAfterSubReplyChange`, `recordMyReply`, `SubRepliesViewModel.submitReply`) | **已修复**：二楼删评同步从 `previewReplies` 移除 `deletedRpid`；二楼发评同步写入 `myReplyRecords`（受 `recordMyReplies` 开关控制）。 | ✅ 已修闭环 |
| P4-03 | 功能-详情 | 评论点赞 | ✅ | `App/CommentsPanelView.swift` (`syncRootLikeState`, `syncRootHateState`, `SubRepliesSheetView`) | **已修复**：二楼弹窗内对楼主评论点赞/点踩后实时回传 `CommentsViewModel`，关闭弹窗后主列表状态与计数完全一致。 | ✅ 已修闭环 |
| P4-04 | feat | 评论点踩 | ✅ | `VideoModels.swift` (`isHated`, `withHateState`), `ReplyService.swift` (`action == 2`), `App/CommentsPanelView.swift` (`toggleHate`) | **已修复并实测**：解析 `action == 2` 初始点踩态；主/二楼均新增 `hand.thumbsdown` 按钮并支持切换取消、乐观更新失败回滚与真实错误 Toast（移除 `try?`），实测展示正常。 | ✅ 已修实测 |
| P4-05 | 功能-详情 | 评论用户身份标识（UP主/大会员/等级/粉丝牌/IP属地） | ✅ | `VideoModels.swift`, `ReplyService.swift`, `App/CommentsDynamicM24M25Views.swift` (`CommentUserBadgesView`), `App/CommentsPanelView.swift` | **已修复并实测**：解码并渲染 UP 徽章、LV0-6 分色等级、大会员红名与徽章、粉丝勋章及 IP 属地；实测发现窄侧栏「年度大会员」折行后已补齐 `.lineLimit(1)` + `.fixedSize(horizontal: true, vertical: false)` 锁单行。 | ✅ 已修实测 |
| P4-06 | feat | 评论楼中楼查看对话 | ✅ | `ReplyService.swift` (`fetchDialogReplies`), `App/CommentsDynamicM24M25Views.swift` (`CommentDialogSheetView`, `ThreadedSubRepliesTreeView`), `App/CommentsPanelView.swift` | **已修复并实测**：接入 `/x/v2/reply/dialog/cursor` 与「查看对话」入口，实测发现嵌套 `.sheet` 阻塞后已改为楼中楼弹窗内原生 Liquid Glass 返回式切换；`ThreadedSubRepliesTreeView` 补齐点赞/点踩/回复/对话/删除/看图/时间码全交互。 | ✅ 已修实测 |
| P4-07 | feat | 评论楼中楼定位点击查看的评论 | ✅ | `App/CommentsPanelView.swift` (`activeSubReplyTargetRpid`, `ensureTargetLoaded`, `ScrollViewReader`) | **已修复并实测**：主楼预览子回复改为可点击按钮，透传 `targetRpid` 自动补拉分页（最多 3 页）并滚动高亮定位，实测点击直达楼中楼弹窗。 | ✅ 已修实测 |
| P4-08 | feat | 评论楼中楼按热度/时间排序 | ✅ | `ReplyService.swift` (`fetchSubReplies(..., sort:)`), `App/CommentsPanelView.swift` (`SubReplySortMode`) | **已修复并实测**：`SubRepliesSheetView` 顶栏新增「按时间 / 按热度」分段选择器并透传 `sort` 参数重拉列表，实测展示清晰。 | ✅ 已修实测 |
| P4-09 | feat | 取消/置顶评论 | ✅ | `VideoModels.swift` (`withPinned`), `App/CommentsPanelView.swift` (`canPinAsUp`, `togglePin`, `reportComment`), `App/VideoDetailView.swift` | **已修复**：接入 `upMid` 校验仅对 UP 主展示置顶菜单；`togglePin` 与 `reportComment` 移除 `try?` 吞错，置顶后同步更新状态并刷新列表。 | ✅ 已修闭环 |
| P4-10 | feat | 带图评论（发送与大图浏览） | ✅ | `App/CommentsDynamicM24M25Views.swift` (`CommentImageAttachmentsBar`), `App/CommentsPanelView.swift` (`CommentImagePreviewSheet`) | **已修复并实测**：紧凑侧栏与二楼回复框均挂载发图按钮（`photo.badge.plus`）并允许纯图发评；大图预览升级为多图画廊（Liquid Glass 左右切换、缩略图条、键盘方向键与原图下载），实测按钮布局完整。 | ✅ 已修实测 |
| P4-11 | 功能-详情 | 评论笔记图片查看、保存 | ✅ | `VideoModels.swift` (`ReplyCommentNote`), `ReplyService.swift`, `App/CommentsPanelView.swift` (`commentNoteCard`) | **已修复**：解码 `note_cvid` 与 `content.rich_text.note` 摘要、链接及笔记附图，渲染 Liquid Glass 笔记卡片并支持点击多图预览/保存原图与「查看笔记」直达。 | ✅ 已修闭环 |
| P4-12 | feat | 发布评论支持 `富文本编辑 / 表情显示 / @用户` | ✅ | `ReplyService.swift` (`fetchReplyEmotePackages`, `searchMentionUsers`), `App/CommentsPanelView.swift` (`ReplyEmotePopoverView`, `ReplyMentionPopoverView`) | **已修复并实测**：主/二楼均接入多分组 Liquid Glass 表情包 Popover（小黄脸/热词/tv_小电视/颜文字，无 60 条截断）与 WBI 实时 `@` 用户搜索 Popover，实测弹窗视觉与交互均正常。 | ✅ 已修实测 |
| P4-13 | feat | 保存评论/动态（图片保存/导出） | ✅ | `App/CommentsDynamicM24M25Views.swift` (`CommentCardImageExporter`), `App/CommentsPanelView.swift` | **已修复并实测**：新增 `ImageRenderer` 2x 高清评论卡片 PNG 导出（`NSSavePanel`），接入主楼右键菜单与楼中楼「保存」菜单，实测菜单入口完整。 | ✅ 已修实测 |
| P4-14 | feat | 发评/动态反诈（阴影屏蔽自检） | ✅ | `ReplyDynamicM24M25Services.swift` (`checkCommentVisibility` 1200ms 延迟重试), `App/CommentsPanelView.swift` | **已修复**：自检增加 1200ms 延迟重试降误报；紧凑侧栏与二楼弹窗均展示可关闭的 `AntiFraudStatusBadge`，二楼发评同步触发 `root` 级反诈检测。 | ✅ 已修闭环 |
| P4-15 | opt | 评论显示（排版、表情、折叠、跳转时间码） | ✅ | `App/CommentsPanelView.swift` (`BiliRichEmoteTextView`), `App/VideoDetailView.swift`, `App/PgcViews.swift` | **已修复**：基于原生 `AttributedString` + `OpenURLAction` 解析 `MM:SS` / `HH:MM:SS` 可点击时间码（直调播放器 `seek`）、`BV` 号链接、网页 URL 与 `@用户` 高亮。 | ✅ 已修闭环 |
| P4-16 | opt | 回复界面（输入体验、快捷表情、草稿保留） | ✅ | `App/CommentsDynamicM24M25Views.swift` (`CommentDraftStore`), `App/CommentsPanelView.swift` | **已修复**：按 `(replyType, oid, root)` 隔离持久化主/二楼草稿，切换视频或关闭重开楼中楼弹窗自动保存/恢复，彻底杜绝跨视频串稿。 | ✅ 已修闭环 |

**Phase 4 签收区**
- Agent A 初查：`3✅ / 11🟡 / 2❌`
- Agent B 独立审查：`REJECT → 纠偏为 1✅ / 13🟡 / 2❌`（拦截 P4-02、P4-03 两项状态不同步假阳性，补充 P4-04 / P4-10 / P4-16 遗漏缺陷）
- 修复与实测后状态：**`✅ PASS（16 / 16 全部闭环）`**，已对照 PiliPlus-2.2.1 完成全部 15 项缺口修复并保持 macOS 26+ Liquid Glass 规范，完成 Release 打包（`dist/BiliMac.app`，56 MB，已签名）；Computer Use 实测验证通过并现场捕获修复了两项真实 UI/交互问题（窄侧栏 VIP 徽章折行、楼中楼内嵌对话链消除 macOS 嵌套 sheet 卡顿）。

---

## Phase 5：动态、专栏与图文内容生态（14 项）

> **重点核查目录**：`App/DynamicFeedView.swift`、`App/ArticleAudioViews.swift`、`App/UserSpaceView.swift`

| ID | 来源 | 功能条目 | 状态 | 代码证据（文件:行号） | 缺口 / 备注 | Agent B 复核 |
| :--- | :---: | :--- | :---: | :--- | :--- | :---: |
| P5-01 | 功能-动态 | 全部、投稿、番剧分类查看（含专栏等过滤） | ✅ | `LibraryModels.swift:62-66` (`DynamicFeedType`); `DynamicService.swift:273-305` (`fetchFeed`); `App/DynamicFeedView.swift:355-366,429-620` | 分段选择器完整覆盖全部/投稿/番剧/专栏；左侧 Liquid Glass UP 栏支持 `Live(N)` 直播关注、`全部动态`、`我` 及 UP 主筛选与缓存。 | ✅ |
| P5-02 | 功能-动态 | 动态评论查看 | ✅ | `App/DynamicFeedView.swift:1234-1495` (`DynamicDetailView`, `CommentsPanelView`) | 动态详情页采用响应式分栏，可拖拽调整右侧液态玻璃评论栏宽度与显隐，按 `item.commentType` 与 `item.commentOid` 加载对应评论区。 | ✅ |
| P5-03 | 功能-动态 | 动态评论回复功能 | ✅ | `App/DynamicFeedView.swift:1262-1275,1457-1463` (`DynamicDetailView`, `CommentsViewModel`, `CommentsPanelView`) | 复用完整评论面板（已注入 `settings`/`currentUserMid`/`toastCenter`），支持主楼/二楼回复、表情、发图、@提及与反诈自检。 | ✅ |
| P5-04 | feat | 删除/发布/置顶文本/图片动态 | ✅ | `DynamicService.swift` (`removeDynamic`, `setTopDynamic`); `App/DynamicFeedView.swift` (`deleteDynamic`, `toggleTopDynamic`, `...` 菜单) | **已修复并实测**：对齐 PiliPlus `/x/dynamic/feed/operate/remove`、`space/set_top`/`rm_top`；个人动态卡片新增 Liquid Glass `置顶` 徽标、`...` 菜单（`置顶动态/取消置顶`、`删除动态` 含二次确认），实测菜单正常展示（未对真实账号执行破坏性删除）。 | ✅ 已修实测 |
| P5-05 | feat | 编辑动态 | ✅ | `DynamicService.swift` (`editDynamic`); `App/DynamicFeedView.swift` (`editDynamic`, `DynamicEditSheetView`) | **已修复并实测**：对齐 PiliPlus `/x/dynamic/feed/edit/dyn`（WBI + `csrf`），个人动态 `...` 菜单接入 `编辑动态` 并弹出 `DynamicEditSheetView`，实测入口正常展示。 | ✅ 已修实测 |
| P5-06 | feat | 转发动态 | ✅ | `App/DynamicFeedView.swift` (`forwardOverrides`, `forwardCount(for:)`, `recordRepost(for:)`, `DynamicDetailView.performRepost`) | **已修复**：转发成功后立即乐观递增 `forwardOverrides` / `forwardCount` 并触发 `refresh(includeUpList: false)` 同步远端状态。 | ✅ 已修闭环 |
| P5-07 | feat | 发起投票（及参与投票） | ✅ | `LibraryModels.swift` (`voteId`, `voteTitle`); `DynamicService.swift`; `Batch3Services.swift` (`fetchVoteInfo`, `doVote`); `App/DynamicFeedView.swift` (`DynamicVoteCardView`) | **已修复**：解码 `additional.vote` 并对齐 `/x/vote/vote_info` 与 `/x/vote/do_vote`，动态卡片与详情页渲染懒加载 `DynamicVoteCardView`（单选/多选至 `choiceCount` 及百分比结果条）。 | ✅ 已修闭环 |
| P5-08 | feat | 动态话题（话题广场/话题标签） | ✅ | `LibraryModels.swift` (`topicId`); `DynamicService.swift` (`fetchTopicFeed`); `App/Batch3Views.swift` (`TopicPlazaSheetView(initialTopic:)`); `App/DynamicFeedView.swift` | **已修复并实测**：卡片与详情页 `# topicName` 可点击直达话题广场，调用 `/x/polymer/web-dynamic/v1/feed/topic` 展示详情与话题动态流；实测点击 `# 一人公司` 成功加载 3,627 万浏览量及动态流列表。 | ✅ 已修实测 |
| P5-09 | feat | 发布动态支持 `富文本编辑 / 表情显示 / @用户` | ✅ | `Batch3Services.swift` (`buildRichContentNodes`, `createRichDynamic(..., mentions:)`); `App/CommentsPanelView.swift` (`ReplyEmotePopoverView`); `App/Batch3Views.swift` (`RichDynamicComposerSheetView`) | **已修复并实测**：`createRichDynamic` 构造 `type: 2` `@` 富文本节点；发布动态面板复用 `ReplyEmotePopoverView` 新增「表情」按钮，实测弹窗完整加载小黄脸/热词/tv_小电视/颜文字分组（备注：激活态蓝底蓝字对比度待后续微调）。 | ✅ 已修实测 |
| P5-10 | feat | 屏蔽带货动态/评论（动态流过滤规则） | ✅ | `Packages/BiliAPI/Sources/BiliAPI/ReplyDynamicM24M25Services.swift` (`CommentFilterEngine.shouldBlock`) | **已修复**：`CommentFilterEngine.shouldBlock(...)` 已补齐对 `policy.blockCommercial` 与 `commercialMarkers` 的校验，消除绕过隐患。 | ✅ 已修闭环 |
| P5-11 | feat | 查看用户图文（Opus 图文详情） | ✅ | `ArticleAudioService.swift:33-209` (`fetchOpusDetail`); `App/DynamicFeedView.swift:1066-1114`; `App/ArticleAudioViews.swift:226-304` | 完整解析 Opus 模块并直达 `ArticleReaderView`，实测点击图文动态正常进入阅读器及悬浮 Liquid Glass 工具栏。 | ✅ |
| P5-12 | feat | Live Photo（实况照片预览与播放） | ✅ | `DynamicService.swift`; `App/DynamicFeedView.swift`; `App/M27M28Views.swift` (`LivePhotoPreviewView`) | **已修复**：`LivePhotoPreviewView` 保存 `endObserver: NSObjectProtocol?`，重绑前及 `.onDisappear` 时移除 `NotificationCenter` 监听，修复内存泄漏。 | ✅ 已修闭环 |
| P5-13 | feat | 合集图片（多图宫格/合集浏览） | ✅ | `App/DynamicFeedView.swift` (`DynamicMediaPreviewEntry`, `DynamicMediaPreviewSheetView`, `+N` 角标) | **已修复**：动态卡片第 6 张缩略图超量时渲染 `+N` 徽标；大图预览升级为多图画廊（左右切换、`1 / N` 计数、缩略图条、键盘方向键，保留 `LivePhotoPreviewView`）。 | ✅ 已修闭环 |
| P5-14 | opt | 专栏界面（阅读排版、文集切换、原图预览） | ✅ | `App/ArticleAudioViews.swift` (`effectiveCollectionId`) | **已修复**：`effectiveCollectionId` 改为 `detail?.collection?.id ?? 0`，移除误将 `cvId` 当作 `listId` 的错误回退。 | ✅ 已修闭环 |

**Phase 5 签收区**
- Agent A 初查：`8✅ / 5🟡 / 1❌`
- Agent B 独立审查：`REJECT -> 纠偏为 7✅ / 6🟡 / 1❌`（拦截 P5-06 并发现 P5-10 / P5-12 / P5-14 三项代码缺陷）
- 修复与实测后状态：**`✅ PASS（14 / 14 全部闭环）`**，已对照 PiliPlus-2.2.1 修复全部 3 项代码缺陷与 6 项功能缺口并保留 macOS 26+ Liquid Glass 规范，完成 Release 打包（`dist/BiliMac.app`，57 MB，ad-hoc 签名）并通过 Computer Use 视觉实测验证核心入口（话题动态流、发布动态表情弹窗、个人动态 `编辑/置顶/删除` 菜单、Opus 图文阅读器；写操作提交未对真实账号执行破坏性变更）。

---

## Phase 6：直播模块（5 项）

> **重点核查目录**：`App/LiveViews.swift`、`Packages/BiliAPI/Sources/BiliAPI/Live*`

| ID | 来源 | 功能条目 | 状态 | 代码证据（文件:行号） | 缺口 / 备注 | Agent B 复核 |
| :--- | :---: | :--- | :---: | :--- | :--- | :---: |
| P6-01 | feat | 直播分区（一级/二级分区、排序标签、全部分区弹窗） | ✅ | `LiveService.swift` (`fetchFavAreaTags`, `setFavAreaTags`); `App/LiveViews.swift` (`favAreas`, `toggleFavArea`, `LiveAllAreasSheetView`, `liveAreasFilterHeader`) | **已修复并实测**：接入常用分区 `get_fav_tag`/`set_fav_tag`，全部分区弹窗新增「常用分区」分组与星标收藏/取消收藏；排序胶囊移除 `prefix(4)` 截断（≤4 项紧凑贴合，>4 项支持横向滚动），实测验证通过。 | ✅ 已修实测 |
| P6-02 | feat | 直播弹幕（WebSocket 实时弹幕、屏幕滚动、发送） | ✅ | `LiveDanmakuClient.swift` (`connectWithFailoverAndReconnect`, `dmid`); `LiveService.swift` (`fetchHistoryDanmaku`, `sendLiveDanmaku`); `App/LiveViews.swift` (`updateShieldRules`, `isBlockedDanmaku`, `setReplyTarget`, `liveComposerBar`); `App/Batch4Views.swift`; `App/PlayerFullscreenHost.swift` (`case 2: D`) | **已修复并实测**：进房拉取屏蔽词/用户并实时过滤历史与 WebSocket 弹幕（联动屏蔽管理回调）；接入 `gethistory` 历史弹幕预取、多节点轮询 failover 与指数退避重连；补齐结构化 `@` 回复（`reply_mid`/`replay_dmid`/`reply_uname` + 粉色 Liquid Glass 回复胶囊）；全屏直播接入 `D` 键切弹幕；实测捕获并修复 `.textSelection(.enabled)` 拦截右键菜单问题。 | ✅ 已修实测 |
| P6-03 | feat | 直播弹幕发送表情 | ✅ | `LiveMessageExtendedService.swift` (`emoticonOptions`); `App/LiveViews.swift` (`inlineEmotePopover`); `App/Batch4Views.swift` (`LiveAdvancedToolsSheetView`) | **已修复并实测**：`dm_type=1` 补传 `emoticonOptions=[object Object]`；快捷表情弹窗与高级工具弹窗均对未解锁专属表情（`!isOfficial`）置灰禁用并标注锁标与提示，实测「房间专属表情」锁标清晰。 | ✅ 已修实测 |
| P6-04 | feat | SuperChat（SC 列表与全屏浮层展示） | ✅ | `LiveModels.swift` (`LiveSuperChatItem` 全字段与 `remainingSeconds`/`isExpired`); `LiveDanmakuClient.swift` (`SUPER_CHAT_MESSAGE_DELETE`); `LiveService.swift` (`fetchSuperChatMessages`, `reportSuperChat`); `App/M27M28Views.swift`; `App/LiveViews.swift` (`superChatTabContent`, `updateTimers`) | **已修复并实测**：进房预取 `SuperChat/getMessageList`，处理 `SUPER_CHAT_MESSAGE_DELETE` 及每秒过期自动清理；侧栏与全屏 SC 卡片均按 `backgroundColorHex` 着色并展示头像与倒计时，补齐右键复制与 `SuperChat/report` 举报菜单。 | ✅ 已修实测 |
| P6-05 | 功能 | 热门直播（推荐/关注直播/搜索及进入直播间全功能） | ✅ | `LiveTraceService.swift` (`ruid`, `web_location=444.8`, `trackid=-99998`); `LiveService.swift` (`fetchRoomPlayInfo(..., onlyAudio:)`, `reportRoomEntry`); `LiveDanmakuClient.swift` (`ROOM_CHANGE`); `App/LiveViews.swift` (`applyAudioOnlyTrackState`, `liveTitleOverride`); `App/PlayerFullscreenHost.swift` | **已修复并实测**：直播心跳 `x25Kn/E` & `x25Kn/X` 传入真实主播 `ruid`；接入 `roomEntryAction` 进房历史上报与 `ROOM_CHANGE` 实时更新标题；`getRoomPlayInfo` 对齐 WBI + `panorama=1` + `only_audio=1`；纯音频模式实际禁用 `AVPlayerItem` 视频轨并在全屏态同步提供液态玻璃音频浮层与耳机切换键，实测正常。 | ✅ 已修实测 |

**Phase 6 签收区**
- Agent A 初查：`0✅ / 5🟡`（深度重核发现 5 项均存在可修复缺口，其中含 2 项关键协议/功能缺陷）
- Agent B 独立审查：`🟡 REJECT -> 修复闭环`（对照 PiliPlus-2.2.1 全部直播源码完成四条红线逐项复核）
- 修复与实测后状态：**`✅ PASS（5 / 5 全部闭环）`**，已对照 PiliPlus-2.2.1 完成全部 5 项直播模块缺口与协议缺陷修复并保留 macOS 26+ Liquid Glass 规范，完成 Release 打包（`dist/BiliMac.app`，58 MB，ad-hoc 签名）并通过 Computer Use 实测验证（现场捕获并修复了分区排序胶囊宽度留白及弹幕文本 `.textSelection(.enabled)` 拦截自定义右键菜单两项真实 UI 交互问题）。

---

## Phase 7：账号安全、个人中心、收藏/历史、私信与全局设置（36 项）

> **重点核查目录**：`App/AccountSecurityViews.swift`、`App/AccountToolsViews.swift`、`App/UserSpaceView.swift`、`App/LibraryViews.swift`、`App/MessagesView.swift`、`App/SettingsView.swift`

### 7A. 登录、账号与个人资料（10 项）

| ID | 来源 | 功能条目 | 状态 | 代码证据（文件:行号） | 缺口 / 备注 | Agent B 复核 |
| :--- | :---: | :--- | :---: | :--- | :--- | :---: |
| P7-01 | feat | Win/Mac 支持极验、短信登录 | ✅ | `App/LoginSheetView.swift` (`webLoginTabContent`, `nativeSmsLoginForm`, `nativePasswordLoginForm`); `AuthService.swift` (`sendAppSmsCode`, `loginByAppSms`); `AccountSecurityService.swift` (`loginByAppPassword`) | **已修复**：在「密码 / 短信」页新增原生 App 短信/密码通道（`AuthService` 获取 `access_key`）与 Passport H5 极验滑块无缝切换，触发极验自动切回网页通道。 | ✅ 已修闭环 |
| P7-02 | feat | Cookie 登录 | ✅ | `App/LoginSheetView.swift:13,111-142,282-283,446-512`; `AuthService.swift:293-360,530-575` | 支持粘贴/清空浏览器 Cookie，解析校验 `SESSDATA`/`bili_jct`/`DedeUserID` 并存入账号池。 | ✅ |
| P7-03 | feat | 多账号支持（主账号/分域路由/匿名切换） | ✅ | `App/AccountSecurityViews.swift` (`MultiAccountManagerView`); `App/AccountToolsViews.swift:103,144`; `AccountRouter.swift:87-129`; `AuthService.swift:576-660` | 支持多账号池管理、按分域分配账号、匿名覆盖（无痕/游客模式）、跟随主账号与移除账号。 | ✅ |
| P7-04 | 功能-用户 | 用户主页查看 | ✅ | `App/UserSpaceView.swift:80-750`; `App/Batch4Views.swift:21-339`; `SpaceService.swift:109-420`; `SpaceExtendedService.swift:112-380` | 完整展示资料/统计/投稿/动态/合集/投币视频及扩展标签（图文/点赞/充电排行/大航海/公开收藏/追番/搜动态）。 | ✅ |
| P7-05 | 功能-用户 | 粉丝、关注用户、拉黑用户查看 | ✅ | `App/AccountToolsViews.swift:17,61-150,353-494`; `App/AccountSecurityViews.swift` (`BlacklistManagerView`); `AccountToolsService.swift:10-84`; `AccountSecurityService.swift:177-278,439-488` | 个人中心完整展示关注（含服务端搜索）、粉丝与黑名单（支持移出黑名单）。 | ✅ |
| P7-06 | 功能-用户 | 关注/取关用户 | ✅ | `App/UserSpaceView.swift:225-298,638`; `VideoDetailView.swift`; `LiveViews.swift`; `FeedViews.swift`; `SpaceService.swift:477-512` | 支持关注/取关/拉黑/取消拉黑，操作后同步刷新 UI 状态。 | ✅ |
| P7-07 | feat | 创建/修改/删除关注分组 | ✅ | `App/AccountSecurityViews.swift` (`FollowTagManagerSheetView`, `loadUsers`, `toggleSpecialFollow`); `AccountSecurityService.swift` (`fetchFollowTagUsers`, `setSpecialFollow`) | **已修复并实测**：升级为双栏 Liquid Glass 弹窗，左侧增删改排分组，右侧点击分组即时加载成员列表并支持一键「特别关注 / 已特关」，实测加载默认分组 50 名成员正常。 | ✅ 已修实测 |
| P7-08 | feat | 移除粉丝 | ✅ | `Packages/BiliAPI/Sources/BiliAPI/SpaceExtendedService.swift` (`removeFan` `act=7`); `App/AccountToolsViews.swift` (`FansListView` 移除粉丝菜单与二次确认) | **已修复**：新增 `removeFan(mid:)`（`/x/relation/modify` `act=7`），粉丝列表接入「移除粉丝」菜单与破坏性二次确认弹窗，成功后实时移除并提示。 | ✅ 已修闭环 |
| P7-09 | feat | 修改头像/用户名/签名/性别/生日 | ✅ | `Packages/BiliAPI/Sources/BiliAPI/SpaceModels.swift` (`MyAccountProfile`); `SpaceExtendedService.swift` (`fetchMyAccountProfile`, `uploadAccountAvatar`, `updateUserProfile`); `App/Batch4Views.swift` (`EditProfileSheetView`) | **已修复**：弹窗打开先拉取服务端真实资料预填（消除盲覆盖性别/生日高危风险），并新增本地选图上传头像（`updateFace`）与 Liquid Glass 资料编辑表单。 | ✅ 已修闭环 |
| P7-10 | feat | 举报用户/评论/视频/动态 | ✅ | `SpaceExtendedService.swift` (`reportUser`, `reportVideo`, `reportDynamic`); `App/Batch4Views.swift` (`UnifiedReportSheetView`); `App/UserSpaceView.swift`; `App/PlayerMoreSettingsSheet.swift`; `App/DynamicFeedView.swift` | **已修复**：统一原生 Liquid Glass `UnifiedReportSheetView`，补齐举报用户（`space/report/add`）、举报视频（`web-interface/appeal/v2/submit`）与举报动态（`dynamic/report`）原生 API 闭环。 | ✅ 已修闭环 |

### 7B. 媒体库：收藏夹、稍后再看、历史与缓存（10 项）

| ID | 来源 | 功能条目 | 状态 | 代码证据（文件:行号） | 缺口 / 备注 | Agent B 复核 |
| :--- | :---: | :--- | :---: | :--- | :--- | :---: |
| P7-11 | 功能-用户 | 我的收藏（及订阅合集/番剧追番联动） | ✅ | `App/LibraryViews.swift:604-1095`; `App/Batch4Views.swift:412-589`; `LibraryService.swift:259-384`; `LibraryExtendedService.swift:51-438` | 支持我创建的/我收藏的收藏夹、夹内搜索、播放全部/倒序，以及订阅合集/收藏专栏/课堂/话题联动。 | ✅ |
| P7-12 | opt | 收藏面板（多夹勾选、快速新建） | ✅ | `App/VideoInteractionSheets.swift` (`FavFolderPickerSheetView` 快速新建收藏夹); `App/VideoDetailView.swift` | **已修复**：收藏面板内新增 Liquid Glass「新建收藏夹」折叠表单，新建成功后自动勾选并刷新收藏夹列表。 | ✅ 已修闭环 |
| P7-13 | feat | 创建/编辑/删除收藏夹 | ✅ | `App/M27M28Views.swift` (`FavFolderOrganizerSheetView` 错误捕获与反馈); `App/LibraryViews.swift`; `LibraryService.swift` | **已修复**：移除 `M27M28Views.swift` 编辑收藏夹 `try?` 静默吞错，改为 `do/catch` 显式报错并仅在成功后提示更新。 | ✅ 已修闭环 |
| P7-14 | feat | 收藏夹排序 | ✅ | `App/LibraryViews.swift:932-968`; `App/M27M28Views.swift:260-385`; `M27EcosystemServices.swift:374-396` | `FavFolderOrganizerSheetView` 支持排序并调用 `sortFavFolders` 同步，失败有错误提示。 | ✅ |
| P7-15 | 功能-用户 | 稍后再看 | ✅ | `App/LibraryViews.swift:376-600`; `LibraryService.swift:184-258,623-675` | 支持列表浏览、搜索、播放全部/倒序、单条移除、清空及全局快捷添加。 | ✅ |
| P7-16 | feat | 稍后再看 `未看` / `未看完` / `已看完` 分类 | ✅ | `Packages/BiliAPI/Sources/BiliAPI/LibraryService.swift` (`clearWatchedToView`); `App/LibraryViews.swift` (`WatchLaterFilterMode`, `clearWatched`) | **已修复**：新增 `全部 / 未看 / 未看完 / 已看完` Liquid Glass 筛选胶囊与「清除已看完」服务端清理按钮（`/x/v2/history/toview/del?viewed=true`）。 | ✅ 已修闭环 |
| P7-17 | feat | 复制/移动/排序收藏夹/稍后再看视频 | ✅ | `App/LibraryViews.swift` (`batchCopyOrMoveSelected`, `FavBatchTargetFolderSheet`, `sortFavoriteResources` 菜单); `LibraryExtendedService.swift`; `M27EcosystemServices.swift` | **已修复并实测**：接入收藏夹内视频排序菜单（按收藏时间/最多播放/最新投稿）及批量复制到/移动到目标收藏夹弹窗，实测工具栏与排序按钮渲染清晰。 | ✅ 已修实测 |
| P7-18 | feat | 收藏夹/稍后再看多选删除 | ✅ | `App/LibraryViews.swift` (收藏夹与稍后再看多选态、勾选角标与底部 Liquid Glass 批量操作栏); `M27EcosystemServices.swift` (`batchDeleteResources`) | **已修复并实测**：收藏夹与稍后再看均支持「批量管理」多选勾选、全选/反选与批量删除（收藏夹同步支持批量复制/移动）。 | ✅ 已修实测 |
| P7-19 | 功能-用户 | 观看记录（搜索、删除、清空、暂停记录） | ✅ | `Packages/BiliAPI/Sources/BiliAPI/LibraryService.swift` (`searchHistory`); `App/LibraryViews.swift` (回车云端全量搜索 + 实时本地过滤) | **已修复并实测**：接入 `/x/web-interface/history/search` 云端历史搜索 API，实测搜索框提示「搜索观看历史 (回车云端全量搜索)...」，支持本地筛选与回车服务端分页检索。 | ✅ 已修实测 |
| P7-20 | 功能-用户 | 离线缓存（任务队列管理与本地管理） | ✅ | `App/DownloadCastViews.swift:14-1035`; `App/CacheManager.swift:6-170`; `App/SettingsView.swift:1192-1235` | 支持双轨 DASH 并发下载合成 MP4、弹幕字幕存档、重试/删除/Finder 显示/本地播放及自定义目录。 | ✅ |

### 7C. 私信与消息通知（9 项）

| ID | 来源 | 功能条目 | 状态 | 代码证据（文件:行号） | 缺口 / 备注 | Agent B 复核 |
| :--- | :---: | :--- | :---: | :--- | :--- | :---: |
| P7-21 | 功能-用户 | 站内私信 | ✅ | `App/MessagesView.swift:58-282,450-650`; `App/MessagesM26Views.swift:215-282`; `MessageService.swift:242-405` | 支持会话列表头像昵称补全、联系人选择新建私信、收发文本/表情消息。 | ✅ |
| P7-22 | opt | 私信界面（会话列表、已读状态、Liquid Glass 排版） | ✅ | `MessageModels.swift` (`msgSeqno`); `MessageService.swift`; `WhisperM26Service.swift` (`markSessionRead`); `App/MessagesView.swift` (`ackSessionRead`, `clearLocalUnread`) | **已修复并实测**：解码 `msg_seqno`，切换/加载私信会话时自动调用 `/session_svr/v1/session_svr/update_ack` 清除服务端未读并刷新未读角标，实测界面布局整洁。 | ✅ 已修实测 |
| P7-23 | feat | 私信发图 | ✅ | `App/MessagesView.swift:607`; `App/MessagesM26Views.swift:283-334`; `WhisperM26Service.swift:187-246` | 选图上传 BFS 图床并发送 `msg_type=2` 图片私信后刷新会话。 | ✅ |
| P7-24 | feat | 删除/置顶/撤回私信 | ✅ | `App/MessagesView.swift` (`deleteSession`, `removeSessionLocally`, 会话右键删除); `App/Batch4Views.swift` (`WhisperSessionSettingsSheetView` 删除回调与错误处理) | **已修复**：会话右键新增「删除会话」；`WhisperSessionSettingsSheetView` 删除成功后触发 `onSessionDeleted` 同步移除父列表，移除 `try?` 吞错并显式展示错误。 | ✅ 已修闭环 |
| P7-25 | feat | 分享 `视频 / 番剧 / 动态 / 专栏 / 直播` 至消息 | ✅ | `WhisperM26Service.swift` (`sendSharedContentMessage`); `App/MessagesM26Views.swift` (`ShareToWhisperSheetView`); `VideoDetailView.swift`; `PgcViews.swift`; `DynamicFeedView.swift`; `ArticleAudioViews.swift`; `LiveViews.swift` | **已修复**：实现通用 Liquid Glass「分享给站内好友」弹窗（选关注人/输附言/发送私信卡片），视频/番剧/动态/专栏/直播 5 大场景全部接入入口。 | ✅ 已修闭环 |
| P7-26 | feat | 修改消息设置 | ✅ | `WhisperM26Service.swift` (`fetchGlobalMessageSettings`); `App/MessagesM26Views.swift` (`WhisperGlobalSettingsSheetView`) | **已修复并实测**：弹窗打开先调用 `get_msg_notify_setting` 预加载服务端当前配置（消除盲覆盖风险），实测「私信与消息通知设置」液态玻璃弹窗读取状态准确。 | ✅ 已修实测 |
| P7-27 | feat | 修改聊天设置（免打扰/拦截/置顶等） | ✅ | `App/Batch4Views.swift` (`WhisperSessionSettingsSheetView` 预加载真实状态 + 失败自动回滚与显式报错); `LiveMessageExtendedService.swift` | **已修复**：弹窗按服务端状态初始化免打扰/拦截/置顶开关，全部写操作移除 `try?` 吞错，失败时自动回滚 Toggle 并显示错误提示。 | ✅ 已修闭环 |
| P7-28 | feat | 展示折叠消息（未关注人消息折叠） | ✅ | `WhisperM26Service.swift` (`fetchUnfollowedSessions` 透传错误); `App/MessagesM26Views.swift` (`WhisperSecondaryInboxSheetView` 显式错误重试); `App/MessagesView.swift` (`ackSessionRead`); `LiveMessageExtendedService.swift` (清理冗余未用方法) | **已修复**：移除 `fetchUnfollowedSessions` 静默吞错并在弹窗提供错误提示与重试；点击折叠会话同步 `update_ack` 清未读；清理冗余未用代码。 | ✅ 已修闭环 |
| P7-29 | opt | 系统通知（回复我的/@我的/收到的赞/系统公告） | ✅ | `App/MessagesView.swift:93-105,329`; `App/MessagesM26Views.swift:9-78`; `MessageService.swift:160-241`; `WhisperM26Service.swift:74-123` | 5 个消息标签、未读汇总与设置页未读范围自定义均闭环。 | ✅ |

### 7D. 全局设置与杂项（7 项）

| ID | 来源 | 功能条目 | 状态 | 代码证据（文件:行号） | 缺口 / 备注 | Agent B 复核 |
| :--- | :---: | :--- | :---: | :--- | :--- | :---: |
| P7-30 | feat | WebDAV 备份/恢复设置 | ✅ | `App/SettingsView.swift:18,94-101,1293-1430`; `App/AppSettings.swift:1080-1176`; `WebDAVSyncService.swift:1-80` | 完整支持 HTTP Basic + PUT 上传备份 / GET 下载恢复 JSON 设置快照。 | ✅ |
| P7-31 | 功能-设置 | 画质、音质、解码方式预设 | ✅ | `App/SettingsView.swift:670-688`; `App/AppSettings.swift:216-217,414-420`; `App/VideoDetailView.swift:700-708` | 默认首选画质、首选编码（AVC/HEVC/AV1）与首选音质策略（Hi-Res/杜比/标准）完整生效。 | ✅ |
| P7-32 | 功能-设置 | 图片质量设定 | ✅ | `App/SettingsView.swift:494-502`; `App/AppSettings.swift:325,732-737`; `App/BiliAvatarView.swift:8-90` | 30%–100% 实时同步至 `BiliImageQualityStore` 驱动图片质量后缀。 | ✅ |
| P7-33 | 功能-设置 | 主题模式：亮色/暗色/跟随系统 | ✅ | `App/AppSettings.swift:6-18,345-347`; `App/SettingsView.swift:371-381,480`; `App/BiliMacApp.swift:251-270,430-439` | 实时切换 `NSApp.appearance` 并联动 Dock 图标及纯黑 OLED 选项。 | ✅ |
| P7-34 | 功能-设置 | 震动反馈(可选)（macOS 触控板 `NSHapticFeedbackManager`） | ✅ | `App/AppSettings.swift` (`BiliHaptics`, `enableHapticFeedback`); `App/SettingsView.swift` (`playerSection`); `App/FeedViews.swift`; `App/VideoDetailView.swift` | **已修复并实测**：新增全局 `enableHapticFeedback` 开关与 `BiliHaptics` 封装，统一接管点赞/投币/收藏/三连/倍速切换及推荐流交互触觉反馈。 | ✅ 已修实测 |
| P7-35 | 功能-设置 | 高帧率 & 自动全屏 | ✅ | `VideoModels.swift` (`DashMediaStream.frameRate`); `VideoService.swift`; `App/AppSettings.swift` (`preferHighFrameRate`, `autoEnterFullscreen`); `App/SettingsView.swift`; `App/VideoDetailView.swift` (`selectVideoStream`, `triggerAutoEnterFullscreenIfNeeded`) | **已修复并实测**：解码 DASH `frameRate`，音视频设置新增「同画质优先选择高帧率视频流 (60fps)」，播放器设置新增「打开视频开始播放时自动进入全屏」，实测两项开关均清晰展示并生效。 | ✅ 已修实测 |
| P7-36 | 功能-设置 | 横屏适配（macOS 响应式分栏/窗口缩放） & 其他/bugs | ✅ | `App/BiliMacApp.swift:480,564-605`; `FeedViews.swift:1577`; `DynamicFeedView.swift:2278`; `LiveViews.swift:976,1920`; `PgcViews.swift:677`; `PlayerFullscreenHost.swift:11,458` | macOS `NavigationSplitView` + `GeometryReader` 响应式列数与独立全屏宿主桌面等价闭环。 | ✅ |

**Phase 7 签收区**
- Agent A 初查：`18✅ / 13🟡 / 5❌`（通过：18 / 36，缺口：18）
- Agent B 独立审查：`🟡 REJECT -> 纠偏为 17✅ / 13🟡 / 6❌`（拦截 `P7-28` 假阳性与 `P7-35` 标高，并标记 `P7-09`/`P7-13`/`P7-24`/`P7-26`/`P7-27` 为红线 3 阻塞缺陷）
- 修复与实测后状态：**`✅ PASS（36 / 36 全部闭环）`**，已按 **7A → 7B → 7C → 7D** 全部修复 19 项缺口并严格遵循 Apple macOS 26+ Liquid Glass 设计，完成 Release 打包（`dist/BiliMac.app`，60 MB，ad-hoc 签名）并通过 Computer Use 实测验证（消息中心与云端私信设置、收藏夹批量管理/排序、观看历史云端搜索、账号中心双栏关注分组与分组成员加载、设置面板新增高帧率/自动全屏/触觉反馈开关）。

---

## 三、独立审查 Agent（Agent B）标准调用 Prompt 模板

每完成一个 Phase 后，新建独立子 Agent（只读源码 + 核查表），粘贴以下指令即可执行独立审查：

```text
你是本项目的独立审查 Agent（Agent B）。你不得盲信执行 Agent（Agent A）的任何结论。
请仅针对 docs/PILIPLUS_FEATURE_AUDIT_CHECKLIST.md 中的【Phase X】：
1. 独立打开并阅读 Agent A 填写的所有代码路径与行号；
2. 逐项核实以下 4 条红线：
   - 是否存在“只有 UI 按钮但回调为空（脱钩）”或未接通到真实 API；
   - 是否存在“BiliAPI 有方法但 App 视图层未调用”；
   - 写操作（点赞/投币/收藏/追番/拉黑/置顶等）后 UI 与刷新后的状态是否一致；
   - 标为 `➖ macOS 不适用` 的项目是否真的没有桌面端等价实现。
3. 给出明确的逐项复核结果（✅ / ❌ 发现假阳性 / 🟡 降级为部分实现），并在文末给出本阶段最终裁决：PASS 或 REJECT（附具体差异清单与文件行号）。
```
