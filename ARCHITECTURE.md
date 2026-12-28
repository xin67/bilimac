# BiliMac 架构说明（ARCHITECTURE.md）

> 任何新增、删除或重命名模块与核心源码文件的改动，都必须同步更新本文档。

## 1. 设计目标

BiliMac 是一款面向 **macOS 26.0+** 的原生 SwiftUI / Swift 6.2 第三方 Bilibili 桌面客户端（最后支持 macOS 14+ 的版本归档在 `legacy/macos14` 分支 / `macos14-final` 标签）：
- **协议与接口能力**：完整覆盖 B 站 Web WBI REST、App Sign REST 与 HTTP/2 gRPC 协议、多账号分流、风控激活、弹幕与 SponsorBlock。
- **原生工程化与播放体验**：采用本地多包 Swift Package 架构，支持多窗口独立播放、`AVPlayer` + macOS `libmpv`（`CAMetalLayer` / MoltenVK）双播放内核切换、系统媒体键控制与完整键盘快捷键。

## 2. 模块依赖拓扑（严格单向）

```text
                ┌─────────────────────┐
                │     BiliMacApp      │  (SwiftUI 桌面端外壳、多窗口、快捷键)
                └──────┬───────┬──────┘
           ┌───────────┘       ├──────────────┐
           ▼                   ▼              ▼
  ┌─────────────────┐ ┌─────────────────┐ ┌─────────────────┐
  │    BiliMedia    │ │     BiliAPI     │ │   BiliDesign    │
  │ (AVPlayer/mpv)  │ │ (REST/gRPC/Auth)│ │ (系统UI组件/主题)│
  └─────────────────┘ └────────┬────────┘ └─────────────────┘
                               │
                               ▼
                      ┌─────────────────┐
                      │    BiliWire     │  (SwiftProtobuf 生成模型与帧编解码)
                      └─────────────────┘
```

## 3. 目录结构

```text
BiliMac/
├── AGENTS.md                       # 最高级别双端协作与工程约束清单
├── ARCHITECTURE.md                 # 本文件：架构与目录清单（随代码同步更新）
├── .antigravityignore              # Antigravity 上下文隔离配置
├── Package.swift                   # 根聚合包（声明 BiliMacApp 与本地包依赖）
├── App/                            # BiliMacApp 源码（入口、导航、多窗口路由与页面）
│   ├── BiliMacApp.swift            # SwiftUI 入口、前台激活、多窗口 Scene、托盘隐藏与退出心跳协调（BiliAppTerminationCoordinator）、PlaylistPlayerView 与 Settings 场景
│   ├── AppSettings.swift           # 偏好设置模型（UserDefaults 持久化与 WebDAV JSON 快照导出/恢复）
│   ├── SettingsView.swift          # 原生 macOS Settings 窗口（⌘,，支持设置搜索、播放/弹幕/空降助手/WebDAV 云同步）
│   ├── PlaybackCommands.swift      # 播放菜单栏与 @FocusedValue 焦点安全桌面快捷键
│   ├── LoginSheetView.swift        # CoreImage 二维码生成与 TV/HD 扫码登录弹窗
│   ├── VideoCardView.swift         # 视频卡片组件（含右键「在新窗口播放」）与自适应 LazyVGrid 网格
│   ├── FeedViews.swift             # 推荐流（不感兴趣过滤）、热门多分区与搜索（视频/番剧/专栏/UP 主）
│   ├── PgcViews.swift              # 番剧影视发现索引、个人追番/追剧列表与选集详情页
│   ├── LiveViews.swift             # 直播广场（推荐/关注/分区/搜索）与原生 AVPlayer HLS + WebSocket 实时弹幕/SC 直播间
│   ├── ArticleAudioViews.swift     # 专栏文章原生阅读页（含专栏评论区与阅读历史上报）与音频专区（热门音频/au直达/AVPlayer播放）
│   ├── DownloadCastViews.swift     # 离线缓存管理器、缓存列表与本地播放、Apple AirPlay 与局域网 DLNA 投屏弹窗
│   ├── AccountToolsViews.swift     # 账号中心（关注/粉丝/勋章墙/硬币经验/登录日志）与视频二维码分享海报导出面板
│   ├── DynamicFeedView.swift       # 关注动态时间线（全部/视频/专栏）、动态详情评论页、发布与转发动态
│   ├── MessagesView.swift          # 消息中心（私信会话与实时收发、回复我的/@我的/收到的赞）
│   ├── LibraryViews.swift          # 观看历史（搜索/暂停/清空）、稍后再看（搜索/全部播放/清空）与收藏夹（创建/订阅/搜索/增删/连播）
│   ├── CommentsPanelView.swift     # 通用评论区（表情包选择、@提及、关键词过滤、排序、发评、点赞、删评与楼中楼弹窗）
│   ├── UserSpaceView.swift         # UP 主空间页（投稿/合集列表/最近投币/动态、关注分组弹窗与拉黑操作）
│   ├── VideoInteractionSheets.swift # 独立投币弹窗与目标收藏夹多选弹窗
│   ├── PlayerAdvancedViews.swift   # 字幕叠加层、章节看点条、AI 总结弹窗、发弹幕栏、弹幕屏蔽词与窗口置顶工具
│   ├── VideoshotPreviewView.swift  # 缩略图雪碧图缓存裁剪器、Clear Glass 预览浮层与带空降标记的交互进度条
│   ├── LiquidGlassPlayerOverlay.swift # macOS 26/27 Clear Glass 播放器 HUD（GlassEffectContainer 统一驱动、时间轴微组件隔离与液态形变）
│   ├── PlayerMoreSettingsSheet.swift  # 播放器高级设置、弹幕列表/设置、字幕样式与播放地址检查弹窗（原生半透明玻璃材质）
│   ├── VideoDetailView.swift       # 视频详情（原生 .inspector 右侧栏）、DASH 选流、libmpv 真渲染、跨端云端/本地记忆播放与心跳、弹幕/字幕持久化、AI总结/看点/弹幕发评、纯音频与截图
│   ├── AccountSecurityViews.swift  # 多账号角色管理、RSA 密码/短信登录、黑名单、登录设备、空间隐私与关注分组管理视图（M12）
│   ├── PlayerBatch2Views.swift     # SponsorBlock 提交投票、云端弹幕屏蔽同步、视频笔记、PGC 长短评与原图保存面板（M13）
│   ├── Batch3Views.swift           # 富媒体动态创作（9图BFS/话题/投票/预约/定时）、话题广场、文集连读、BGM 音乐与电竞赛事面板（M14）
│   ├── Batch4Views.swift           # 空间扩展分区（音频/课堂/图文/赞过/大航海/充电榜/搜动态）、资料编辑、订阅与多元收藏、直播进阶工具与私信会话设置（M15）
│   ├── ShutdownAndAboutViews.swift # 定时关闭服务（含播完本集）与关于/检查更新面板（M16）
│   ├── BiliLogViewer.swift         # 自动脱敏环形诊断日志存储与日志查看导出面板（M16）
│   ├── BiliDeepLinkRouter.swift    # BV/av/ep/ss/cv/au 与 bilibili:// 深度链接解析路由器（M16）
│   ├── BiliWebViewSheet.swift      # 注入登录态 Cookie 的 WKWebView 内置鉴权浏览器弹窗（M16）
│   ├── Batch5Views.swift           # 番剧/国创放送时间表、直播高能榜与粉丝牌、私信关键词屏蔽与 Gaia 风控验证弹窗（M17）
│   ├── PlaybackQueueManager.swift  # 全局播放队列管理与合集连播弹窗（队列排序/插播/移出与自动顺序连播，M20）
│   ├── PlayerM21M23Views.swift     # GIF 导出、实时在看人数、争议警告、互动分支、自定义倍速、点击弹幕交互与双语外挂字幕（M21-M23）
│   ├── CommentsDynamicM24M25Views.swift # 评论发图附件栏、发评/动态反诈状态、树形楼中楼、我的评论与直播 UP 主横条（M24-M25）
│   ├── MessagesM26Views.swift      # 系统通知列表、未关注人折叠信箱、私信全局设置、联系人选择与私信发图（M26）
│   └── M27M28Views.swift           # 音频独立播放器、空间扩展分区、收藏夹整理、直播全屏 SC、CDN 测速、侧边栏排序与菜单栏常驻（M27-M28）
├── Packages/
│   ├── BiliWire/                   # gRPC 5 字节帧编解码、轻量 Protobuf Wire 与元数据头（零 UI 依赖）
│   │   ├── Sources/BiliWire/
│   │   │   ├── BiliWireVersion.swift   # 协议包版本信息
│   │   │   ├── GrpcFrameCodec.swift    # gRPC 5 字节帧头编解码与系统 zlib GZip 压缩/解压
│   │   │   ├── ProtoWire.swift         # 零第三方依赖 ProtoWriter/ProtoReader 与 BiliGrpcStatus
│   │   │   └── BiliGrpcMetadata.swift  # x-bili-*-bin 元数据 Base64 请求头构造
│   │   └── Tests/BiliWireTests/        # 帧往返、ProtoWire、元数据头与状态解码测试
│   ├── BiliAPI/                    # 核心网络、双签名、gRPC、凭证与业务服务（零 UI 依赖）
│   │   ├── Sources/BiliAPI/
│   │   │   ├── BiliAPIError.swift      # 统一错误定义（HTTP、API、解码、Keychain、未登录）
│   │   │   ├── BiliConstants.swift     # 域名常量与 Android HD 公开 AppKey/AppSec/UA
│   │   │   ├── WbiSigner.swift         # WBI 32 位重排表、每日 mixinKey 缓存与 w_rid 签名
│   │   │   ├── AppSigner.swift         # AppSign 参数排序、RFC 3986 编码与 MD5 签名
│   │   │   ├── BiliCredentials.swift   # AccountRole、BiliCredentials（脱敏日志）与匿名指纹模型
│   │   │   ├── CredentialStore.swift   # CredentialStoreProtocol、Keychain 与内存测试存储
│   │   │   ├── AccountRouter.swift     # App/Web/登录分流、Set-Cookie 捕获、spi 与 buvidActive
│   │   │   ├── BiliClient.swift        # actor + ephemeral URLSession 与 BiliEnvelope 解码
│   │   │   ├── GrpcClient.swift        # gRPC-over-HTTP/2 客户端与 Grpc-Status 统一错误解包
│   │   │   ├── AuthService.swift       # TV/HD 扫码获取/轮询、Nav 用户信息与退出登录
│   │   │   ├── VideoModels.swift       # 视频卡片、详情、DASH 流、搜索与完整评论共享模型
│   │   │   ├── SearchModels.swift      # 搜索时长筛选、热搜榜单与 UP 主搜索结果模型
│   │   │   ├── FeedService.swift       # 首页推荐流、综合热门、分区排行榜、每周必看与入站必刷服务
│   │   │   ├── SearchService.swift     # 视频/番剧/专栏/UP 主搜索（v_voucher 风控拦截）、搜索联想与热搜榜单
│   │   │   ├── ArticleAudioModels.swift # 专栏文章卡片/详情与音频曲目/流模型
│   │   │   ├── ArticleAudioService.swift # 专栏正文解析、UP主专栏与音频专区播放流服务
│   │   │   ├── AccountToolsModels.swift # 关注/粉丝用户、粉丝勋章与硬币/经验/登录日志模型
│   │   │   ├── AccountToolsService.swift # 关注/粉丝列表、勋章墙与硬币/经验/登录日志服务
│   │   │   ├── WebDAVSyncService.swift # 基于 URLSession 的 WebDAV 配置备份与恢复客户端
│   │   │   ├── PgcModels.swift         # PGC 番剧影视分类、索引卡片、追番分页、剧集与详情模型
│   │   │   ├── PgcService.swift        # PGC 番剧索引、个人追番/追剧、详情与追番操作服务
│   │   │   ├── PlayerExtrasModels.swift # CC/AI 字幕轨与条目、章节看点与 AI 视频总结模型
│   │   │   ├── PlayerExtrasService.swift # /x/player/wbi/v2 字幕与看点、字幕文件及 AI 总结拉取服务
│   │   │   ├── LiveModels.swift        # 直播间卡片、详情、画质、分区、实时弹幕与 SC 模型
│   │   │   ├── LiveService.swift       # 直播推荐/关注/分区/搜索、房间流、进房历史上报（roomEntryAction）、弹幕服务器与发弹幕服务
│   │   │   ├── LiveTraceService.swift  # 直播间在线心跳服务（x25Kn/E 与 x25Kn/X，优先 LIVE_BUVID 与迭代 HMAC 签名）
│   │   │   ├── LiveDanmakuClient.swift # 原生 WebSocket + zlib/brotli 直播实时弹幕与 SC 客户端
│   │   │   ├── MessageModels.swift     # 未读汇总、系统通知、私信会话与聊天消息模型
│   │   │   ├── MessageService.swift    # 消息未读、回复/@/赞通知流、私信会话拉取与发送服务
│   │   │   ├── VideoService.swift      # 视频详情、相关推荐、DASH PlayURL、点赞/投币/三连、云端续播进度（.heartbeat）、心跳与浏览历史上报（/x/v2/history/report）及缩略图
│   │   │   ├── ReplyService.swift      # 评论列表、楼中楼、发评/点赞/删评、表情包面板与 gRPC 通道
│   │   │   ├── SpaceModels.swift       # UP 主空间路由、资料、投稿排序、合集/系列、关注分组与关系操作模型
│   │   │   ├── SpaceService.swift      # UP 主资料、投稿、合集列表、最近投币、空间动态、关注分组与拉黑服务
│   │   │   ├── LibraryModels.swift     # 动态（含评论标识）、历史、稍后再看、收藏夹归属、续播进度与缩略图模型
│   │   │   ├── DynamicService.swift    # 关注动态、空间动态、发布文字动态与转发动态服务
│   │   │   ├── LibraryService.swift    # 观看历史（删除/清空/暂停）、稍后再看（增删/清空）与收藏夹（创建/订阅/搜索/增删）
│   │   │   ├── DanmakuService.swift    # gRPC 6 分钟分片弹幕 DmSegMobile 与弹幕发送服务
│   │   │   ├── SponsorBlockService.swift # SponsorBlock 空降片段拉取与防循环跳过匹配器
│   │   │   ├── AccountSecurityService.swift # 多账号角色切换、黑名单、登录设备审计、15项空间隐私与关注分组 CRUD/排序服务（M12）
│   │   │   ├── Batch2Services.swift    # 云端弹幕屏蔽/点赞/举报/撤回、SponsorBlock 提交/投票/统计、视频笔记 CRUD 与 PGC 点评服务（M13）
│   │   │   ├── Batch3Services.swift    # BFS 多图上传、富媒体动态/投票/预约/话题、专栏文集、BGM 音乐与电竞赛事服务（M14）
│   │   │   ├── SpaceExtendedService.swift # 空间音频/课堂/图文/赞过/投币/大航海/充电榜/动态搜索与资料编辑服务（M15）
│   │   │   ├── LibraryExtendedService.swift # 订阅合集/收藏夹管理、收藏排序/复制/移动与专栏/课堂/话题收藏服务（M15）
│   │   │   ├── LiveMessageExtendedService.swift # 直播表情/屏蔽词/屏蔽用户/样式弹幕与私信折叠会话/置顶/免打扰/图片发送服务（M15）
│   │   │   ├── Batch5Services.swift    # Gaia 风控验证、番剧时间表、直播高能榜/点赞/粉丝牌、私信关键词屏蔽(gRPC)与空间追番/收藏夹服务（M17）
│   │   │   ├── Batch6Services.swift    # 评论一键翻译服务与离线弹幕 XML / WebVTT 字幕本地化格式器（M18）
│   │   │   ├── PlayerM22Services.swift # 实时在看人数、争议警告与互动视频分支节点服务（M22）
│   │   │   ├── ReplyDynamicM24M25Services.swift # 评论/动态反诈检测、点踩/举报/置顶、带图发评、细粒度过滤引擎与直播 UP 主服务（M24-M25）
│   │   │   ├── WhisperM26Service.swift # 系统通知、未关注人二级信箱、私信全局设置、消息撤回与图片发送服务（M26）
│   │   │   ├── M27EcosystemServices.swift # 音频曲目流、收藏夹排序移动与空间扩展分区服务（M27）
│   │   │   └── NetworkToolsM28Service.swift # 多 CDN 测速、HTTP 代理与网络重试配置服务（M28）
│   │   └── Tests/BiliAPITests/         # 黄金向量、分流、扫码、gRPC、信息流、资料库、弹幕、空降助手与 M8 搜索/资料库管理/直播测试
│   ├── BiliMedia/                  # macOS 原生双内核播放引擎、弹幕渲染与系统媒体控制（不依赖 BiliAPI）
│   │   ├── Sources/BiliMedia/
│   │   │   ├── PlaybackEngine.swift    # PlaybackState、MediaPlaybackSource、编码/音质偏好与统一播放协议
│   │   │   ├── SegmentIndexParser.swift # ISO BMFF MP4 sidx (v0/v1) 索引盒解析与 ByteSpan
│   │   │   ├── DashBridge.swift        # 127.0.0.1 本地 HLS v7 代理（UUID Token + Range 206）
│   │   │   ├── AVPlayerEngine.swift    # 主力 AVPlayer 内核（DashBridge / 周期观察 / shutdown）
│   │   │   ├── MPVLibraryLoader.swift  # 运行时 dlopen/dlsym 探测 libmpv（零编译期硬链接）
│   │   │   ├── MPVPlaybackEngine.swift # libmpv 播放内核实现、wid 宿主绑定与外挂字幕支持
│   │   │   ├── MPVVideoPlayerView.swift # NSViewRepresentable + IOSurface 三缓冲离屏渲染宿主视图（glFinish 同步与按需重绘，防杜比/HDR 闪屏）
│   │   │   ├── BiliVideoPlayerView.swift # NSViewRepresentable 封装 AVKit.AVPlayerView
│   │   │   ├── DanmakuEngine.swift     # 弹幕轨道防碰撞调度器、固定弹幕生命周期与 Seek 重置
│   │   │   ├── DanmakuOverlayView.swift # TimelineView + Canvas 零事件遮挡弹幕叠加层（系统字体）
│   │   │   ├── NowPlayingController.swift # MPNowPlayingInfoCenter + MPRemoteCommandCenter 多窗口令牌控制
│   │   │   ├── PlayerMediaExtras.swift # VideoFitMode 画面填充模式、Mode-7 高级弹幕规格与原生 GIF 动图导出器（M13）
│   │   │   └── PlayerM22MediaExtras.swift # mpv 高级音视频参数模型与 SRT/VTT/ASS 外挂字幕解析器（M22-M23）
│   │   └── Tests/BiliMediaTests/       # sidx 解析、DashBridge Loopback、mpv 探测/渲染宿主、AVPlayer 与弹幕调度测试
│   └── BiliDesign/                 # macOS 原生视觉组件、液态玻璃双层光学体系、Apple 原生排版与全局提示
│       └── Sources/BiliDesign/
│           ├── BiliSpacing.swift       # 统一布局间距常量
│           ├── BiliRadius.swift        # 连续圆角与同心圆角阶梯常量
│           ├── BiliTypography.swift    # Apple HIG macOS 语义字阶（SF Pro/PingFang SC、SF Rounded、New York 衬线、SF Mono，严格 >=10pt）
│           ├── BiliGlass.swift         # 纯原生 macOS 26+ Liquid Glass 容器/形变/滚动边缘/背景延展/同心裁剪与 ToolbarSpacer 原语
│           ├── BiliDesignSystem.swift  # 双层光学表面（BiliCardSurface vs BiliFloatingGlass）、弹窗头、色板、头像与缓存图片组件
│           ├── BiliToast.swift         # 全局顶部悬浮液态玻璃胶囊提示组件（含 Materialize 过渡与减弱动态降级）
│           └── LatexToUnicodeConverter.swift # 评论与动态 LaTeX 数学公式原生 Unicode 轻量渲染转换器（M16）
├── Scripts/
│   ├── verify.sh                   # 本地 4 道验证门禁脚本
│   ├── generate_icons.swift        # 浅色/深色双套 .iconset 与 ImageIO .icns 生成脚本
│   └── package_app.sh              # Release 打包脚本（默认 -O/-dead_strip/strip -x/Assets.car/codesign）
└── docs/
    ├── specs/                      # Gemini 输出的阶段规格书（M0 ~ M11）
    └── handoff/
        ├── CURRENT_TASK.md         # 当前待 Antigravity 执行的任务单
        └── EXECUTION_REPORT.md     # Antigravity 回传的执行与门禁报告
```

## 4. 关键技术决策

- **网络层**：基于 `URLSession`（原生支持 HTTP/2、TLS 1.3、`br`/`gzip`）与 Swift `actor`，避免引入第三方重型网络框架。
- **双播放内核**：统一抽象 `@MainActor protocol PlaybackEngine`；`AVPlayer` 负责低功耗点播与系统原生画中画，macOS `libmpv` + `libass` 负责全格式硬解、高级弹幕渲染与超分着色器。
- **纯 macOS 26+ 打包与体积控制**：全仓库锁定 `macOS 26.0+` 与 `Swift 6.2`，通过 `Scripts/package_app.sh` 统一执行图标生成、`Assets.car` 编译/预编译兜底、默认 `-O` + `-dead_strip` + `strip -x` 瘦身以及 `codesign --verify --deep --strict` 严格验签。
- **验证门禁**：通过 `./Scripts/verify.sh` 统一执行单元测试、完整构建、文档同步检查与代码洁净度检查。
