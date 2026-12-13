# M1：核心网络、签名鉴权与扫码登录规格书

> **适用模块**：`Packages/BiliAPI`（以及 `App/` 中的最小登录弹窗联调入口）  
> **严格约束**：`BiliAPI` 严禁 `import SwiftUI` 或 `import AppKit`；所有凭证仅存 macOS Keychain；全类型遵守 Swift 6 `Sendable` / `actor` 隔离。

---

## 1. 域名与常量配置（`BiliConstants.swift`）

```swift
public enum BiliHost {
    public static let web = "https://www.bilibili.com"
    public static let api = "https://api.bilibili.com"
    public static let app = "https://app.bilibili.com"
    public static let passport = "https://passport.bilibili.com"
    public static let live = "https://api.live.bilibili.com"
    public static let vc = "https://api.vc.bilibili.com"
}

public enum BiliAppCreds {
    // Android HD 端公开 AppKey / AppSec
    public static let appKey = "dfca71928277209b"
    public static let appSec = "b5475a8825547a4fc26c7d518eaaa02e"
    public static let userAgentHD = "Mozilla/5.0 BiliDroid/2.0.1 (bbcallen@gmail.com) os/android model/android_hd mobi_app/android_hd build/2001100 channel/master innerVer/2001100 osVer/15 network/2"
    public static let traceID = "11111111111111111111111111111111:1111111111111111:0:0"
}
```

---

## 2. 双签名算法规范（`CryptoKit` MD5）

### 2.1 WBI 签名（`WbiSigner.swift`）
1. **重排表（32 位固定索引）**：
   `[46, 47, 18, 2, 53, 8, 23, 32, 15, 50, 10, 31, 58, 3, 45, 35, 27, 43, 5, 49, 33, 9, 42, 19, 29, 28, 14, 39, 12, 38, 41, 13]`
2. **提取 `mixinKey`**：
   - 调用 `/x/web-interface/nav` 获取 `data.wbi_img.img_url` 与 `sub_url`。
   - 各自取文件名（不含扩展名，如 `7cd084941338484aae1ad9425b84077c`），拼接为 `orig = imgKey + subKey`（64 字符）。
   - 按重排表取字符拼成 32 位 `mixinKey`，**按自然日缓存**（同一天内复用，跨天或鉴权失效时刷新）。
3. **计算 `w_rid`**：
   - 注入 `wts = Int(timestamp)`。
   - 按参数 `key` 字典序升序排序。
   - 对每个 `value` 过滤特殊字符 `[!'()*]`。
   - 对 `key` 和过滤后的 `value` 做 RFC 3986 URL 编码（保留字母数字与 `-._~`，其余 `%XX` 大写十六进制），拼接为 `key1=val1&key2=val2...`。
   - `w_rid = md5(queryString + mixinKey)`（32 位小写十六进制）。

### 2.2 AppSign 签名（`AppSigner.swift`）
1. 注入 `appkey`（默认 `BiliAppCreds.appKey`）与 `ts`（秒级时间戳字符串）。
2. 按 `key` 字典序升序排序参数（数组值按同名参数重复展开）。
3. 按与 WBI 相同的 URL 编码规则拼接 `queryString`（**不**过滤 `[!'()*]`）。
4. `sign = md5(queryString + appSec)`（32 位小写十六进制）。

---

## 3. 账号模型、Keychain 存储与接口分流

### 3.1 `AccountRole` 与 `BiliSession`
- **角色枚举 `AccountRole: String, Sendable, Codable`**：`main`（主账号）、`recommend`（推荐流）、`heartbeat`（进度/历史）、`video`（取流）、`anonymous`（匿名/未登录）。
- **凭证模型 `BiliCredentials: Sendable, Codable, Equatable`**：
  - `mid: Int64`
  - `accessKey: String?`
  - `refreshToken: String?`
  - `cookies: [String: String]`（至少包含 `SESSDATA`、`bili_jct`、`DedeUserID`、`buvid3`、`buvid4`）
  - `csrf: String`（计算属性：取 `cookies["bili_jct"] ?? ""`）
- **Keychain 存储（`KeychainCredentialStore`）**：
  - 使用 `Security` 框架（`SecItemAdd` / `SecItemCopyMatching` / `SecItemUpdate` / `SecItemDelete`），Service 名为 `com.bilimac.credentials`。
  - 单元测试可通过依赖注入内存版 `InMemoryCredentialStore`（遵循 `CredentialStoreProtocol: Sendable`），避免测试污染真实 Keychain。

### 3.2 `AccountRouter` 接口分流规则
- **登录类接口**（`auth_code`、`qrcode/poll`、`login/exit/v2` 等）：不注入主账号 Cookie（`anonymous` / 显式指定账号）。
- **App 域接口**（`https://app.bilibili.com/...`）：不拼接 Cookie，自动附加 `access_key`（如有）并执行 `AppSign`。
- **Web / API / Live / Passport 接口**：自动注入对应账号的 `Cookie` 请求头与 `Referer: https://www.bilibili.com`，并捕获响应中的 `Set-Cookie` 更新内存与 Keychain。
- **匿名指纹与风控激活**：
  - 匿名启动时请求 `/x/frontend/finger/spi` 获取 `buvid3`、`buvid4`。
  - 登录后每个账号会话仅执行一次 `buvidActive`（`POST /x/internal/gaia-gateway/ExClimbWuzhi`），避免重复上报。

---

## 4. `BiliClient` 网络内核与扫码登录端点

### 4.1 `BiliClient`（`actor`）
- 底层使用 `URLSession(configuration: .ephemeral)`（由 `AccountRouter` 显式接管 Cookie，不依赖系统全局 `HTTPCookieStorage`）。
- 统一响应信封解码 `BiliEnvelope<T: Decodable & Sendable>`：`code: Int`、`message: String`、`data: T?`。当 `code != 0` 时抛出 `BiliAPIError.apiError(code: code, message: message)`。

### 4.2 登录与用户信息服务（`AuthService`）
1. **获取 TV/HD 登录二维码**：
   - `POST https://passport.bilibili.com/x/passport-tv-login/qrcode/auth_code`
   - Query 参数：`local_id="0"`, `platform="android"`, `mobi_app="android_hd"` + `AppSign`
   - 返回：`QRAuthCode(authCode: String, url: String)`
2. **轮询扫码状态**：
   - `POST https://passport.bilibili.com/x/passport-tv-login/qrcode/poll`
   - Query 参数：`auth_code`, `local_id="0"` + `AppSign`
   - 状态码处理：`0` 成功（解析 `access_token`、`refresh_token`、`token_info`、`cookie_info.cookies` 写入 Keychain）；`86039` 未扫码；`86090` 已扫码未确认；`86038` 二维码过期。
3. **获取当前导航用户信息**：
   - `GET https://api.bilibili.com/x/web-interface/nav`
   - 返回用户昵称、头像、MID、VIP 状态及 `wbi_img`（同步刷新 `WbiSigner` 缓存）。
4. **退出登录**：
   - `POST https://passport.bilibili.com/login/exit/v2`，Form 参数 `biliCSRF=<csrf>`，成功后清除对应 Keychain 凭证。

---

## 5. 黄金测试向量与单元测试要求

- 黄金测试向量位于：`Packages/BiliAPI/Tests/BiliAPITests/Fixtures/sign_golden_vectors.json`。
- `BiliAPITests` 必须覆盖：
  1. `WbiSigner` 混洗 `mixinKey` 与 `w_rid` 计算（严格匹配黄金向量，含 `[!'()*]` 过滤）。
  2. `AppSigner` 排序与 `sign` 计算（严格匹配黄金向量）。
  3. `InMemoryCredentialStore` 读写与 `AccountRouter` 分流（App 接口带 `appkey/sign` 且无 Cookie；Web 接口带 `Cookie`）。
  4. `MockURLProtocol` 模拟扫码轮询 `86039 -> 86090 -> 0` 状态机流转及 `BiliEnvelope` 错误码解码。
