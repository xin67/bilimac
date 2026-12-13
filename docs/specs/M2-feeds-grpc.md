# M2：gRPC 帧通道与核心只读信息流规格书

> **适用模块**：`Packages/BiliWire`、`Packages/BiliAPI`、`App/`  
> **严格约束**：`BiliWire` 与 `BiliAPI` 严禁 `import SwiftUI` / `AppKit`；离线零第三方网络依赖（使用系统 `zlib` / `Compression` 与原生 Swift 实现 Protobuf Wire 编解码，避免 `swift build` 强依赖外网拉包）；所有模型严格遵守 Swift 6 `Sendable`。

---

## 1. `BiliWire`：gRPC 5 字节帧与轻量 Protobuf Wire 编解码

### 1.1 `GrpcFrameCodec.swift`
完全对齐 B 站 gRPC-over-HTTP/2 帧协议：
- **编码 `encode(_ payload: Data, compressThreshold: Int = 64) throws -> Data`**：
  - 当 `payload.count > compressThreshold` 时，对 `payload` 做标准 GZip（`zlib` windowBits `15 + 16`）压缩，压缩标记字节 `flag = 1`；否则 `flag = 0`。
  - 输出：`[flag (1 byte)] + [bigEndian UInt32 length (4 bytes)] + body`。
- **解码 `decode(_ frame: Data) throws -> Data`**：
  - 校验 `frame.count >= 5`，读取 `flag = frame[0]` 与 4 字节大端 `length`，校验 `frame.count >= 5 + length`。
  - 若 `flag == 1`，执行 GZip 解压后返回；若 `flag == 0`，直接切片返回；否则抛出 `BiliWireError.invalidCompressionFlag(flag)`。

### 1.2 `ProtoWire.swift`
提供轻量、无外部依赖的标准 Protobuf Wire Format 编解码工具：
- `ProtoWriter`：支持写入 `varint(field:Int, value:UInt64)`、`int64(field:Int, value:Int64)`、`string(field:Int, value:String)`、`bytes(field:Int, value:Data)`、`message(field:Int, body:(inout ProtoWriter) -> Void)`。
- `ProtoReader`：支持按 tag 遍历读取 varint、length-delimited、fixed32/64 字段，忽略未知字段。
- `BiliGrpcStatus`：使用 `ProtoReader` 解码 `Grpc-Status-Details-Bin`（Base64 自动补齐 `=` 填充后解码 `code: Int32`、`message: String` 与嵌套 `details`）。

### 1.3 `BiliGrpcMetadata.swift`
使用 `ProtoWriter` 生成 B 站 gRPC 必需的 Base64 二进制头：
- `NetworkHeader`（`type = 2` WIFI）→ `x-bili-network-bin`
- `LocaleHeader`（`zh-Hans-CN`, `Asia/Shanghai`）→ `x-bili-locale-bin`
- `FawkesReqHeader`（`appkey = "android_hd"`, `env = "prod"`, `sessionId`）→ `x-bili-fawkes-req-bin`
- `DeviceHeader`（`appId = 5`, `build = 2001100`, `buvid`, `mobiApp = "android_hd"`, `platform = "android"`, `versionName = "2.0.1"`）→ `x-bili-device-bin`
- `MetadataHeader`（`accessKey`, `mobiApp = "android_hd"`, `device = "android"`, `build = 2001100`, `channel = "master"`, `buvid`, `platform = "android"`）→ `x-bili-metadata-bin`

---

## 2. `BiliAPI`：gRPC 客户端与核心只读业务服务

### 2.1 `GrpcClient.swift`
- 依托 `BiliClient` 的 `URLSession` 与 `AccountRouter`：
  - 固定请求路径前缀 `https://app.bilibili.com`，`Content-Type: application/grpc`，方法 `POST`。
  - 自动附加 `BiliGrpcMetadata` 生成的全套 `x-bili-*-bin` 头、`grpc-encoding: gzip`、`gzip-accept-encoding: gzip,identity`、`user-agent`、`buvid`；若账号含 `accessKey`，附加 `authorization: identify_v1 <accessKey>`。
  - 检查响应头 `Grpc-Status`（大小写不敏感）：为 `"0"` 时用 `GrpcFrameCodec.decode` 解包返回；非 `"0"` 时解析 `Grpc-Status-Details-Bin` 抛出 `BiliAPIError.apiError(code:message:)`。

### 2.2 `FeedService.swift`（推荐流 & 热门流）
1. **首页推荐流 `fetchRecommended(ps: Int = 12, freshIdx: Int = 1, desktop: Bool = true) async throws -> [VideoCardItem]`**
   - `GET https://api.bilibili.com/x/web-interface/wbi/index/top/feed/rcmd`（`role: .recommend`, `signing: .wbi`）
   - `desktop == true` 参数：`plat=1`, `feed_version=V1`, `ps`, `fresh_idx`, `fresh_type=(freshIdx == 0 ? 0 : 4)`, `x_num=3`, `y_num=4`, `pc_wx_install=0`, `pc_wx_gm_install=0`。
   - 过滤掉 `goto != "av"` 的广告/非稿件卡片，统一映射为 `VideoCardItem`。
2. **全站热门 `fetchPopular(page: Int = 1, pageSize: Int = 20) async throws -> [VideoCardItem]`**
   - `GET https://api.bilibili.com/x/web-interface/popular`（`role: .recommend`, `signing: .none`, `pn`, `ps`）。

### 2.3 `SearchService.swift`（搜索与联想）
1. **视频分类搜索 `searchVideos(keyword: String, page: Int = 1, order: SearchOrder = .totalrank, duration: Int = 0) async throws -> SearchVideoPage`**
   - `GET https://api.bilibili.com/x/web-interface/wbi/search/type`（`role: .recommend`, `signing: .wbi`）
   - 参数：`search_type=video`, `keyword`, `page`, `page_size=20`, `order`, `duration`, `platform=pc`, `web_location=1430654`。
   - 额外头：`Origin: https://search.bilibili.com`、`Referer: https://search.bilibili.com/video?keyword=...`。
   - 若响应 `data.v_voucher` 非空，抛出 `BiliAPIError.apiError(code: -352, message: "触发风控验证")`。
   - 返回结果标题自动清洗 HTML 高亮标签（`<em class="keyword">` / `</em>`）。
2. **搜索联想 `fetchSuggest(term: String) async throws -> [String]`**
   - `GET https://api.bilibili.com/x/web-interface/suggest`（`signing: .wbi`, `term`, `highlight=0`）。

### 2.4 `VideoService.swift`（视频详情、相关推荐与 PlayURL 预备）
1. **视频详情 `fetchDetail(bvid: String) async throws -> VideoDetail`**
   - `GET https://api.bilibili.com/x/web-interface/wbi/view`（`role: .heartbeat`, `signing: .wbi`, `bvid`）。
   - 解析：`bvid`, `aid`, `cid`, `title`, `desc`, `pic`, `duration`, `pubdate`, `owner(mid, name, face)`, `stat(view, danmaku, reply, favorite, coin, share, like)`, `pages([VideoPage(cid, page, part, duration)])`。
2. **相关推荐 `fetchRelated(bvid: String) async throws -> [VideoCardItem]`**
   - `GET https://api.bilibili.com/x/web-interface/archive/related`（`bvid`）。
3. **DASH 播放流解析 `fetchPlayURL(bvid: String, cid: Int64, qn: Int = 80, tryLook: Bool = true) async throws -> PlayStreamInfo`**
   - `GET https://api.bilibili.com/x/player/wbi/playurl`（`role: .video`, `signing: .wbi`）
   - 参数：`bvid`, `cid`, `qn`, `fnval=4048`, `fourk=1`, `fnver=0`, `gaia_source=pre-load`, `isGaiaAvoided=true`, `web_location=1315873`（未登录且 `tryLook == true` 时附加 `try_look=1`）。
   - 解码：`quality`, `acceptQuality`, `acceptDescription`, `dash.video([DashMediaStream])`, `dash.audio([DashMediaStream])`（含 `id`, `baseURL`, `backupURL`, `bandwidth`, `mimeType`, `codecs`, `width`, `height`）。

### 2.5 `ReplyService.swift`（评论主列表，为 M4/M5 预置）
- `fetchReplies(oid: Int64, type: Int = 1, page: Int = 1, sort: Int = 2) async throws -> [ReplyComment]`
  - 使用 Web 接口 `GET https://api.bilibili.com/x/v2/reply`（`oid`, `type`, `pn`, `ps=20`, `sort`）作为 M2 默认稳定实现，同时在 `ReplyService` 中预留 `fetchMainListGrpc(oid:type:nextOffset:)` 对接 `GrpcClient`（路径 `/bilibili.main.community.reply.v1.Reply/MainList`）。

---

## 3. 桌面端最小信息流 UI（`App/`）

- 将侧边栏的 **推荐**、**热门**、**搜索** 接入真实 `FeedService` 与 `SearchService`：
  - 使用 `LazyVGrid`（自适应列宽 `GridItem(.adaptive(minimum: 240, maximum: 320))`）展示视频卡片（异步加载封面、标题、UP 主名、播放量与时长格式化）。
  - 点击任意卡片导航进入 `VideoDetailPlaceholderView`，调用 `VideoService.fetchDetail` 展示完整标题、UP 主信息、统计数据、分 P 列表与简介，并预留“播放区占位（M3 接入）”。
  - 全程使用 macOS 默认系统字体，支持下拉/按钮刷新与加载态/错误态提示。

---

## 4. 单元测试要求

1. **`BiliWireTests`**：
   - `GrpcFrameCodec` 短包（不压缩 `flag == 0`）与长包（超过 64 字节触发 GZip `flag == 1`）往返编解码一致性测试。
   - `ProtoWriter` / `ProtoReader` 往返测试与 `BiliGrpcMetadata` 生成非空有效 Base64 头测试。
   - `BiliGrpcStatus` 解码 Base64 错误详情测试。
2. **`BiliAPITests`**：
   - `GrpcClient` 通过 `MockURLProtocol` 验证请求头（`Content-Type: application/grpc`、`authorization`、`x-bili-metadata-bin`）与 `Grpc-Status` 成功/失败分支。
   - `FeedService`、`SearchService`（含 `<em>` 标签清洗与 `v_voucher` 风控拦截）、`VideoService`（含 DASH `PlayStreamInfo` 解码）的完整 Mock JSON 单元测试。
