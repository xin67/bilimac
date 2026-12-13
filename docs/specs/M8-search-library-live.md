# M8 规格书：搜索增强、资料库管理与直播基础模块

## 1. 目标范围

1. **BiliAPI：搜索增强（`SearchModels.swift` / `SearchService.swift`）**
   - 新增 `SearchDurationFilter`（全部 / 10 分钟以下 / 10-30 分钟 / 30-60 分钟 / 60 分钟以上）、`SearchTrendingItem`、`SearchUserItem` 与 `SearchUserPage`。
   - `SearchService.fetchTrending(limit:)`：调用 `/x/web-interface/wbi/search/square`（WBI 签名）拉取 B 站热搜榜单。
   - `SearchService.searchUsers(keyword:page:)`：调用 `/x/web-interface/wbi/search/type?search_type=bili_user`（WBI 签名，内置 `v_voucher` 风控拦截）。

2. **BiliAPI：资料库管理（`LibraryService.swift`）**
   - `LibraryService.deleteHistory(aid:)`：调用 `/x/v2/history/delete`（`kid=archive_<aid>` + CSRF）删除单条观看历史。
   - `LibraryService.deleteFromWatchLater(aid:)`：调用 `/x/v2/history/toview/del`（`aid` + CSRF）移出稍后再看。

3. **BiliAPI：直播基础模块（`LiveModels.swift` / `LiveService.swift`）**
   - 新增 `LiveRoomCard`、`LiveRoomDetail`、`LiveQualityOption`、`LiveStreamInfo`。
   - `LiveService.fetchRecommendRooms`（默认走 `/xlive/web-interface/v1/second/getUserRecommend` WBI 签名，分区筛选走 `/xlive/web-interface/v1/second/getListByArea` WBI 签名）、`fetchRoomDetail`（`/xlive/web-room/v1/index/getInfoByRoom` WBI 签名）与 `fetchRoomPlayInfo`（`/xlive/web-room/v2/index/getRoomPlayInfo`，优先选择 `http_hls` + `fmp4/ts` + `avc` 适配 macOS 原生 `AVPlayer`）。

4. **BiliMacApp：搜索升级、资料库操作与直播界面**
   - `FeedViews.swift`：搜索页支持「视频 / UP 主」切换、视频时长筛选、热搜榜单与本地搜索历史（`UserDefaults` 持久化最近 12 条）、输入 BV 号一键直达播放，UP 主搜索卡片点击直接跳转 `UserSpaceView`。
   - `LibraryViews.swift`：观看历史与稍后再看卡片新增右键菜单删除/移出，并接入 `BiliToastCenter` 提示。
   - `LiveViews.swift` & `BiliMacApp.swift`：侧边栏「发现」分区新增「直播」入口，实现在线直播间广场与原生 `AVPlayer` HLS 直播播放页（含清晰度切换、刷新、液态玻璃直播状态徽章、主播跳转空间与 `onDisappear` 资源释放）。

## 2. 验证门禁

- 运行 `swift build` 与 Gate 3/4 检查；在本地终端运行 `./Scripts/verify.sh` 执行全部既有单元测试与完整门禁。
