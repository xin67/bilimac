<div align="center">

<img src="Resources/Icons/AppIcon-Light.png" width="128" height="128" alt="BiliMac App Icon" />

# BiliMac

**原生 macOS Swift 6 / SwiftUI 第三方 Bilibili 桌面客户端**

<p>
  <img src="https://img.shields.io/badge/macOS-14.0%2B-000000?logo=apple&logoColor=white" alt="macOS 14.0+" />
  <img src="https://img.shields.io/badge/Swift-6.0-F05138?logo=swift&logoColor=white" alt="Swift 6.0" />
  <img src="https://img.shields.io/badge/SPM%20Dependencies-0-34C759" alt="Zero SPM Dependencies" />
  <img src="https://img.shields.io/badge/UI-Apple%20Liquid%20Glass-0A84FF" alt="Apple Liquid Glass" />
</p>

</div>

---

## 界面预览

### 首页推荐流（Liquid Glass 侧边栏与自适应网格）
![首页推荐流](docs/screenshots/home-feed.png)

### 视频播放与实时弹幕人像避让（原生 `.inspector` 评论侧栏）
![视频播放与弹幕人像避让](docs/screenshots/video-player.png)

### 原生 macOS 偏好设置窗口（`⌘,`）
![原生 macOS 偏好设置](docs/screenshots/settings.png)

---

## 核心特性

### 原生 macOS 体验与 Liquid Glass 视觉
- **纯原生 Apple Liquid Glass 光学体系**：面向 macOS 26+ 构建，直接使用原生玻璃材质（`GlassEffectContainer`、Clear Glass 播放器 HUD、`.backgroundExtensionEffect()`、`.safeAreaBar`、`.scrollEdgeEffectStyle` 与同心圆角），彻底移除旧系统降级 UI 代码，内置浅色/深色自适应应用图标（`Assets.car`）。
- **桌面级交互与布局**：支持多窗口独立播放、可自由拖拽宽度的原生 `.inspector` 评论/推荐侧栏、原生系统设置窗口（`⌘,`）、菜单栏常驻、焦点安全全局播放快捷键与系统媒体键（`MPNowPlayingInfoCenter`）。
- **原生字体排印**：基于 `BiliTypography` 语义字阶（SF Pro / PingFang SC、SF Pro Rounded 徽章与计时器、New York 衬线专栏阅读、SF Mono 技术编码）。

### 双内核播放与智能弹幕
- **双播放引擎无缝切换**：
  - **AVPlayer（主力）**：内置 `127.0.0.1` 本地 HLS v7 `DashBridge` 代理（ISO BMFF `sidx` 解析 + Range 206 分片），实现低功耗硬件解码与画中画。
  - **libmpv（可选）**：运行时通过 `dlopen`/`dlsym` 动态探测本机 `libmpv`（零编译期硬链接），支持 `CAMetalLayer` 渲染与高级音视频参数。
- **双引擎弹幕人像避让**：
  - 优先解析 B 站官方 `.webmask` 二进制 SVG 蒙版；
  - 当视频未下发蒙版时，自动启用 Apple **Vision**（`VNGeneratePersonSegmentationRequest`）+ **CoreImage** GPU 管线实时抠图，全站视频均支持弹幕防挡人像。
- **全功能播放器工具**：gRPC 6 分钟分片弹幕、防碰撞轨道调度、云端屏蔽同步、SponsorBlock 空降助手（自动跳过/撤销/提交投票）、CC/AI 字幕与外挂双语字幕（SRT/VTT/ASS）、章节看点、AI 视频总结、缩略图雪碧图预览、记忆播放、GIF 导出、纯音频模式、全局播放队列与 AirPlay / DLNA 投屏。

### 完整内容生态与效率工具
- **全站内容浏览**：首页推荐、综合热门与分区排行榜、多类型搜索（视频/番剧/专栏/UP 主）、PGC 番剧影视索引与追番、原生 HLS + WebSocket 实时弹幕/SC 直播间、专栏阅读与音频专区。
- **社区与互动**：关注动态时间线与富媒体发布（多图/投票/预约）、树形楼中楼评论区（表情包/带图发评/LaTeX 公式渲染/一键翻译/反诈检测）、UP 主空间、消息中心与私信会话。
- **账号与实用工具**：扫码/短信/密码登录与多账号角色管理、Keychain 凭证隔离、观看历史/稍后再看/多收藏夹整理、离线缓存与本地播放、WebDAV 配置云同步、多 CDN 测速、定时关闭与 `bilibili://` 深度链接路由。

---

## 架构概览

项目采用严格单向依赖的本地多模块 Swift Package 架构（`BiliMacApp → BiliMedia / BiliDesign / (BiliAPI → BiliWire)`），零外部 SPM 依赖：

| 模块 | 职责 | 依赖约束 |
| :--- | :--- | :--- |
| **`BiliMacApp`** (`App/`) | SwiftUI 桌面外壳、多窗口路由、播放器与社区页面、快捷键与设置 | 依赖下方全部 4 个本地包 |
| **`BiliMedia`** (`Packages/BiliMedia`) | `AVPlayer` / `libmpv` 双内核、`DashBridge`、弹幕调度与双引擎人像避让、`NowPlaying` | 仅系统框架，**不依赖 `BiliAPI`** |
| **`BiliAPI`** (`Packages/BiliAPI`) | WBI / AppSign 双签名、HTTP/2 gRPC、多账号分流、风控激活与全站业务服务 | 仅依赖 `BiliWire`，**零 UI 依赖** |
| **`BiliDesign`** (`Packages/BiliDesign`) | Liquid Glass 原语、`BiliTypography` 语义排版、双层光学表面、Toast 与公式转换 | 仅系统 UI 框架 |
| **`BiliWire`** (`Packages/BiliWire`) | 轻量 Protobuf Wire 编解码、gRPC 5 字节帧（含系统 `zlib` GZip）与元数据头 | **零 UI / 零第三方依赖** |

详细模块清单与技术决策请参阅 [ARCHITECTURE.md](ARCHITECTURE.md)。

---

## 环境要求

- **操作系统**：**macOS 26.0 及以上**（`main` 分支仅面向 macOS 26+ 构建；如需 macOS 14+ 兼容版本，请检出 `legacy/macos14` 分支或 `macos14-final` 标签）
- **工具链**：Swift 6.2+（Xcode 或 Xcode Command Line Tools）
- **可选依赖**：如需启用 `libmpv` 播放内核，可通过 Homebrew 安装：
  ```bash
  brew install mpv
  ```

---

## 本地构建与运行

### 1. 克隆仓库
```bash
git clone https://github.com/xin67/bilimac.git
cd bilimac
```

### 2. 直接编译运行（Debug）
```bash
swift run BiliMacApp
```

### 3. 运行 4 道本地验证门禁
执行全部包单元测试、完整构建、架构文档同步及代码洁净度检查：
```bash
./Scripts/verify.sh
```

### 4. 打包独立 `.app` 应用（Release，体积优化 ~18 MB）
```bash
./Scripts/package_app.sh
```
脚本会自动生成浅色/深色图标、编译/复用 `Assets.car`、以默认 `-O` 编译并配合 `-Xlinker -dead_strip` + `strip -x` 精简二进制，最后完成 Ad-hoc 签名与严格校验。打包完成后会在 `dist/BiliMac.app` 生成独立 macOS 26+ 应用（运行 `./Scripts/package_app.sh --install` 可直接安装到 `/Applications/BiliMac.app`）。

---

## 免责声明

本项目为基于公开协议研究的第三方开源 macOS 客户端，仅用于个人学习与技术交流。所有视频、弹幕、评论及相关服务均归属 Bilibili 官方所有，请遵守相关平台服务协议与法律法规。
