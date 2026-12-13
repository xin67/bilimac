# M4：macOS 多窗口独立播放、个人资料库与互动评论规格书

> **适用模块**：`Packages/BiliAPI`、`App/`  
> **严格约束**：`BiliAPI` 严禁 `import SwiftUI` / `AppKit`；所有 UI 统一使用 macOS 默认系统字体；每个独立播放窗口关闭时必须显式调用 `shutdown()` 释放端口与播放器；严禁引入外部 SPM 依赖。

---

## 1. `BiliAPI` 新增业务服务

### 1.1 `DynamicService.swift`（关注动态时间线）
- `fetchFeed(type: DynamicFeedType = .video, offset: String? = nil) async throws -> DynamicFeedPage`
  - `GET https://api.bilibili.com/x/polymer/web-dynamic/v1/feed/all`（`role: .main`, `signing: .none`）
  - 参数：`type`（`"all"` / `"video"`）、`offset`（可选，非空时传递）、`features="itemOpusStyle,listOnlyfans,opusBigCover,onlyfansVote,decorationCard,onlyfansAssetsV2,forwardListHidden,ugcDelete,onlyfansQaCard,commentsNewVersion"`。
  - 解码：`items: [DynamicFeedItem]`、`offset: String`、`hasMore: Bool`。
  - 每个 `DynamicFeedItem` 提取：`idStr`、`type`（如 `DYNAMIC_TYPE_AV`、`DYNAMIC_TYPE_DRAW`、`DYNAMIC_TYPE_WORD`）、作者（`mid`, `name`, `face`, `pubAction`, `pubTime`）、正文文本、以及可选关联视频卡片 `VideoCardItem?`（视频投稿动态可直接点击播放）。

### 1.2 `LibraryService.swift`（历史记录、稍后再看与收藏夹）
1. **观看历史 `fetchHistory(max: Int64 = 0, viewAt: Int64 = 0, pageSize: Int = 20) async throws -> HistoryPage`**
   - `GET https://api.bilibili.com/x/web-interface/history/cursor`（`role: .main`, `signing: .none`, 参数 `type="archive"`, `ps`, `max`, `view_at`）。
   - 返回：`items: [HistoryVideoItem]`（含 `bvid`、`aid`、`cid`、`title`、`cover`、`authorName`、`duration`、`progress`、`viewAt`，并提供转换 `toVideoCardItem()` 方法）与下一页游标 `cursorMax`、`cursorViewAt`。
2. **稍后再看 `fetchWatchLater(page: Int = 1, pageSize: Int = 20) async throws -> WatchLaterPage`**
   - `GET https://api.bilibili.com/x/v2/history/toview/web`（`role: .main`, `signing: .wbi`, 参数 `pn`, `ps`, `viewed=0`, `key=""`, `asc=false`, `need_split=true`, `web_location=333.881`）。
   - 返回：`count: Int`、`items: [VideoCardItem]`。
3. **加入稍后再看 `addToWatchLater(bvid: String) async throws`**
   - `POST https://api.bilibili.com/x/v2/history/toview/add`（`role: .main`, `Content-Type: application/x-www-form-urlencoded`, body: `bvid=<bvid>&csrf=<csrf>`）。
4. **用户收藏夹列表 `fetchFavFolders(mid: Int64, page: Int = 1, pageSize: Int = 20) async throws -> [FavFolder]`**
   - `GET https://api.bilibili.com/x/v3/fav/folder/created/list`（`role: .main`, `up_mid`, `pn`, `ps`）。
   - 返回：`[FavFolder(id, title, mediaCount)]`。
5. **收藏夹视频列表 `fetchFavResources(mediaId: Int64, page: Int = 1, pageSize: Int = 20) async throws -> FavResourcePage`**
   - `GET https://api.bilibili.com/x/v3/fav/resource/list`（`role: .main`, `media_id`, `pn`, `ps`, `order="mtime"`, `type=0`, `tid=0`, `platform="web"`）。
   - 返回：`hasMore: Bool`、`items: [VideoCardItem]`。

### 1.3 `VideoService.swift` 互动能力扩展
1. **查询视频互动状态 `fetchRelation(bvid: String) async throws -> VideoRelationStatus`**
   - `GET https://api.bilibili.com/x/web-interface/archive/relation`（`role: .main`, `bvid`）。
   - 返回：`liked: Bool`、`coinCount: Int`、`favorited: Bool`。
2. **点赞 / 取消点赞 `setLike(bvid: String, like: Bool) async throws`**
   - `POST https://api.bilibili.com/x/web-interface/archive/like`（`role: .main`, Form: `bvid`, `like` (`1` 点赞 / `2` 取消), `csrf`）。
3. **一键三连 `tripleAction(bvid: String) async throws -> TripleActionResult`**
   - `POST https://api.bilibili.com/x/web-interface/archive/like/triple`（`role: .main`, Form: `bvid`, `csrf`, `source=web_normal`, `eab_x=2`, `ramval=0`, `ga=1`）。
   - 返回：`liked: Bool`、`coined: Bool`、`favorited: Bool`。

---

## 2. `App/` macOS 原生多窗口与完整桌面外壳

### 2.1 命令行与 Xcode 统一前台激活（`BiliMacApp.swift`）
- 增加 `@NSApplicationDelegateAdaptor(BiliMacAppDelegate.self)`，在 `applicationDidFinishLaunching` 中执行 `NSApp.setActivationPolicy(.regular)` 与 `NSApp.activate(ignoringOtherApps: true)`，确保 `swift run BiliMacApp` 与 Xcode 启动均能正常获得窗口焦点与键盘输入。

### 2.2 多窗口独立播放架构
- 定义可路由结构 `VideoWindowRoute: Codable, Hashable, Sendable`（包含 `item: VideoCardItem`）。
- 在 `BiliMacApp` 的 `body` 中并行声明两个 Scene：
  1. 主窗口：`WindowGroup("BiliMac")`（`NavigationSplitView`）。
  2. 独立播放窗：`WindowGroup("播放", id: "video-player", for: VideoWindowRoute.self)`，默认尺寸 `1024 x 720`，每个窗口独立持有自己的 `VideoDetailViewModel` 与播放器内核实例，窗口关闭时通过 `.onDisappear` 独立执行 `shutdown()`。
- 在所有视频卡片右键菜单（`.contextMenu`）以及内嵌 `VideoDetailView` 顶部工具栏提供**「在新窗口播放」**动作（调用 `@Environment(\.openWindow)`）。

### 2.3 侧边栏升级与个人资料库视图
将侧边栏拆分为两个原生 `Section`：
- **发现**：推荐、热门、搜索
- **我的**：动态（接入 `DynamicService`，支持「视频」/「全部」切换与加载更多）、观看历史（接入 `LibraryService.fetchHistory` + 游标加载更多）、稍后再看（接入 `LibraryService.fetchWatchLater`）、收藏夹（左侧/顶部选择收藏夹 + 右侧视频网格）
- 未登录访问「我的」下页面时，展示清晰空状态并附带「扫码登录」按钮。

### 2.4 `VideoDetailView` 互动栏、评论区与相关推荐
- 在播放器控制栏下方新增**互动操作条**：点赞、一键三连、加入稍后再看（未登录提示先登录，已登录实时回显状态与 Toast/状态文字）。
- 在详情页下方使用分段控件（`Picker(..., selection:).pickerStyle(.segmented)`）切换三个面板：
  1. **简介与相关推荐**：视频简介 + 相关视频网格（点击可切换播放或新窗口打开）。
  2. **评论区**：接入 `ReplyService.fetchReplies(oid: detail.aid)`，展示评论作者、内容、点赞数与发布时间，支持刷新与加载下一页。
  3. **分 P 列表**（多 P 视频时展示，或与简介并排显示）。

---

## 3. 单元测试要求（`BiliAPITests`）

新增 `DynamicAndLibraryTests.swift`，使用 `MockURLProtocol` 覆盖：
1. `DynamicService.fetchFeed` 解码视频动态与图文动态及 `offset`/`hasMore` 翻页字段。
2. `LibraryService` 覆盖观看历史游标解析、稍后再看 WBI 请求、收藏夹列表与资源列表解码、`addToWatchLater` 表单与 CSRF 校验。
3. `VideoService` 互动状态查询、点赞/取消点赞表单参数与一键三连解码。
