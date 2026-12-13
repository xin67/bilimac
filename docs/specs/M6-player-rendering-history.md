# M6 规格书：播放器真渲染、记忆播放与液态玻璃基础层

## 1. 目标范围

1. **BiliDesign 液态玻璃原语（macOS 14–27 兼容）**
   - `BiliRadius.swift`：统一连续圆角阶梯（`badge`、`thumb`、`card`、`panel`、`sheet`）。
   - `BiliGlass.swift`：封装 `BiliGlassVariant`（`.regular` / `.clear`）、`.biliGlass(...)`、`.biliGlassButton(prominent:)`、`BiliGlassGroup`（`GlassEffectContainer`）与 `.biliActiveWindowOpacity()`（响应 `appearsActive`），内置 `accessibilityReduceTransparency` 兜底。
   - `BiliToast.swift`：全局顶部悬浮液态玻璃胶囊提示 `BiliToastCenter` 与 `.biliToastHost`。
2. **BiliMedia 真实渲染与音画偏好**
   - `MPVVideoPlayerView.swift`：基于 `NSViewRepresentable` + `CAMetalLayer` 的 `MPVMetalHostNSView`，绑定 `libmpv` `wid` 渲染宿主并响应 Retina 缩放。
   - `MPVPlaybackEngine.swift` / `MPVLibraryLoader.swift`：新增 `mpv_set_option` 符号解析、渲染宿主挂载/卸载与外挂字幕 `sub-add`。
   - `PlaybackEngine.swift`：新增 `VideoCodecPreference`、`AudioQualityPreference` 与 `MediaPlaybackSource.subtitleURLs`。
3. **BiliAPI 记忆播放、心跳上报与完整视频互动**
   - `VideoService.swift`：新增 `fetchPlaybackProgress`（`/x/player/wbi/v2`）、`reportHeartbeat`（`/x/click-interface/web/heartbeat`，未登录严格抛出 `unauthenticated`）、`addCoin`（`/x/web-interface/coin/add`）与 `fetchVideoshot`（`/x/player/videoshot`）。
   - `LibraryService.swift`：新增 `fetchFavFoldersForResource`（`/x/v3/fav/folder/created/list-all`）与 `updateResourceFavFolders`（`/x/v3/fav/resource/deal`）。
4. **BiliMacApp 播放页与卡片升级**
   - `VideoDetailView.swift`：替换 `libmpv` 占位块为 `MPVVideoPlayerView` + Clear Glass 浮层控制条；接入自动续播胶囊、每 15 秒及暂停/关闭心跳上报、编码/音质选择器、流规格徽章、独立投币弹窗与目标收藏夹选择弹窗（`VideoInteractionSheets.swift`）。
   - `VideoCardView.swift` / `BiliMacApp.swift` / `SettingsView.swift`：内容卡片保持无玻璃语义底色与底部渐变数据栏；侧边栏账号卡接入液态玻璃与失焦淡化；设置页补充编码、音质与记忆播放选项。

## 2. 验证门禁

- 运行 `./Scripts/verify.sh`，确保 `BiliWire` / `BiliAPI` / `BiliMedia` 单元测试、`swift build`、`ARCHITECTURE.md` 同步检查及代码洁净度 4 道门禁全部通过。
