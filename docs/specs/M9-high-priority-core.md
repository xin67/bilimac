# M9 规格书：高优先级核心能力全量补齐（PGC 番剧、播放器进阶、直播实时互动、动态详情与发动态、消息中心与私信）

## 1. 目标范围
对照 PiliPlus 核心能力清单，补齐桌面端 B 站客户端的五大高优先级模块：
1. **番剧 / 影视（PGC）**：索引发现、个人追番/追剧列表、番剧详情页、追番/取消追番与选集点播。
2. **播放器进阶能力**：发送视频弹幕、本地关键词弹幕屏蔽（持久化）、CC/AI 字幕加载与实时叠加渲染、章节看点（ViewPoints）跳转、AI 视频总结（含可点击时间戳）、纯音频模式、窗口置顶迷你画中画与桌面截图。
3. **直播间实时互动**：推荐/关注直播/分区筛选/直播搜索四模式切换；原生 `URLSessionWebSocketTask` + `Compression`（zlib/brotli）实时弹幕流与 SuperChat（醒目留言）展示；直播间内发送弹幕。
4. **动态详情与发动态**：全部/视频/专栏三标签筛选；动态详情页接入复用评论区（支持动态 `comment_id_str` / `comment_type`）；发布文字动态与转发动态。
5. **消息中心与私信**：未读计数汇总、回复我的 / @我的 / 收到的赞通知流、私信会话列表、聊天记录与实时发送私信。

## 2. 模块变更清单
- **BiliAPI**：
  - 新增 `PgcModels.swift`、`PgcService.swift`
  - 新增 `PlayerExtrasModels.swift`、`PlayerExtrasService.swift`
  - 新增 `MessageModels.swift`、`MessageService.swift`
  - 新增 `LiveDanmakuClient.swift`
  - 更新 `DanmakuService.swift`（`sendDanmaku`）、`LiveModels.swift`、`LiveService.swift`（分区/关注/搜索/弹幕服务器/发弹幕）、`LibraryModels.swift`、`DynamicService.swift`（动态评论标识/发动态/转发）
- **BiliMedia**：
  - 更新 `DanmakuEngine.swift`（`DanmakuRenderConfig.blockedKeywords` 关键词过滤）
- **BiliMacApp**：
  - 新增 `PgcViews.swift`、`PlayerAdvancedViews.swift`、`MessagesView.swift`
  - 更新 `AppSettings.swift`、`CommentsPanelView.swift`、`DynamicFeedView.swift`、`LiveViews.swift`、`VideoDetailView.swift`、`BiliMacApp.swift`

## 3. 工程与验证约束
- 全量遵循 Swift 6 严格并发、`macOS 14.0+` 目标与 Clean-Room 实现。
- `BiliWire` / `BiliAPI` 零 `SwiftUI` / `AppKit` 依赖；全仓零 `UIKit` / `OpenGLES` / `print(` / `TODO(blocking)`。
- 所有写操作（追番、发弹幕、发/转发动态、发私信）未登录时均严格抛出 `BiliAPIError.unauthenticated` 并在 UI 层通过 `BiliToastCenter` 提示。
