import Foundation

public enum HTTPMethod: String, Sendable {
    case get = "GET"
    case post = "POST"
}

public enum RequestSigningMode: Sendable, Equatable {
    case none
    case wbi
    case app(appKey: String = BiliAppCreds.appKey, appSec: String = BiliAppCreds.appSec)
}

public actor AccountRouter {
    private static let tvLoginPathFragments: [String] = [
        "/x/passport-tv-login/qrcode/auth_code",
        "/x/passport-tv-login/qrcode/poll",
    ]
    private static let logoutPathFragment = "/login/exit/v2"
    private static let heartbeatReportPathFragments: [String] = [
        "/heartbeat",
        "/history/report",
    ]
    private static let appHost = "app.bilibili.com"
    private static let trustedHostSuffixes: [String] = [
        "bilibili.com",
        "bilivideo.com",
        "bilivideo.cn",
        "hdslb.com",
        "b23.tv",
        "biliapi.net",
        "biliapi.com",
    ]

    private let credentialStore: any CredentialStoreProtocol
    private var memoryCache: [AccountRole: BiliCredentials] = [:]
    private var sessionGenerations: [AccountRole: UInt64] = [:]
    private var activatedSessionKeys: Set<String> = []

    public init(credentialStore: any CredentialStoreProtocol) {
        self.credentialStore = credentialStore
    }

    public static func isTrustedBiliHost(_ host: String) -> Bool {
        let normalized = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty else { return false }
        return trustedHostSuffixes.contains { suffix in
            normalized == suffix || normalized.hasSuffix(".\(suffix)")
        }
    }

    public func credentials(for role: AccountRole) async throws -> BiliCredentials? {
        if let cached = memoryCache[role] {
            return cached
        }
        let genBefore = sessionGenerations[role, default: 0]
        let loaded = try await credentialStore.load(for: role)
        if sessionGenerations[role, default: 0] == genBefore {
            if let loaded {
                memoryCache[role] = loaded
            }
            return loaded
        }
        return memoryCache[role]
    }

    public func resolvedCredentials(for role: AccountRole) async throws -> BiliCredentials? {
        try await resolvedAccountCredentials(for: role, allowMainFallback: true)
    }

    public func saveCredentials(_ credentials: BiliCredentials, for role: AccountRole) async throws {
        try await credentialStore.save(credentials, for: role)
        sessionGenerations[role, default: 0] &+= 1
        memoryCache[role] = credentials
        clearBuvidActivation(for: role)
        if role != .anonymous && credentials.isLoggedIn {
            try await credentialStore.saveAccountToPool(credentials)
        }
    }

    public func deleteCredentials(for role: AccountRole) async throws {
        try await credentialStore.delete(for: role)
        sessionGenerations[role, default: 0] &+= 1
        memoryCache.removeValue(forKey: role)
        clearBuvidActivation(for: role)
    }

    // MARK: - 多账号池与角色分流（对齐 PiliPlus Accounts）

    public func accountPool() async throws -> [BiliCredentials] {
        var pool = try await credentialStore.loadAccountPool()
        // 自动将已绑定在各角色上的已登录凭证纳入账号池，确保老用户无感迁移
        for role in AccountRole.allCases where role != .anonymous {
            if let creds = try await credentials(for: role), creds.isLoggedIn, pool[creds.mid] == nil {
                pool[creds.mid] = creds
                try? await credentialStore.saveAccountToPool(creds)
            }
        }
        return pool.values.sorted { $0.mid < $1.mid }
    }

    public func saveAccountToPool(_ credentials: BiliCredentials) async throws {
        guard credentials.isLoggedIn else { return }
        try await credentialStore.saveAccountToPool(credentials)
        // 若已有角色绑定了同一 UID，同步刷新其凭证
        for role in AccountRole.allCases where role != .anonymous {
            if let existing = try await self.credentials(for: role), existing.mid == credentials.mid {
                try await credentialStore.save(credentials, for: role)
                sessionGenerations[role, default: 0] &+= 1
                memoryCache[role] = credentials
                clearBuvidActivation(for: role)
            }
        }
    }

    public func assignAccount(mid: Int64, to role: AccountRole) async throws {
        guard role != .anonymous else { return }
        let pool = try await accountPool()
        guard let target = pool.first(where: { $0.mid == mid && $0.isLoggedIn }) else {
            throw BiliAPIError.unauthenticated
        }
        try await saveCredentials(target, for: role)
    }

    public func assignAccountToAllRoles(mid: Int64) async throws {
        let pool = try await accountPool()
        guard let target = pool.first(where: { $0.mid == mid && $0.isLoggedIn }) else {
            throw BiliAPIError.unauthenticated
        }
        for role in [AccountRole.main, .recommend, .video, .heartbeat] {
            try await saveCredentials(target, for: role)
        }
    }

    public func setRoleAnonymous(_ role: AccountRole) async throws {
        guard role != .anonymous else { return }
        if role == .main {
            try await deleteCredentials(for: .main)
        } else {
            try await credentialStore.save(.anonymousOverride, for: role)
            sessionGenerations[role, default: 0] &+= 1
            memoryCache[role] = .anonymousOverride
            clearBuvidActivation(for: role)
        }
    }

    public func setRoleFollowMain(_ role: AccountRole) async throws {
        guard role != .anonymous && role != .main else { return }
        try await deleteCredentials(for: role)
    }

    public func removeAccountFromPool(mid: Int64) async throws {
        try await credentialStore.deleteAccountFromPool(mid: mid)
        for role in AccountRole.allCases where role != .anonymous {
            if let creds = try await credentials(for: role), creds.mid == mid {
                try await deleteCredentials(for: role)
            }
        }
    }

    public func isBuvidActivated(for role: AccountRole) async throws -> Bool {
        guard let creds = try await resolvedAccountCredentials(for: role, allowMainFallback: true),
              creds.isLoggedIn else {
            return false
        }
        return activatedSessionKeys.contains(sessionKey(role: role, credentials: creds))
    }

    public func prepareRequest(
        url: URL,
        method: HTTPMethod = .get,
        queryItems: [SignedQueryItem] = [],
        headers: [String: String] = [:],
        body: Data? = nil,
        role: AccountRole = .main,
        signing: RequestSigningMode = .none,
        wbiMixinKey: String? = nil,
        timestamp: Int? = nil
    ) async throws -> URLRequest {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let host = components.host?.lowercased() else {
            throw BiliAPIError.invalidURL
        }

        let isHTTPS = (components.scheme?.lowercased() == "https")
        let isTrustedBili = isHTTPS && Self.isTrustedBiliHost(host)
        let path = components.path
        let isTVLogin = Self.isTVLoginEndpoint(path: path)
        let isLogout = Self.isLogoutEndpoint(path: path)
        let isAppDomain = (host == Self.appHost)

        // AGENTS.md §4: 未登录状态下禁止发送心跳或历史记录上报请求（支持默认跟随主账号）
        if role == .heartbeat && Self.isHeartbeatReportEndpoint(path: path) {
            let heartbeatCreds = try await resolvedAccountCredentials(for: .heartbeat, allowMainFallback: true)
            guard heartbeatCreds?.isLoggedIn == true else {
                throw BiliAPIError.unauthenticated
            }
        }

        // 收集 URL 原有 query 参数与调用方传入参数
        var mergedItems: [SignedQueryItem] = []
        if let existingItems = components.queryItems {
            mergedItems.append(contentsOf: existingItems.map {
                SignedQueryItem(name: $0.name, value: $0.value ?? "")
            })
        }
        mergedItems.append(contentsOf: queryItems)

        // 判定最终签名模式：App 域与 TV 登录接口默认使用 AppSign
        let effectiveSigning: RequestSigningMode
        if case .app = signing {
            effectiveSigning = signing
        } else if isAppDomain || isTVLogin {
            effectiveSigning = .app()
        } else {
            effectiveSigning = signing
        }

        let effectiveRole: AccountRole = isTVLogin ? .anonymous : role
        let roleCreds = try await resolvedAccountCredentials(for: effectiveRole, allowMainFallback: !isLogout)
        let nowTimestamp = timestamp ?? Int(Date().timeIntervalSince1970)

        var encodedQuery: String?

        switch effectiveSigning {
        case let .app(appKey, appSec):
            if !isTVLogin,
               isTrustedBili,
               let accessKey = roleCreds?.accessKey,
               !accessKey.isEmpty,
               !mergedItems.contains(where: { $0.name == "access_key" }) {
                mergedItems.append(SignedQueryItem(name: "access_key", value: accessKey))
            }
            let signed = AppSigner.sign(
                items: mergedItems,
                appKey: appKey,
                appSec: appSec,
                ts: nowTimestamp
            )
            encodedQuery = signed.signedQuery

        case .wbi:
            guard let wbiMixinKey, !wbiMixinKey.isEmpty else {
                throw BiliAPIError.decodingFailed("WBI mixinKey is required for WBI signed request")
            }
            var paramDict: [String: String] = [:]
            for item in mergedItems {
                paramDict[item.name] = item.value
            }
            let signed = WbiSigner.sign(params: paramDict, mixinKey: wbiMixinKey, wts: nowTimestamp)
            encodedQuery = signed.signedQuery

        case .none:
            if !mergedItems.isEmpty {
                encodedQuery = mergedItems
                    .map { "\(BiliCrypto.rfc3986Encode($0.name))=\(BiliCrypto.rfc3986Encode($0.value))" }
                    .joined(separator: "&")
            }
        }

        components.percentEncodedQuery = encodedQuery
        guard let finalURL = components.url else {
            throw BiliAPIError.invalidURL
        }

        var request = URLRequest(url: finalURL)
        request.httpMethod = method.rawValue
        request.httpBody = body

        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }

        let usesAppTransport: Bool
        if case .app = effectiveSigning {
            usesAppTransport = true
        } else {
            usesAppTransport = isAppDomain
        }

        if usesAppTransport {
            // App 域与 TV 登录接口不拼接 Cookie
            request.setValue(nil, forHTTPHeaderField: "Cookie")
            if request.value(forHTTPHeaderField: "User-Agent") == nil {
                request.setValue(BiliAppCreds.userAgentHD, forHTTPHeaderField: "User-Agent")
            }
            if request.value(forHTTPHeaderField: "x-bili-trace-id") == nil {
                request.setValue(BiliAppCreds.traceID, forHTTPHeaderField: "x-bili-trace-id")
            }
        } else {
            if request.value(forHTTPHeaderField: "Referer") == nil {
                request.setValue(BiliHost.web, forHTTPHeaderField: "Referer")
            }
            if request.value(forHTTPHeaderField: "User-Agent") == nil {
                request.setValue(BiliAppCreds.webUserAgent, forHTTPHeaderField: "User-Agent")
            }

            if isTrustedBili {
                let mergedCookies = try await resolvedCookies(
                    for: effectiveRole,
                    roleCredentials: roleCreds,
                    allowAnonymousMerge: !isLogout
                )
                if !mergedCookies.isEmpty {
                    let cookieHeader = mergedCookies.keys.sorted()
                        .compactMap { key -> String? in
                            guard let value = mergedCookies[key], !value.isEmpty else { return nil }
                            return "\(key)=\(value)"
                        }
                        .joined(separator: "; ")
                    if !cookieHeader.isEmpty {
                        request.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
                    }
                } else {
                    request.setValue(nil, forHTTPHeaderField: "Cookie")
                }
            } else {
                request.setValue(nil, forHTTPHeaderField: "Cookie")
            }
        }

        return request
    }

    public func captureSetCookies(
        from response: HTTPURLResponse,
        for role: AccountRole
    ) async throws {
        guard let url = response.url,
              url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased(),
              Self.isTrustedBiliHost(host) else {
            return
        }
        let path = url.path
        if Self.isTVLoginEndpoint(path: path) || Self.isLogoutEndpoint(path: path) {
            return
        }
        if host == Self.appHost {
            return
        }

        var headerFields: [String: String] = [:]
        for (key, value) in response.allHeaderFields {
            if let keyString = key as? String, let valueString = value as? String {
                headerFields[keyString] = valueString
            }
        }

        let parsedCookies = HTTPCookie.cookies(withResponseHeaderFields: headerFields, for: url)
        guard !parsedCookies.isEmpty else { return }

        let direct = try await credentials(for: role)
        if role != .anonymous {
            // 显式匿名/无痕角色不记录任何 Set-Cookie
            if direct?.isAnonymousOverride == true {
                return
            }
            // 处于“跟随主账号”状态的非主角色不写入独立凭证，避免覆盖跟随行为
            if role != .main && direct == nil {
                return
            }
        }

        var existing = direct ?? BiliCredentials()
        for cookie in parsedCookies where !cookie.name.isEmpty {
            existing.cookies[cookie.name] = cookie.value
        }
        if existing.mid == 0,
           let uidString = existing.cookies["DedeUserID"],
           let uid = Int64(uidString) {
            existing.mid = uid
        }

        try await saveCredentials(existing, for: role)
    }

    public func ensureAnonymousFingerprint(using client: BiliClient) async throws -> AnonymousFingerprint {
        if let existing = try await credentials(for: .anonymous),
           let buvid3 = existing.cookies["buvid3"], !buvid3.isEmpty,
           let buvid4 = existing.cookies["buvid4"], !buvid4.isEmpty {
            return AnonymousFingerprint(buvid3: buvid3, buvid4: buvid4)
        }

        guard let url = URL(string: "\(BiliHost.api)/x/frontend/finger/spi") else {
            throw BiliAPIError.invalidURL
        }

        let fingerprint: AnonymousFingerprint = try await client.request(
            url: url,
            method: .get,
            role: .anonymous,
            signing: .none
        )

        var anonymousCreds = try await credentials(for: .anonymous) ?? BiliCredentials()
        anonymousCreds.cookies["buvid3"] = fingerprint.buvid3
        anonymousCreds.cookies["buvid4"] = fingerprint.buvid4
        try await saveCredentials(anonymousCreds, for: .anonymous)

        return fingerprint
    }

    @discardableResult
    public func activateBuvidIfNeeded(
        for role: AccountRole,
        using client: BiliClient
    ) async throws -> Bool {
        guard let creds = try await resolvedAccountCredentials(for: role, allowMainFallback: true),
              creds.isLoggedIn else {
            throw BiliAPIError.unauthenticated
        }

        let key = sessionKey(role: role, credentials: creds)
        if activatedSessionKeys.contains(key) {
            return false
        }

        guard let url = URL(string: "\(BiliHost.api)/x/internal/gaia-gateway/ExClimbWuzhi") else {
            throw BiliAPIError.invalidURL
        }

        let anonCreds = try? await credentials(for: .anonymous)
        let buvid3 = creds.cookies["buvid3"] ?? anonCreds?.cookies["buvid3"] ?? ""
        let buvid4 = creds.cookies["buvid4"] ?? anonCreds?.cookies["buvid4"] ?? ""
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)

        let innerPayload: [String: Any] = [
            "3064": 1,
            "5062": "\(nowMs)",
            "03bf": "https://www.bilibili.com/",
            "39c8": "333.1007.fp.risk",
            "34f1": "",
            "d402": "",
            "654a": "",
            "6e7c": "1440x900",
            "3c43": [
                "2673": 0,
                "5766": 24,
                "6527": 0,
                "7003": 1,
                "807e": 1,
                "b8ce": BiliAppCreds.webUserAgent,
                "641c": 0,
                "07a4": "zh-CN",
                "1c57": 8,
                "0bd0": 8,
                "748e": [1440, 900],
                "d61f": [1440, 875],
                "fc9d": -480,
                "6aa9": "Asia/Shanghai",
                "75b8": 1,
                "3b21": 1,
                "8a1c": 0,
                "d52f": "not available",
                "adca": "MacIntel",
                "80c9": [],
                "13ab": buvid3,
                "bfe9": buvid4,
            ],
            "54ef": "{}",
            "8b94": "https://www.bilibili.com/",
            "df35": buvid3,
            "07a4": "zh-CN",
            "5f45": NSNull(),
            "db46": 0,
        ]
        let innerJSON = (try? JSONSerialization.data(withJSONObject: innerPayload))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        let outerBody = (try? JSONSerialization.data(withJSONObject: ["payload": innerJSON]))
            ?? Data("{\"payload\":\"{}\"}".utf8)

        let envelope: BiliEnvelope<EmptyResponseData> = try await client.sendEnvelope(
            url: url,
            method: .post,
            headers: [
                "Content-Type": "application/json",
                "Origin": BiliHost.web,
                "Referer": "\(BiliHost.web)/",
            ],
            body: outerBody,
            role: role,
            signing: .none
        )
        guard envelope.code == 0 else {
            throw BiliAPIError.apiError(code: envelope.code, message: envelope.message)
        }

        activatedSessionKeys.insert(key)
        return true
    }

    public func hasLoggedInCredentials(for role: AccountRole) async throws -> Bool {
        try await resolvedAccountCredentials(for: role, allowMainFallback: true)?.isLoggedIn == true
    }

    public func resolvedAccessKey(for role: AccountRole) async throws -> String? {
        try await resolvedAccountCredentials(for: role, allowMainFallback: true)?.accessKey
    }

    public func resolvedBuvid(for role: AccountRole) async throws -> String {
        if let creds = try await resolvedAccountCredentials(for: role, allowMainFallback: true),
           let buvid = creds.cookies["buvid3"], !buvid.isEmpty {
            return buvid
        }
        if let anon = try await credentials(for: .anonymous),
           let buvid = anon.cookies["buvid3"], !buvid.isEmpty {
            return buvid
        }
        return ""
    }

    public static func isTVLoginEndpoint(path: String) -> Bool {
        tvLoginPathFragments.contains { path.contains($0) }
    }

    public static func isLogoutEndpoint(path: String) -> Bool {
        path.contains(logoutPathFragment)
    }

    public static func isHeartbeatReportEndpoint(path: String) -> Bool {
        heartbeatReportPathFragments.contains { path.contains($0) }
    }

    private func resolvedAccountCredentials(
        for role: AccountRole,
        allowMainFallback: Bool
    ) async throws -> BiliCredentials? {
        if let direct = try await credentials(for: role) {
            return direct
        }
        if allowMainFallback, role != .anonymous, role != .main {
            return try await credentials(for: .main)
        }
        return nil
    }

    private func resolvedCookies(
        for role: AccountRole,
        roleCredentials: BiliCredentials?,
        allowAnonymousMerge: Bool
    ) async throws -> [String: String] {
        var cookies: [String: String] = [:]

        if allowAnonymousMerge, role != .anonymous,
           let anonymousCreds = try await credentials(for: .anonymous) {
            for fingerprintKey in ["buvid3", "buvid4"] {
                if let value = anonymousCreds.cookies[fingerprintKey], !value.isEmpty {
                    cookies[fingerprintKey] = value
                }
            }
        }

        if let roleCookies = roleCredentials?.cookies {
            for (key, value) in roleCookies {
                cookies[key] = value
            }
        }

        return cookies
    }

    private func sessionKey(role: AccountRole, credentials: BiliCredentials) -> String {
        "\(role.rawValue):\(credentials.mid):\(credentials.cookies["buvid3"] ?? "")"
    }

    private func clearBuvidActivation(for role: AccountRole) {
        let prefix = "\(role.rawValue):"
        activatedSessionKeys = activatedSessionKeys.filter { !$0.hasPrefix(prefix) }
    }
}
