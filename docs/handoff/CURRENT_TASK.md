# CURRENT_TASK（M12–M16：PiliPlus 剩余未改造功能全量 Swift / AppKit 补齐总任务单）

> **致 Antigravity**：开始前请完整阅读 `AGENTS.md` 与 `ARCHITECTURE.md`。
> - **隔离约束**：严禁访问、扫描或读取 `../LiLite` 与 `../PiliPlus`；若某项 B 站接口字段未在现有 `BiliAPI` 中定义且存在不确定性，按 `AGENTS.md` 两步止损规则在 `docs/handoff/EXECUTION_REPORT.md` 中列出问题交回 Gemini 补充 Spec，禁止自行猜测未文档化字段。
> - **依赖与纯净性**：严禁在 `BiliWire` / `BiliAPI` 中导入 `SwiftUI` / `AppKit` / `MediaPlayer`；严禁让 `BiliMedia` 依赖 `BiliAPI`；严禁引入 `UIKit` 或外部 SPM 依赖；所有 Swift 代码必须以 Clean-Room 方式独立编写并满足 Swift 6 严格并发（`actor` / `@MainActor` / `Sendable`）。
> - **Git 纪律**：所有改动保留在本地 working tree，**严禁执行 `git commit` 或 `git push`**。
> - **分批验收建议**：本任务单包含 5 个完整批次（Batch 1 ~ Batch 5），覆盖对照 `PiliPlus` 梳理出的**全部**未改造及未完善功能，**无任何遗漏**。每完成一个批次即运行 `./Scripts/verify.sh` 确认 4 道门禁全绿，再推进下一批次。

---

## 允许创建 / 修改的文件范围

- `Packages/BiliAPI/Sources/BiliAPI/`（扩展现有服务或新增对应业务 Service/Models 文件，零 UI 依赖）
- `Packages/BiliAPI/Tests/BiliAPITests/`（为新增服务与模型补充离线 Mock 单元测试，禁止修改已有测试断言与 M1 黄金向量）
- `Packages/BiliMedia/Sources/BiliMedia/`（扩展播放内核画面比例、音频输出、GIF/WebP 导出、高级弹幕渲染）
- `Packages/BiliMedia/Tests/BiliMediaTests/`（补充媒体与高级弹幕调度测试）
- `Packages/BiliDesign/Sources/BiliDesign/`（扩展主题强调色、全局字号缩放、LaTeX 文本渲染辅助）
- `App/`（更新现有页面与设置，并新增对应原生 SwiftUI / AppKit 视图与服务）
- `ARCHITECTURE.md`（同步登记全部新增、重命名或删除的核心文件）
- `docs/handoff/EXECUTION_REPORT.md`（按批次记录改动文件清单、接口待确认项及 `./Scripts/verify.sh` 完整输出）

---

## Batch 1（M12）：多账号体系、账号安全与关系管理补齐

### 1.1 多账号管理与分流 UI（补齐 `AccountRouter` 上层界面）
- [ ] 在 `App/` 新增多账号管理界面（集成于 `SettingsView` 与侧边栏账号入口），展示 `CredentialStore.allRoles()` 中已登录账号列表（头像、昵称、UID、角色标签）。
- [ ] 支持一键切换主账号（`.main`）、添加新账号登录、移除单个账号，并支持为「首页推荐 / 视频播放 / 心跳上报」按 `AccountRole` 独立分配账号或设为无痕/匿名模式。

### 1.2 扩展登录方式（账号密码、短信验证码与人机验证）
- [ ] 在 `BiliAPI/AuthService.swift` 扩展：获取 RSA 公钥与盐值、账号密码加密登录、发送短信验证码、短信验证码登录、以及极验（Geetest）验证参数回调校验接口。
- [ ] 在 `App/LoginSheetView.swift` 新增「密码登录」「短信登录」标签页，并通过原生 `WKWebView` 桥接极验人机验证（验证通过后回传 `validate` / `seccode` 完成登录）。

### 1.3 云端黑名单、登录设备管理与空间隐私设置
- [ ] 在 `BiliAPI/AccountToolsService.swift`（或新建 `AccountSecurityService.swift`）新增：
  - 云端黑名单分页拉取（`/x/relation/blacks`）与批量/单条移出黑名单。
  - 登录设备列表拉取与单设备踢出下线。
  - 个人空间隐私设置读取与修改（公开收藏/追番/最近点赞/最近投币/关注列表开关）。
- [ ] 在 `App/AccountToolsViews.swift` 新增「黑名单管理」「登录设备」「空间隐私设置」子页签/弹窗。

### 1.4 关注与关系进阶管理
- [ ] 在 `BiliAPI/SpaceService.swift` 与 `AccountToolsService.swift` 扩展：关注列表服务端关键词搜索、特别关注/悄悄关注/互关分类拉取、关注分组新建/重命名/删除与拖拽排序保存。
- [ ] 在 `App/AccountToolsViews.swift` 补齐关注服务端搜索栏、关系分类筛选器与关注分组管理弹窗。

---

## Batch 2（M13）：播放器控制、弹幕云端同步与空降助手写操作

### 2.1 播放器进阶控制（`BiliMedia` + `App/`）
- [ ] 在 `BiliMedia/PlaybackEngine.swift`、`AVPlayerEngine.swift` 与 `MPVPlaybackEngine.swift` 新增：
  - **画面比例 / 填充模式切换**（适应、填充、拉伸、16:9、4:3，AppKit `AVPlayerView.videoGravity` 与 `libmpv` `video-aspect-override` / `panscan` 双内核同步）。
  - **音频输出设备 / 声道切换**（`libmpv` `audio-device` 枚举与切换，及原生音频路由配置）。
  - **片段截取为 GIF / WebP 动图**（通过 `libmpv` 帧提取或 `AVAssetImageGenerator` + `ImageIO` `CGImageDestination` 原生编码导出，支持起止时间选择与 `NSSavePanel` 保存）。
- [ ] 在 `App/AppSettings.swift` 与 `App/SettingsView.swift` 新增**自定义倍速档位列表**管理（增删改排序），并同步到播放 HUD 倍速菜单。

### 2.2 弹幕云端屏蔽同步、互动与高级弹幕
- [ ] 在 `BiliAPI/DanmakuService.swift`（或新建 `DanmakuBlockService.swift`）新增：
  - B 站云端弹幕屏蔽规则拉取、新增、删除与本地规则双向同步（支持关键词、正则、用户 Hash 屏蔽与按等级/AI 屏蔽权重同步）。
  - 单条弹幕点赞与举报接口。
- [ ] 在 `BiliMedia/DanmakuEngine.swift` 与 `DanmakuOverlayView.swift` 扩展支持 **mode 7 高级定位/动画弹幕**解析渲染（坐标、透明度渐变、旋转、移动轨迹）及基础 BAS 弹幕安全降级解析。
- [ ] 在 `App/PlayerAdvancedViews.swift` 与 `PlayerMoreSettingsSheet.swift` 补齐云端屏蔽同步按钮、正则/用户屏蔽管理、以及弹幕列表右键点赞/举报/屏蔽发送者。

### 2.3 SponsorBlock 空降助手写操作与统计
- [ ] 在 `BiliAPI/SponsorBlockService.swift` 扩展：提交新空降片段（`POST /api/skipSegments`）、对已有片段投票（赞/踩/撤销 `POST /api/voteOnSponsorTime`）、以及查询个人用户提交/节省时长统计。
- [ ] 在 `App/PlayerAdvancedViews.swift` 与 `VideoDetailView.swift` 新增**空降片段标注与提交面板**（在进度条快速打点起止时间、选择分类如广告/片头/片尾/纯享、一键提交）及片段浮层赞/踩投票按钮。

### 2.4 视频详情与 PGC 进阶功能
- [ ] **视频笔记（Note）**：在 `BiliAPI` 新增视频笔记列表拉取、笔记正文读取、创建/编辑/保存笔记接口；在 `VideoDetailView.swift` 增加「笔记」入口与阅读/编辑面板（支持时间戳跳转播放）。
- [ ] **评论区引用搜索与我的评论**：在 `BiliAPI/ReplyService.swift` 扩展评论引用搜索（投稿/番剧/商品卡片）与个人历史评论列表接口；在 `CommentsPanelView.swift` 支持插入引用卡片，并在账号中心增加「我的评论」记录页。
- [ ] **PGC 番剧点评**：在 `BiliAPI/PgcService.swift` 新增番剧短评/长评分页拉取、点赞与发表评分点评接口；在 `PgcViews.swift` 的 `PgcSeasonDetailView` 新增「点评」标签页。
- [ ] **媒体保存与快捷分享面板**：在 `App/` 新增通用 `MediaSavePanelView`（支持视频封面、动态多图、评论原图的一键保存到本地/复制图片/复制原图链接/系统 `NSSharingServicePicker` 分享）。

---

## Batch 3（M14）：动态生态补齐、话题系统、专栏文集与音乐 / 赛事

### 3.1 动态创作进阶与话题系统
- [ ] 在 `BiliAPI/DynamicService.swift` 新增：
  - 图片上传至 B 站 BFS（`upload_bfs`），支持发布图文动态（最多 9 图）与定时发布。
  - 话题广场推荐、话题详情页动态流、以及发布动态时搜索/选择话题。
  - 发起投票动态（`createVote`）与发起预约动态（`createReserve`）。
  - 动态 `@` 提及好友/关注人搜索接口。
- [ ] 在 `App/DynamicFeedView.swift`（或拆分为独立 `DynamicComposerViews.swift`、`DynamicTopicViews.swift`）补齐：
  - 图文动态编辑器（拖拽/`NSOpenPanel` 选图、排序、预览）、`@` 提及弹窗、话题选择器、投票创建弹窗与预约创建弹窗。
  - 话题详情页（点击动态/视频中的 `#话题#` 标签直接跳转）与话题广场发现入口。

### 3.2 专栏文集、BGM 音乐详情与电竞赛事
- [ ] **专栏文集（Article List）**：在 `BiliAPI/ArticleAudioService.swift` 新增文集目录拉取接口；在 `App/ArticleAudioViews.swift` 支持文集目录侧栏与上一篇/下一篇连读。
- [ ] **BGM 音乐详情页（Music）**：在 `BiliAPI/ArticleAudioService.swift` 新增视频 BGM 音乐详情与关联投稿列表拉取；在 `App/` 新增音乐详情页（从视频详情页 BGM 标签跳转，支持试听与浏览同款 BGM 视频）。
- [ ] **电竞赛事信息（Match Info）**：在 `BiliAPI` 新增赛事详情/赛程/比分拉取服务；在 `App/` 新增赛事信息展示页（支持从动态/搜索/直播赛事入口跳转）。

---

## Batch 4（M15）：UP 主空间全量 Tab、收藏订阅细分、直播与私信进阶

### 4.1 UP 主空间扩展 Tab 与个人资料编辑
- [ ] 在 `BiliAPI/SpaceService.swift` 扩展接口：空间音频（`member_audio`）、课堂（`member_cheese`）、漫画（`member_comic`）、图文动态（`member_opus`）、追番（`member_pgc`）、最近点赞（`member_like_arc`）、公开收藏夹（`member_favorite`）、大航海/舰长列表（`member_guard`）、充电榜（`member_upower_rank`）、橱窗商品（`member_shop`）、空间内投稿/动态关键词搜索（`member_search`）、以及本人个人资料（昵称/签名/性别/生日/头像）读取与修改。
- [ ] 在 `App/UserSpaceView.swift` 补齐上述动态按需展示的扩展 Tab（仅当 UP 主有对应数据或为本人空间时显示）、空间内搜索栏与本人资料编辑弹窗。

### 4.2 收藏夹排序、非视频收藏与独立订阅中心
- [ ] 在 `BiliAPI/LibraryService.swift` 扩展：
  - 非视频类收藏拉取（收藏的专栏、课程、视频笔记、话题、PGC 番剧）。
  - 收藏夹列表拖拽排序保存、以及收藏夹内视频排序/移动/复制至其他收藏夹。
  - 独立「我的订阅」合集/订阅源列表与订阅详情页拉取、取消订阅。
- [ ] 在 `App/LibraryViews.swift` 补齐收藏夹分类切换（视频/专栏/课程/笔记/话题）、收藏夹与夹内视频拖拽排序，以及独立「我的订阅」管理视图。

### 4.3 直播间进阶功能
- [ ] 在 `BiliAPI/LiveService.swift` 扩展：直播间表情包列表拉取与表情弹幕发送、直播间云端弹幕屏蔽词/屏蔽用户列表读写、弹幕气泡/颜色样式读取与切换。
- [ ] 在 `App/LiveViews.swift` 补齐直播间表情包选择器、直播弹幕屏蔽管理弹窗与弹幕气泡样式选择器。

### 4.4 私信与联系人进阶功能
- [ ] 在 `BiliAPI/MessageService.swift` 扩展：
  - 联系人/好友列表拉取（供私信发起新会话、视频/动态分享转发给站内好友）。
  - 二级私信折叠列表（未关注人消息、应援团消息等）。
  - 私信图片上传与发送。
  - 私信屏蔽名单管理（拉黑/解除）、私信接收设置与陌生人链接防骚扰设置。
- [ ] 在 `App/MessagesView.swift` 与 `AccountToolsViews.swift` 补齐联系人选择器、二级私信分组、私信发图以及私信隐私/屏蔽设置弹窗。

---

## Batch 5（M16）：macOS 系统级工具、深度链接、内置浏览器与定制设置

### 5.1 睡眠定时关闭（Shutdown Timer）
- [ ] 在 `App/` 新增 `ShutdownTimerService`（`@MainActor` 可观察对象），支持：预设/自定义倒计时（15/30/60 分钟等）或「播完当前视频后停止」、菜单栏与播放器 HUD 剩余时间显示、到期动作可选「暂停播放」或「退出 BiliMac」。

### 5.2 通用深度链接与自定义 URL Scheme 路由
- [ ] 在 `App/` 新增 `BiliURLRouter.swift`，统一解析 `bilibili://`、`https://www.bilibili.com/...`、`https://b23.tv/...`（含短链 302 还原）以及纯 ID 输入（`BV`、`av`、`ep`、`ss`、`cv`、`au`、`space/UID`、`live/roomId`、`opus/dynId`），映射到原生窗口/页面跳转。
- [ ] 在 `BiliMacApp.swift` 接入 `.onOpenURL` 处理系统唤醒链接，并在顶部搜索栏或快捷键命令中支持「打开链接 / 识别剪贴板 B 站链接」。

### 5.3 通用内置浏览器（`WKWebView`）与 LaTeX 数学公式渲染
- [ ] 在 `App/` 新增通用 `BiliWebViewSheet`（封装 `NSViewRepresentable` + `WKWebView`，自动注入当前账号 Cookie，支持前进/后退/刷新/在默认浏览器打开/拦截站内链接回落原生页面），供活动页、投票、赛事、H5 链接使用。
- [ ] 在 `Packages/BiliDesign/` 新增 `LatexToUnicodeConverter.swift`（将 `$...$` / `$$...$$` 常见 LaTeX 符号、上下标、希腊字母、分式与根号转换为高质量 Unicode 排版），接入评论区与专栏正文渲染。

### 5.4 外观定制、应用内日志与关于 / 更新检查
- [ ] **外观与导航定制**：在 `AppSettings.swift`、`SettingsView.swift` 与 `BiliDesign` 新增主题强调色选择（系统默认 / B站粉 / 蓝 / 绿 / 紫 / 橙）、全局正文字号缩放滑块、以及侧边栏模块显隐与顺序自定义。
- [ ] **应用内日志查看器**：新增轻量环形内存/文件日志收集器（严格脱敏，禁止记录 Cookie/Token），并在 `SettingsView` 提供日志列表查看、筛选、复制与导出。
- [ ] **关于与检查更新**：新增原生「关于 BiliMac」面板（版本/构建号、开源致谢、GitHub Release 检查更新提示）。

---

## 验收标准（全批次通用）

1. 每完成一个批次均运行 `./Scripts/verify.sh`，退出码必须为 `0`，4 道门禁（`swift test`、`swift build`、`ARCHITECTURE.md` 同步、代码洁净度）全部输出 `PASS`，零新增 Swift 6 并发警告。
2. 所有已有测试（含 M1 黄金向量）100% 原样通过，且每个批次新增的 `BiliAPI` / `BiliMedia` / `BiliDesign` 核心解析与状态逻辑均附带离线单元测试。
3. 同步更新 `ARCHITECTURE.md` 中的目录树与模块说明，并将各批次改动清单、门禁完整输出及需 Gemini 协助核对的接口疑问写入 `docs/handoff/EXECUTION_REPORT.md`。
4. 所有改动保留在本地 working tree，未执行任何 `git commit` 或 `git push`。
