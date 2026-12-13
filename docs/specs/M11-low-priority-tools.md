# M11 低优先级扩展内容与外围工具规格书

## 1. 目标范围

对照 `PiliPlus` 补齐全部 3 组低优先级扩展能力，覆盖专栏/音频原生体验、离线缓存与 AirPlay/DLNA 投屏、账号中心与 WebDAV/设置搜索/分享海报工具。

## 2. 功能清单与落地实现

### 2.1 图文与音频内容
- **协议层（`ArticleAudioModels.swift`、`ArticleAudioService.swift`、`SearchService.swift`）**：
  - 新增 `ArticleCardItem`、`ArticleDetail`、`AudioTrackInfo`、`AudioStreamInfo`、`SearchArticlePage`。
  - `ArticleService`：支持专栏详情与正文/图片解析（`fetchArticleDetail(cvId:)`）及 UP 主空间专栏列表（`fetchSpaceArticles(mid:)`）。
  - `AudioService`：支持音频元信息（`fetchAudioInfo(auId:)`）、音频播放流（`fetchAudioPlayURL(auId:quality:)`）与热门歌单音频发现（`fetchHitAudioTracks`）。
  - `SearchService`：新增专栏搜索 `searchArticles(keyword:page:)`。
- **界面层（`ArticleAudioViews.swift`、`FeedViews.swift`、`BiliMacApp.swift`）**：
  - `ArticleReaderView`：原生专栏排版阅读页（头图、正文段落、配图网格、浏览器打开原文、专栏评论区 `replyType: 12`）。
  - `AudioCenterScreen`：侧边栏「音频专区」入口，支持热门音频浏览、`au` 号直达与原生 `AVPlayer` 底部播放控制条。
  - `SearchScreen`：新增「专栏」搜索标签页，点击直接进入 `ArticleReaderView`。

### 2.2 离线缓存与投屏
- **离线缓存（`DownloadCastViews.swift`、`VideoDetailView.swift`、`BiliMacApp.swift`）**：
  - `DownloadManager`：将视频流带 `Referer`/`User-Agent` 缓存至 `~/Library/Caches/BiliMac/Downloads/` 并持久化 `manifest.json`，支持实时进度、取消、删除、在访达中显示与本地 `AVPlayer` 弹窗播放。
  - 侧边栏新增「离线缓存」入口（`DownloadsScreen`），视频详情页互动栏新增「缓存」按钮。
- **AirPlay 与 DLNA 投屏（`DownloadCastViews.swift`、`VideoDetailView.swift`）**：
  - 封装原生 macOS `AVRoutePickerView` 支持 Apple AirPlay 隔空播放。
  - 新增 `DLNACastService` 支持 UPnP `AVTransport` SOAP（`SetAVTransportURI` + `Play`）推送当前视频流到局域网 DLNA 设备。
  - 视频详情页互动栏新增「投屏」按钮（弹出 `CastSheetView`）。

### 2.3 账号详情与系统工具
- **协议层（`AccountToolsModels.swift`、`AccountToolsService.swift`、`WebDAVSyncService.swift`）**：
  - `AccountToolsService`：支持关注列表（`fetchFollowings`）、粉丝列表（`fetchFollowers`）、粉丝勋章墙（`fetchFansMedals`）、硬币日志（`fetchCoinLogs`）、经验日志（`fetchExpLogs`）与近期登录设备日志（`fetchLoginLogs`）。
  - `WebDAVSyncService`：基于 `URLSession` 的标准 WebDAV `PUT`/`GET` + Basic Auth 配置备份与恢复服务。
- **界面层（`AccountToolsViews.swift`、`AppSettings.swift`、`SettingsView.swift`、`VideoDetailView.swift`、`BiliMacApp.swift`）**：
  - `AccountCenterScreen`：侧边栏「账号中心」入口，集成关注/粉丝（含搜索与跳转 UP 主空间）、粉丝勋章墙、硬币/经验变动日志与登录日志。
  - `AppSettings` + `SettingsView`：新增设置项顶部即时搜索跳转，以及「云同步」页签支持 WebDAV 上传备份与一键恢复偏好设置。
  - `SharePosterSheetView`：视频详情页互动栏新增「分享」按钮，生成带封面、标题、UP 主、BV 号与二维码的海报卡片，支持复制链接、复制 BV 号及通过 `ImageRenderer` + `NSSavePanel` 导出 2x PNG 海报。
