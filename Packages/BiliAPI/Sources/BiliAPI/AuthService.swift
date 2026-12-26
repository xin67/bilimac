import Foundation

public struct QRAuthCode: Codable, Sendable, Equatable {
    public let authCode: String
    public let url: String

    private enum CodingKeys: String, CodingKey {
        case authCode = "auth_code"
        case url
    }

    public init(authCode: String, url: String) {
        self.authCode = authCode
        self.url = url
    }
}

public enum QRPollStatus: Sendable, Equatable {
    case waiting
    case scanned
    case expired
    case confirmed(BiliCredentials)
}

public struct WbiImageKeys: Codable, Sendable, Equatable {
    public let imgURL: String
    public let subURL: String

    private enum CodingKeys: String, CodingKey {
        case imgURL = "img_url"
        case subURL = "sub_url"
    }

    public init(imgURL: String, subURL: String) {
        self.imgURL = imgURL
        self.subURL = subURL
    }
}

public struct NavUserInfo: Sendable, Equatable {
    public let isLogin: Bool
    public let mid: Int64
    public let uname: String
    public let face: String
    public let vipStatus: Int
    public let level: Int
    public let money: Double
    public let wbiImg: WbiImageKeys?

    public init(
        isLogin: Bool,
        mid: Int64,
        uname: String,
        face: String,
        vipStatus: Int,
        level: Int = 0,
        money: Double = 0,
        wbiImg: WbiImageKeys?
    ) {
        self.isLogin = isLogin
        self.mid = mid
        self.uname = uname
        self.face = BiliURLNormalizer.normalizeImageURL(face)
        self.vipStatus = vipStatus
        self.level = level
        self.money = money
        self.wbiImg = wbiImg
    }
}

struct NavResponsePayload: Decodable, Sendable {
    struct LevelInfo: Decodable, Sendable {
        let currentLevel: Int?

        private enum CodingKeys: String, CodingKey {
            case currentLevel = "current_level"
        }
    }

    let isLogin: Bool?
    let mid: Int64?
    let uname: String?
    let face: String?
    let vipStatus: Int?
    let levelInfo: LevelInfo?
    let money: Double?
    let wbiImg: WbiImageKeys?

    private enum CodingKeys: String, CodingKey {
        case isLogin
        case mid
        case uname
        case face
        case vipStatus
        case levelInfo = "level_info"
        case money
        case wbiImg = "wbi_img"
    }
}

private struct QRPollPayload: Decodable, Sendable {
    struct TokenInfo: Decodable, Sendable {
        let mid: Int64?
        let accessToken: String?
        let refreshToken: String?

        private enum CodingKeys: String, CodingKey {
            case mid
            case accessToken = "access_token"
            case refreshToken = "refresh_token"
        }
    }

    struct CookieInfo: Decodable, Sendable {
        struct CookieEntry: Decodable, Sendable {
            let name: String
            let value: String
        }

        let cookies: [CookieEntry]?
    }

    let mid: Int64?
    let accessToken: String?
    let refreshToken: String?
    let tokenInfo: TokenInfo?
    let cookieInfo: CookieInfo?

    private enum CodingKeys: String, CodingKey {
        case mid
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case tokenInfo = "token_info"
        case cookieInfo = "cookie_info"
    }
}

public struct AuthService: Sendable {
    public let client: BiliClient

    public init(client: BiliClient) {
        self.client = client
    }

    public func getQRCode(timestamp: Int? = nil) async throws -> QRAuthCode {
        guard let url = URL(string: "\(BiliHost.passport)/x/passport-tv-login/qrcode/auth_code") else {
            throw BiliAPIError.invalidURL
        }

        let queryItems = [
            SignedQueryItem(name: "local_id", value: "0"),
            SignedQueryItem(name: "platform", value: "android"),
            SignedQueryItem(name: "mobi_app", value: "android_hd"),
        ]

        return try await client.request(
            url: url,
            method: .post,
            queryItems: queryItems,
            role: .anonymous,
            signing: .app(),
            timestamp: timestamp
        )
    }

    public func pollQRCode(
        authCode: String,
        role: AccountRole = .main,
        timestamp: Int? = nil
    ) async throws -> QRPollStatus {
        try await pollQRCode(authCode: authCode, targetRole: role, timestamp: timestamp)
    }

    /// 轮询扫码登录结果；当 `targetRole == nil` 时仅将新账号存入账号池，不覆盖任何现有角色绑定。
    public func pollQRCode(
        authCode: String,
        targetRole: AccountRole?,
        timestamp: Int? = nil
    ) async throws -> QRPollStatus {
        guard let url = URL(string: "\(BiliHost.passport)/x/passport-tv-login/qrcode/poll") else {
            throw BiliAPIError.invalidURL
        }

        let queryItems = [
            SignedQueryItem(name: "auth_code", value: authCode),
            SignedQueryItem(name: "local_id", value: "0"),
        ]

        let envelope: BiliEnvelope<QRPollPayload> = try await client.sendEnvelope(
            url: url,
            method: .post,
            queryItems: queryItems,
            role: .anonymous,
            signing: .app(),
            timestamp: timestamp
        )

        switch envelope.code {
        case 86039:
            return .waiting
        case 86090:
            return .scanned
        case 86038:
            return .expired
        case 0:
            guard let payload = envelope.data else {
                throw BiliAPIError.decodingFailed("Missing poll data on confirmed QR login")
            }

            var cookies: [String: String] = [:]
            if let anonCreds = try await client.router.credentials(for: .anonymous) {
                for key in ["buvid3", "buvid4"] {
                    if let value = anonCreds.cookies[key], !value.isEmpty {
                        cookies[key] = value
                    }
                }
            }
            if let entries = payload.cookieInfo?.cookies {
                for entry in entries where !entry.name.isEmpty {
                    cookies[entry.name] = entry.value
                }
            }

            let resolvedAccessToken = payload.tokenInfo?.accessToken ?? payload.accessToken
            let resolvedRefreshToken = payload.tokenInfo?.refreshToken ?? payload.refreshToken
            let resolvedMid = payload.tokenInfo?.mid
                ?? payload.mid
                ?? Int64(cookies["DedeUserID"] ?? "")
                ?? 0

            let credentials = BiliCredentials(
                mid: resolvedMid,
                accessKey: resolvedAccessToken,
                refreshToken: resolvedRefreshToken,
                cookies: cookies
            )

            if let targetRole {
                try await client.router.saveCredentials(credentials, for: targetRole)
            } else {
                try await client.router.saveAccountToPool(credentials)
            }
            return .confirmed(credentials)

        default:
            throw BiliAPIError.apiError(code: envelope.code, message: envelope.message)
        }
    }

    public func fetchNavUserInfo(role: AccountRole = .main) async throws -> NavUserInfo {
        guard let url = URL(string: "\(BiliHost.api)/x/web-interface/nav") else {
            throw BiliAPIError.invalidURL
        }

        let envelope: BiliEnvelope<NavResponsePayload> = try await client.sendEnvelope(
            url: url,
            method: .get,
            role: role,
            signing: .none
        )

        if let wbi = envelope.data?.wbiImg {
            await client.wbiSigner.updateKeys(imgURL: wbi.imgURL, subURL: wbi.subURL)
        }

        if envelope.code == 0, let data = envelope.data {
            return NavUserInfo(
                isLogin: data.isLogin ?? true,
                mid: data.mid ?? 0,
                uname: data.uname ?? "",
                face: data.face ?? "",
                vipStatus: data.vipStatus ?? 0,
                level: data.levelInfo?.currentLevel ?? 0,
                money: data.money ?? 0,
                wbiImg: data.wbiImg
            )
        }

        if envelope.code == -101, let data = envelope.data {
            return NavUserInfo(
                isLogin: false,
                mid: 0,
                uname: "",
                face: "",
                vipStatus: 0,
                wbiImg: data.wbiImg
            )
        }

        throw BiliAPIError.apiError(code: envelope.code, message: envelope.message)
    }

    public static func parseCookieString(_ raw: String) -> [String: String] {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.lowercased().hasPrefix("cookie:") {
            cleaned = String(cleaned.dropFirst(7)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        var result: [String: String] = [:]
        for pair in cleaned.components(separatedBy: ";") {
            let trimmed = pair.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, let eqIndex = trimmed.firstIndex(of: "=") else { continue }
            let key = String(trimmed[..<eqIndex]).trimmingCharacters(in: .whitespacesAndNewlines)
            var value = String(trimmed[trimmed.index(after: eqIndex)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if value.hasPrefix("\"") && value.hasSuffix("\"") && value.count >= 2 {
                value = String(value.dropFirst().dropLast())
            }
            if !key.isEmpty && !value.isEmpty {
                result[key] = value
            }
        }
        return result
    }

    public func loginWithCookies(
        _ cookies: [String: String],
        role: AccountRole = .main
    ) async throws -> NavUserInfo {
        guard let sessdata = cookies["SESSDATA"], !sessdata.isEmpty else {
            throw BiliAPIError.apiError(code: -101, message: "Cookie 缺少必要的 SESSDATA 字段")
        }

        var mergedCookies: [String: String] = [:]
        if let anonCreds = try? await client.router.credentials(for: .anonymous) {
            for key in ["buvid3", "buvid4"] {
                if let value = anonCreds.cookies[key], !value.isEmpty {
                    mergedCookies[key] = value
                }
            }
        }
        for (key, value) in cookies where !key.isEmpty && !value.isEmpty {
            mergedCookies[key] = value
        }

        let initialMid = Int64(mergedCookies["DedeUserID"] ?? "") ?? 0
        var credentials = BiliCredentials(
            mid: initialMid,
            accessKey: nil,
            refreshToken: nil,
            cookies: mergedCookies
        )
        try await client.router.saveCredentials(credentials, for: role)

        do {
            let navInfo = try await fetchNavUserInfo(role: role)
            guard navInfo.isLogin else {
                try? await client.router.deleteCredentials(for: role)
                throw BiliAPIError.apiError(code: -101, message: "Cookie 已失效或未登录，请检查后重试")
            }
            if navInfo.mid > 0 && credentials.mid != navInfo.mid {
                credentials.mid = navInfo.mid
                try await client.router.saveCredentials(credentials, for: role)
            }
            _ = try? await client.router.activateBuvidIfNeeded(for: role, using: client)
            return navInfo
        } catch {
            try? await client.router.deleteCredentials(for: role)
            throw error
        }
    }

    /// Checks whether the current Web Cookie needs refresh via `/passport-login/web/cookie/info`.
    public func checkCookieRefreshNeeded(role: AccountRole = .main) async throws -> Bool {
        guard let creds = try await client.router.credentials(for: role),
              creds.isLoggedIn,
              !creds.csrf.isEmpty else {
            return false
        }
        guard let url = URL(string: "\(BiliHost.passport)/x/passport-login/web/cookie/info") else {
            throw BiliAPIError.invalidURL
        }

        struct CookieInfoPayload: Decodable, Sendable {
            let refresh: Bool?
            let timestamp: Int64?
        }

        let payload: CookieInfoPayload = try await client.request(
            url: url,
            method: .get,
            queryItems: [SignedQueryItem(name: "csrf", value: creds.csrf)],
            role: role,
            signing: .none
        )
        return payload.refresh ?? false
    }

    public func logout(role: AccountRole = .main) async throws {
        guard let creds = try await client.router.credentials(for: role) else {
            return
        }

        if !creds.csrf.isEmpty {
            guard let url = URL(string: "\(BiliHost.passport)/login/exit/v2") else {
                throw BiliAPIError.invalidURL
            }
            let formBody = "biliCSRF=\(BiliCrypto.rfc3986Encode(creds.csrf))"
            let envelope: BiliEnvelope<EmptyResponseData> = try await client.sendEnvelope(
                url: url,
                method: .post,
                headers: ["Content-Type": "application/x-www-form-urlencoded"],
                body: Data(formBody.utf8),
                role: role,
                signing: .none
            )
            guard envelope.code == 0 else {
                throw BiliAPIError.apiError(code: envelope.code, message: envelope.message)
            }
        }

        try await client.router.deleteCredentials(for: role)
    }

    // MARK: - 多账号管理辅助（基于 AccountRole 分流）

    public func fetchSavedAccountSummaries() async -> [SavedAccountSummary] {
        var results: [SavedAccountSummary] = []
        for role in AccountRole.allCases where role != .anonymous {
            guard let creds = try? await client.router.credentials(for: role), creds.isLoggedIn else {
                continue
            }
            if let nav = try? await fetchNavUserInfo(role: role), nav.isLogin {
                results.append(
                    SavedAccountSummary(
                        role: role,
                        mid: nav.mid,
                        uname: nav.uname,
                        face: nav.face,
                        vipStatus: nav.vipStatus,
                        isLoggedIn: true
                    )
                )
            } else {
                results.append(
                    SavedAccountSummary(
                        role: role,
                        mid: creds.mid,
                        uname: "UID \(creds.mid)",
                        face: "",
                        vipStatus: 0,
                        isLoggedIn: true
                    )
                )
            }
        }
        return results
    }

    public func copyCredentials(from source: AccountRole, to target: AccountRole) async throws {
        guard let creds = try await client.router.credentials(for: source), creds.isLoggedIn else {
            throw BiliAPIError.unauthenticated
        }
        try await client.router.saveCredentials(creds, for: target)
    }

    public func clearRoleCredentials(_ role: AccountRole) async throws {
        try await client.router.deleteCredentials(for: role)
    }

    /// 使用指定凭证直接请求 `/x/web-interface/nav`，不干扰当前任何角色的绑定状态。
    public func fetchNavUserInfo(using credentials: BiliCredentials) async throws -> NavUserInfo {
        guard let url = URL(string: "\(BiliHost.api)/x/web-interface/nav") else {
            throw BiliAPIError.invalidURL
        }
        var mergedCookies: [String: String] = [:]
        if let anonCreds = try? await client.router.credentials(for: .anonymous) {
            for key in ["buvid3", "buvid4"] {
                if let value = anonCreds.cookies[key], !value.isEmpty {
                    mergedCookies[key] = value
                }
            }
        }
        for (key, value) in credentials.cookies where !key.isEmpty && !value.isEmpty {
            mergedCookies[key] = value
        }

        var request = URLRequest(url: url)
        request.httpMethod = HTTPMethod.get.rawValue
        request.setValue(BiliHost.web, forHTTPHeaderField: "Referer")
        request.setValue(BiliAppCreds.webUserAgent, forHTTPHeaderField: "User-Agent")
        let cookieHeader = mergedCookies.keys.sorted()
            .compactMap { key -> String? in
                guard let val = mergedCookies[key], !val.isEmpty else { return nil }
                return "\(key)=\(val)"
            }
            .joined(separator: "; ")
        if !cookieHeader.isEmpty {
            request.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
        }

        let (data, _) = try await client.performRawRequest(request)
        let envelope: BiliEnvelope<NavResponsePayload>
        do {
            envelope = try JSONDecoder().decode(BiliEnvelope<NavResponsePayload>.self, from: data)
        } catch {
            throw BiliAPIError.decodingFailed(error.localizedDescription)
        }

        if let wbi = envelope.data?.wbiImg {
            await client.wbiSigner.updateKeys(imgURL: wbi.imgURL, subURL: wbi.subURL)
        }

        if envelope.code == 0, let payload = envelope.data {
            return NavUserInfo(
                isLogin: payload.isLogin ?? true,
                mid: payload.mid ?? 0,
                uname: payload.uname ?? "",
                face: payload.face ?? "",
                vipStatus: payload.vipStatus ?? 0,
                level: payload.levelInfo?.currentLevel ?? 0,
                money: payload.money ?? 0,
                wbiImg: payload.wbiImg
            )
        }

        if envelope.code == -101, let payload = envelope.data {
            return NavUserInfo(
                isLogin: false,
                mid: 0,
                uname: "",
                face: "",
                vipStatus: 0,
                wbiImg: payload.wbiImg
            )
        }

        throw BiliAPIError.apiError(code: envelope.code, message: envelope.message)
    }

    /// 使用 Cookie 登录到指定角色或仅添加到账号池（先校验有效再保存，不覆盖既有角色）。
    public func loginWithCookiesToPool(
        _ cookies: [String: String],
        targetRole: AccountRole?
    ) async throws -> NavUserInfo {
        guard let sessdata = cookies["SESSDATA"], !sessdata.isEmpty else {
            throw BiliAPIError.apiError(code: -101, message: "Cookie 缺少必要的 SESSDATA 字段")
        }

        var mergedCookies: [String: String] = [:]
        if let anonCreds = try? await client.router.credentials(for: .anonymous) {
            for key in ["buvid3", "buvid4"] {
                if let value = anonCreds.cookies[key], !value.isEmpty {
                    mergedCookies[key] = value
                }
            }
        }
        for (key, value) in cookies where !key.isEmpty && !value.isEmpty {
            mergedCookies[key] = value
        }

        let initialMid = Int64(mergedCookies["DedeUserID"] ?? "") ?? 0
        var credentials = BiliCredentials(
            mid: initialMid,
            accessKey: nil,
            refreshToken: nil,
            cookies: mergedCookies
        )

        let navInfo = try await fetchNavUserInfo(using: credentials)
        guard navInfo.isLogin else {
            throw BiliAPIError.apiError(code: -101, message: "Cookie 已失效或未登录，请检查后重试")
        }
        if navInfo.mid > 0 {
            credentials.mid = navInfo.mid
        }

        if let targetRole {
            try await client.router.saveCredentials(credentials, for: targetRole)
            _ = try? await client.router.activateBuvidIfNeeded(for: targetRole, using: client)
        } else {
            try await client.router.saveAccountToPool(credentials)
        }
        return navInfo
    }

    /// 拉取多账号池与 4 个可配置角色的实时绑定快照。
    public func fetchMultiAccountSnapshot() async -> MultiAccountSnapshot {
        let poolCreds = (try? await client.router.accountPool()) ?? []
        let fetchedPool: [PooledAccountInfo] = await withTaskGroup(of: PooledAccountInfo.self) { group in
            for creds in poolCreds {
                group.addTask { [self] in
                    if let nav = try? await self.fetchNavUserInfo(using: creds), nav.isLogin {
                        return PooledAccountInfo(
                            mid: nav.mid > 0 ? nav.mid : creds.mid,
                            uname: nav.uname.isEmpty ? "UID \(creds.mid)" : nav.uname,
                            face: nav.face,
                            vipStatus: nav.vipStatus,
                            level: nav.level
                        )
                    }
                    return PooledAccountInfo(
                        mid: creds.mid,
                        uname: "UID \(creds.mid)",
                        face: "",
                        vipStatus: 0,
                        level: 0
                    )
                }
            }
            var list: [PooledAccountInfo] = []
            for await info in group {
                list.append(info)
            }
            return list.sorted { $0.mid < $1.mid }
        }

        let poolByMid = Dictionary(fetchedPool.map { ($0.mid, $0) }, uniquingKeysWith: { _, latest in latest })
        var bindings: [AccountRole: AccountRoleBinding] = [:]
        for role in [AccountRole.main, .recommend, .video, .heartbeat] {
            let direct = try? await client.router.credentials(for: role)
            if let direct {
                if direct.isAnonymousOverride {
                    bindings[role] = .anonymous
                } else if direct.isLoggedIn {
                    if let info = poolByMid[direct.mid] {
                        bindings[role] = .account(mid: info.mid, uname: info.uname, face: info.face, vipStatus: info.vipStatus)
                    } else {
                        bindings[role] = .account(mid: direct.mid, uname: "UID \(direct.mid)", face: "", vipStatus: 0)
                    }
                } else {
                    bindings[role] = .anonymous
                }
            } else {
                bindings[role] = (role == .main) ? .anonymous : .followMain
            }
        }

        return MultiAccountSnapshot(pool: fetchedPool, bindings: bindings)
    }

    public func assignAccount(mid: Int64, to role: AccountRole) async throws {
        try await client.router.assignAccount(mid: mid, to: role)
        _ = try? await client.router.activateBuvidIfNeeded(for: role, using: client)
    }

    public func assignAccountToAllRoles(mid: Int64) async throws {
        try await client.router.assignAccountToAllRoles(mid: mid)
        _ = try? await client.router.activateBuvidIfNeeded(for: .main, using: client)
    }

    public func setRoleAnonymous(_ role: AccountRole) async throws {
        try await client.router.setRoleAnonymous(role)
    }

    public func setRoleFollowMain(_ role: AccountRole) async throws {
        try await client.router.setRoleFollowMain(role)
    }

    public func removeAccountFromPool(mid: Int64) async throws {
        try await client.router.removeAccountFromPool(mid: mid)
    }

    // MARK: - App 端密码 / 短信 / 极验登录支持

    public struct WebPublicKey: Decodable, Sendable, Equatable {
        public let hash: String
        public let key: String
    }

    public struct PreCaptchaInfo: Decodable, Sendable, Equatable {
        public let recaptchaType: String?
        public let recaptchaToken: String?
        public let geeGt: String?
        public let geeChallenge: String?

        private enum CodingKeys: String, CodingKey {
            case recaptchaType = "recaptcha_type"
            case recaptchaToken = "recaptcha_token"
            case geeGt = "gee_gt"
            case geeChallenge = "gee_challenge"
        }
    }

    public func fetchWebPublicKey() async throws -> WebPublicKey {
        guard let url = URL(string: "\(BiliHost.passport)/x/passport-login/web/key") else {
            throw BiliAPIError.invalidURL
        }
        return try await client.request(
            url: url,
            method: .get,
            role: .anonymous,
            signing: .none
        )
    }

    public func fetchPreCaptcha() async throws -> PreCaptchaInfo {
        guard let url = URL(string: "\(BiliHost.passport)/x/safecenter/captcha/pre") else {
            throw BiliAPIError.invalidURL
        }
        return try await client.request(
            url: url,
            method: .post,
            role: .anonymous,
            signing: .none
        )
    }

    public func sendAppSmsCode(
        cid: String = "86",
        tel: String,
        geeChallenge: String? = nil,
        geeSeccode: String? = nil,
        geeValidate: String? = nil,
        recaptchaToken: String? = nil
    ) async throws -> (captchaKey: String?, recaptchaURL: String?) {
        guard let url = URL(string: "\(BiliHost.passport)/x/passport-login/sms/send") else {
            throw BiliAPIError.invalidURL
        }
        let buvid = try await client.router.resolvedBuvid(for: .anonymous)
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let loginSessionID = BiliCrypto.md5Hex("\(buvid)\(nowMs)")
        var items: [SignedQueryItem] = [
            SignedQueryItem(name: "build", value: "2001100"),
            SignedQueryItem(name: "buvid", value: buvid),
            SignedQueryItem(name: "c_locale", value: "zh_CN"),
            SignedQueryItem(name: "channel", value: "master"),
            SignedQueryItem(name: "cid", value: cid),
            SignedQueryItem(name: "disable_rcmd", value: "0"),
            SignedQueryItem(name: "local_id", value: buvid),
            SignedQueryItem(name: "login_session_id", value: loginSessionID),
            SignedQueryItem(name: "mobi_app", value: "android_hd"),
            SignedQueryItem(name: "platform", value: "android"),
            SignedQueryItem(name: "s_locale", value: "zh_CN"),
            SignedQueryItem(name: "statistics", value: #"{"appId":1,"platform":3,"version":"8.25.0","abtest":""}"#),
            SignedQueryItem(name: "tel", value: tel),
        ]
        if let geeChallenge, !geeChallenge.isEmpty {
            items.append(SignedQueryItem(name: "gee_challenge", value: geeChallenge))
        }
        if let geeSeccode, !geeSeccode.isEmpty {
            items.append(SignedQueryItem(name: "gee_seccode", value: geeSeccode))
        }
        if let geeValidate, !geeValidate.isEmpty {
            items.append(SignedQueryItem(name: "gee_validate", value: geeValidate))
        }
        if let recaptchaToken, !recaptchaToken.isEmpty {
            items.append(SignedQueryItem(name: "recaptcha_token", value: recaptchaToken))
        }

        struct SmsPayload: Decodable, Sendable {
            let captchaKey: String?
            let recaptchaURL: String?

            private enum CodingKeys: String, CodingKey {
                case captchaKey = "captcha_key"
                case recaptchaURL = "recaptcha_url"
            }
        }

        let formBody = AppSigner.sign(items: items).signedQuery

        let payload: SmsPayload = try await client.request(
            url: url,
            method: .post,
            headers: [
                "Content-Type": "application/x-www-form-urlencoded; charset=utf-8",
                "buvid": buvid,
            ],
            body: Data(formBody.utf8),
            role: .anonymous,
            signing: .none
        )
        return (payload.captchaKey, payload.recaptchaURL)
    }

    public func loginByAppSms(
        captchaKey: String,
        tel: String,
        code: String,
        cid: String = "86",
        role: AccountRole = .main
    ) async throws -> BiliCredentials {
        try await loginByAppSms(
            captchaKey: captchaKey,
            tel: tel,
            code: code,
            cid: cid,
            targetRole: role
        )
    }

    /// 原生 App 短信登录；当 `targetRole == nil` 时仅存入账号池，不覆盖任何现有角色绑定。
    public func loginByAppSms(
        captchaKey: String,
        tel: String,
        code: String,
        cid: String = "86",
        targetRole: AccountRole?
    ) async throws -> BiliCredentials {
        guard let url = URL(string: "\(BiliHost.passport)/x/passport-login/login/sms") else {
            throw BiliAPIError.invalidURL
        }
        let buvid = try await client.router.resolvedBuvid(for: .anonymous)
        let items: [SignedQueryItem] = [
            SignedQueryItem(name: "build", value: "2001100"),
            SignedQueryItem(name: "buvid", value: buvid),
            SignedQueryItem(name: "c_locale", value: "zh_CN"),
            SignedQueryItem(name: "captcha_key", value: captchaKey),
            SignedQueryItem(name: "channel", value: "master"),
            SignedQueryItem(name: "cid", value: cid),
            SignedQueryItem(name: "code", value: code),
            SignedQueryItem(name: "disable_rcmd", value: "0"),
            SignedQueryItem(name: "local_id", value: buvid),
            SignedQueryItem(name: "mobi_app", value: "android_hd"),
            SignedQueryItem(name: "platform", value: "android"),
            SignedQueryItem(name: "s_locale", value: "zh_CN"),
            SignedQueryItem(name: "statistics", value: #"{"appId":1,"platform":3,"version":"8.25.0","abtest":""}"#),
            SignedQueryItem(name: "tel", value: tel),
        ]
        let formBody = AppSigner.sign(items: items).signedQuery

        let payload: QRPollPayload = try await client.request(
            url: url,
            method: .post,
            headers: [
                "Content-Type": "application/x-www-form-urlencoded; charset=utf-8",
                "buvid": buvid,
            ],
            body: Data(formBody.utf8),
            role: .anonymous,
            signing: .none
        )

        var cookies: [String: String] = [:]
        if let entries = payload.cookieInfo?.cookies {
            for entry in entries where !entry.name.isEmpty {
                cookies[entry.name] = entry.value
            }
        }
        let mid = payload.tokenInfo?.mid ?? payload.mid ?? Int64(cookies["DedeUserID"] ?? "") ?? 0
        let creds = BiliCredentials(
            mid: mid,
            accessKey: payload.tokenInfo?.accessToken ?? payload.accessToken,
            refreshToken: payload.tokenInfo?.refreshToken ?? payload.refreshToken,
            cookies: cookies
        )
        guard creds.mid > 0, creds.isLoggedIn else {
            throw BiliAPIError.apiError(code: -101, message: "登录凭证不完整或未返回有效会话，请重试或切换至网页登录")
        }
        if let targetRole {
            try await client.router.saveCredentials(creds, for: targetRole)
        } else {
            try await client.router.saveAccountToPool(creds)
        }
        return creds
    }
}

