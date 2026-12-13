# M10 中优先级体验增强规格书

## 1. 目标范围

对照 `PiliPlus` 补齐全部 4 组中优先级功能，完善 UP 主空间、收藏夹/历史/稍后再看管理与队列连播、搜索发现流及评论区高级交互。

## 2. 功能清单与落地实现

### 2.1 UP 主空间深度功能
- **协议层（`SpaceModels.swift` / `SpaceService.swift`）**：
  - 新增 `SpaceRelationAction`（关注 / 取关 / 拉黑 / 取消拉黑）、`FollowTagItem`、`SpaceSeasonSeriesItem`。
  - 新增 `fetchSeasonsAndSeries(mid:page:pageSize:)`、`fetchCoinVideos(mid:)`、`fetchFollowTags()`、`assignFollowTags(mid:tagIDs:)` 与 `modifyRelation(mid:action:)`。
- **界面层（`UserSpaceView.swift`）**：
  - 空间分区扩展为 4 个页签：`投稿视频`、`合集列表`、`最近投币`、`动态`。
  - 合集列表支持点击「全部播放」直接进入队列连播；头卡右侧新增「更多」菜单支持「设置关注分组」弹窗与「拉黑 / 取消拉黑」操作。

### 2.2 收藏夹、历史、稍后再看深度管理与队列连播
- **协议层（`LibraryService.swift`）**：
  - `fetchFavResources` 支持 `keyword` 夹内检索；新增 `fetchCollectedFavFolders`（订阅收藏夹）、`createFavFolder`、`deleteFavFolder`。
  - 新增 `clearHistory`、`fetchHistoryPaused`、`setHistoryPaused`（暂停/恢复历史记录）与 `clearWatchLater`。
- **队列连播（`BiliMacApp.swift`）**：
  - 新增 `PlaylistQueueRoute` 与 `PlaylistPlayerView`，在主窗口与独立播放窗口均注册导航路由，提供顶部队列进度条、上一个/下一个切换与播放列表弹窗选集。
- **界面层（`LibraryViews.swift`）**：
  - `HistoryScreen`：本地关键词搜索、暂停/恢复记录开关与「清空历史」二次确认。
  - `WatchLaterScreen`：本地关键词搜索、「全部播放」队列连播入口与「清空」二次确认。
  - `FavoritesScreen`：「我创建的 / 我订阅的」切换、收藏夹内关键词搜索、「新建收藏夹」弹窗、右键删除收藏夹与「全部播放」入口。

### 2.3 搜索与发现流补全
- **协议层（`FeedService.swift` / `SearchService.swift`）**：
  - `FeedService` 新增 `RankingCategory`、`PopularWeeklyIssue`、`fetchRanking(rid:)`、`fetchWeeklySeriesList()`、`fetchWeeklyDetail(number:)`、`fetchPreciousVideos()`。
  - `SearchService` 新增 `SearchPgcPage` 与 `searchPgc(keyword:page:searchType:)`。
- **界面层（`FeedViews.swift`）**：
  - `FeedGridScreen`：热门页新增 `综合热门 / 排行榜（10 分区筛选）/ 每周必看（期数选择）/ 入站必刷` 子页签；推荐页卡片右键新增「不感兴趣」过滤并展示 Toast 提示。
  - `SearchScreen`：在已有搜索联想与排序筛选基础上新增「番剧」搜索标签页，结果卡片支持直接跳转 `PgcSeasonDetailView`。

### 2.4 评论区高级交互
- **协议层（`ReplyService.swift`）**：
  - 新增 `ReplyEmoteItem`（含内置常用表情回退）与 `fetchReplyEmotes()`。
- **界面层（`CommentsPanelView.swift`）**：
  - 输入栏新增 B 站表情选择弹窗（`face.smiling`）与快速 `@` 提及菜单（支持插入当前评论区用户名）。
  - 评论区顶部新增本地关键词筛选输入框，支持按评论正文或昵称即时过滤。
