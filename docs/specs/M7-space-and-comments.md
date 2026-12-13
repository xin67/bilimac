# M7 规格书：UP 主空间与完整评论区

## 1. 目标范围

1. **BiliAPI：UP 主空间服务（`SpaceModels.swift` / `SpaceService.swift` / `DynamicService.swift`）**
   - `UserSpaceRoute`、`UserSpaceProfile`、`SpaceVideoSortOrder`、`SpaceVideoPage` 模型（零 UI 依赖，`Sendable`）。
   - `SpaceService.fetchProfile(mid:)`：并发聚合 `/x/space/wbi/acc/info`（WBI 签名）、`/x/relation/stat` 与 `/x/space/upstat`，非关键统计失败时平滑降级。
   - `SpaceService.fetchVideos(mid:page:pageSize:order:keyword:)`：调用 `/x/space/wbi/arc/search`（WBI 签名），支持按最新发布 / 最多播放 / 最多收藏排序及空间内关键词搜索。
   - `DynamicService.fetchSpaceFeed(mid:offset:)` & `SpaceService.fetchDynamics(mid:offset:)`：调用 `/x/polymer/web-dynamic/v1/feed/space`，复用关注动态解析器。
   - `SpaceService.modifyRelation(mid:follow:)`：调用 `/x/relation/modify`（`act=1/2` + CSRF），未登录严格抛出 `BiliAPIError.unauthenticated`。

2. **BiliAPI：完整评论区服务（`VideoModels.swift` / `ReplyService.swift`）**
   - 扩展 `ReplyComment`（保持构造向后兼容）：补充 `root`、`parent`、`isLiked`、`isUpLiked`、`isPinned`、`location`（IP 属地）、`pictures`（评论图片）与 `previewReplies`（内联楼中楼预览）；新增 `ReplySortMode`（按热度 / 按时间）与 `ReplySubPage`。
   - `ReplyService.fetchReplies`：解析置顶评论（`upper.top`）、点赞状态、UP 主觉得很赞、IP 属地、图片与内联子回复。
   - `ReplyService.fetchSubReplies`：调用 `/x/v2/reply/reply` 分页拉取楼中楼。
   - `ReplyService.postReply`：调用 `/x/v2/reply/add` 发表一级评论或楼中楼回复（需登录 + CSRF）。
   - `ReplyService.setReplyLike`：调用 `/x/v2/reply/action` 点赞/取消点赞（需登录 + CSRF）。
   - `ReplyService.deleteReply`：调用 `/x/v2/reply/del` 删除自己的评论（需登录 + CSRF）。

3. **BiliMacApp：UP 主空间页面与完整评论区 UI**
   - `UserSpaceView.swift`：Liquid Glass 顶部资料头卡（封面横幅、头像、Lv 徽章、认证/签名、粉丝/关注/获赞、关注/已关注按钮）、投稿视频网格（排序 + 搜索 + 分页）与空间动态流。
   - `CommentsPanelView.swift`：支持按热度/按时间切换、顶部 Liquid Glass 评论发布框、点赞乐观更新与失败回滚、删评、置顶/UP点赞/IP属地标签、评论图片缩略图与大图预览弹窗、楼中楼详情弹窗（`SubRepliesSheetView` 支持分页、点赞、回复指定楼层、删除）。
   - `BiliMacApp.swift` / `VideoDetailView.swift` / `DynamicFeedView.swift`：主窗口与独立播放窗口注册 `UserSpaceRoute` 导航目标；视频详情页 UP 主栏、评论区头像/昵称与动态卡片作者均可一键跳转 UP 主空间。

## 2. 验证门禁

- 运行 `swift build` 与 Gate 3/4 检查；在本地终端运行 `./Scripts/verify.sh` 执行全部既有单元测试与完整门禁。
