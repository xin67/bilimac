import Foundation

public struct EmptyResponseData: Decodable, Sendable, Equatable {
    public init() {}

    public init(from decoder: Decoder) throws {
        _ = try? decoder.singleValueContainer()
    }
}

public struct BiliEnvelope<T: Decodable & Sendable>: Decodable, Sendable {
    public let code: Int
    public let message: String
    public let ttl: Int?
    public let data: T?

    private enum CodingKeys: String, CodingKey {
        case code
        case message
        case msg
        case ttl
        case data
    }

    public init(code: Int, message: String, ttl: Int? = nil, data: T? = nil) {
        self.code = code
        self.message = message
        self.ttl = ttl
        self.data = data
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.code = try container.decode(Int.self, forKey: .code)
        if let message = try container.decodeIfPresent(String.self, forKey: .message) {
            self.message = message
        } else if let msg = try container.decodeIfPresent(String.self, forKey: .msg) {
            self.message = msg
        } else {
            self.message = ""
        }
        self.ttl = try container.decodeIfPresent(Int.self, forKey: .ttl)
        if self.code == 0 {
            self.data = try container.decodeIfPresent(T.self, forKey: .data)
        } else {
            // 非 0 业务错误码（如 -101 未登录、-352 风控）下 data 结构常与成功模型不同，禁止先解码失败掩盖真实错误码
            self.data = try? container.decodeIfPresent(T.self, forKey: .data)
        }
    }
}

public actor BiliClient {
    public let router: AccountRouter
    public let wbiSigner: WbiSigner
    private let baseConfiguration: URLSessionConfiguration
    private var session: URLSession
    private var maxRetryAttempts: Int = 3
    private var appliedProxyHostPort: String = ""
    private var appliedEnableHTTP2: Bool = true
    private let decoder: JSONDecoder
    private var fingerprintTask: Task<Void, Never>?
    private var wbiRefreshTask: Task<String, Error>?

    public init(
        credentialStore: any CredentialStoreProtocol = EncryptedFileCredentialStore(),
        wbiSigner: WbiSigner = WbiSigner(),
        sessionConfiguration: URLSessionConfiguration? = nil
    ) {
        self.router = AccountRouter(credentialStore: credentialStore)
        self.wbiSigner = wbiSigner

        let config = (sessionConfiguration?.copy() as? URLSessionConfiguration) ?? .ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        self.baseConfiguration = config
        self.session = URLSession(configuration: config)
        self.decoder = JSONDecoder()
    }

    /// 应用高级网络配置（HTTP/SOCKS 代理、HTTP/2 开关、自动重试次数），仅在代理或协议配置变化时重建底层 URLSession，避免冷启动误中断并发请求
    public func applyNetworkConfig(_ config: NetworkAdvancedConfig) {
        self.maxRetryAttempts = max(1, min(6, config.retryCount + 1))
        let rawProxy = config.proxyHostPort.trimmingCharacters(in: .whitespacesAndNewlines)
        guard rawProxy != appliedProxyHostPort || config.enableHTTP2 != appliedEnableHTTP2 else { return }
        appliedProxyHostPort = rawProxy
        appliedEnableHTTP2 = config.enableHTTP2

        let nextConfig = (baseConfiguration.copy() as? URLSessionConfiguration) ?? .ephemeral
        nextConfig.httpCookieStorage = nil
        nextConfig.httpShouldSetCookies = false
        if !config.enableHTTP2 {
            nextConfig.httpMaximumConnectionsPerHost = 6
            var additional = nextConfig.httpAdditionalHeaders ?? [:]
            additional["Connection"] = "keep-alive"
            nextConfig.httpAdditionalHeaders = additional
        } else {
            nextConfig.httpMaximumConnectionsPerHost = 12
        }

        if !rawProxy.isEmpty {
            let parsedURL: URL? = rawProxy.contains("://")
                ? URL(string: rawProxy)
                : URL(string: "http://\(rawProxy)")
            if let host = parsedURL?.host, !host.isEmpty {
                let scheme = (parsedURL?.scheme ?? "http").lowercased()
                let defaultPort = scheme.hasPrefix("socks") ? 1080 : 7890
                let port = parsedURL?.port ?? defaultPort
                if scheme.hasPrefix("socks") {
                    nextConfig.connectionProxyDictionary = [
                        kCFNetworkProxiesSOCKSEnable as String: 1,
                        kCFNetworkProxiesSOCKSProxy as String: host,
                        kCFNetworkProxiesSOCKSPort as String: port,
                    ]
                } else {
                    nextConfig.connectionProxyDictionary = [
                        kCFNetworkProxiesHTTPEnable as String: 1,
                        kCFNetworkProxiesHTTPProxy as String: host,
                        kCFNetworkProxiesHTTPPort as String: port,
                        kCFNetworkProxiesHTTPSEnable as String: 1,
                        kCFNetworkProxiesHTTPSProxy as String: host,
                        kCFNetworkProxiesHTTPSPort as String: port,
                    ]
                }
            }
        } else {
            nextConfig.connectionProxyDictionary = nil
        }

        let oldSession = self.session
        self.session = URLSession(configuration: nextConfig)
        oldSession.finishTasksAndInvalidate()
    }

    private func ensureAnonymousFingerprintCoalesced() async {
        if let existing = try? await router.credentials(for: .anonymous),
           let b3 = existing.cookies["buvid3"], !b3.isEmpty,
           let b4 = existing.cookies["buvid4"], !b4.isEmpty {
            return
        }
        if let running = fingerprintTask {
            await running.value
            return
        }
        let task = Task { [weak self] in
            guard let self else { return }
            _ = try? await self.router.ensureAnonymousFingerprint(using: self)
        }
        fingerprintTask = task
        await task.value
        fingerprintTask = nil
    }

    public func sendRaw(
        url: URL,
        method: HTTPMethod = .get,
        queryItems: [SignedQueryItem] = [],
        headers: [String: String] = [:],
        body: Data? = nil,
        role: AccountRole = .main,
        signing: RequestSigningMode = .none,
        timestamp: Int? = nil
    ) async throws -> (Data, HTTPURLResponse) {
        let path = url.path
        if role != .anonymous || signing == .wbi {
            if !path.contains("/x/frontend/finger/spi") && !AccountRouter.isTVLoginEndpoint(path: path) {
                await ensureAnonymousFingerprintCoalesced()
            }
        }

        var wbiMixinKey: String?
        if signing == .wbi {
            if let cached = await wbiSigner.currentMixinKey() {
                wbiMixinKey = cached
            } else {
                wbiMixinKey = try await refreshWbiMixinKeyCoalesced(force: false)
            }
        }

        var request = try await router.prepareRequest(
            url: url,
            method: method,
            queryItems: queryItems,
            headers: headers,
            body: body,
            role: role,
            signing: signing,
            wbiMixinKey: wbiMixinKey,
            timestamp: timestamp
        )
        request.assumesHTTP3Capable = appliedEnableHTTP2

        let (data, httpResponse) = try await executeWithRetry(
            request: request,
            allowRetry: method == .get
        )

        try await router.captureSetCookies(from: httpResponse, for: role)
        return (data, httpResponse)
    }

    public func performRawRequest(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        var configured = request
        configured.assumesHTTP3Capable = appliedEnableHTTP2
        let isIdempotentGet = (configured.httpMethod ?? "GET").uppercased() == "GET"
        return try await executeWithRetry(request: configured, allowRetry: isIdempotentGet)
    }

    private func executeWithRetry(
        request: URLRequest,
        allowRetry: Bool
    ) async throws -> (Data, HTTPURLResponse) {
        let maxAttempts = allowRetry ? maxRetryAttempts : 1
        var lastError: Error?

        for attempt in 0..<maxAttempts {
            do {
                let (data, response) = try await session.data(for: request)
                guard let httpResponse = response as? HTTPURLResponse else {
                    throw BiliAPIError.decodingFailed("Response is not an HTTPURLResponse")
                }

                let code = httpResponse.statusCode
                if (200..<300).contains(code) {
                    return (data, httpResponse)
                }

                let retryableStatus = (code == 429 || code == 502 || code == 503 || code == 504)
                if retryableStatus && attempt + 1 < maxAttempts {
                    let delayMs = attempt == 0 ? 350 : 800
                    try await Task.sleep(for: .milliseconds(delayMs))
                    continue
                }
                throw BiliAPIError.httpStatus(code)
            } catch let urlError as URLError {
                lastError = urlError
                let retryableCodes: Set<URLError.Code> = [
                    .timedOut,
                    .networkConnectionLost,
                    .cannotConnectToHost,
                    .cannotFindHost,
                    .dnsLookupFailed,
                    .notConnectedToInternet,
                    .secureConnectionFailed,
                    .resourceUnavailable,
                ]
                if retryableCodes.contains(urlError.code) && attempt + 1 < maxAttempts {
                    let delayMs = attempt == 0 ? 350 : 850
                    try await Task.sleep(for: .milliseconds(delayMs))
                    continue
                }
                throw urlError
            } catch {
                throw error
            }
        }

        throw lastError ?? BiliAPIError.httpStatus(0)
    }

    public func sendEnvelope<T: Decodable & Sendable>(
        url: URL,
        method: HTTPMethod = .get,
        queryItems: [SignedQueryItem] = [],
        headers: [String: String] = [:],
        body: Data? = nil,
        role: AccountRole = .main,
        signing: RequestSigningMode = .none,
        timestamp: Int? = nil
    ) async throws -> BiliEnvelope<T> {
        let (data, _) = try await sendRaw(
            url: url,
            method: method,
            queryItems: queryItems,
            headers: headers,
            body: body,
            role: role,
            signing: signing,
            timestamp: timestamp
        )

        do {
            return try decoder.decode(BiliEnvelope<T>.self, from: data)
        } catch {
            throw BiliAPIError.decodingFailed(error.localizedDescription)
        }
    }

    public func request<T: Decodable & Sendable>(
        url: URL,
        method: HTTPMethod = .get,
        queryItems: [SignedQueryItem] = [],
        headers: [String: String] = [:],
        body: Data? = nil,
        role: AccountRole = .main,
        signing: RequestSigningMode = .none,
        timestamp: Int? = nil
    ) async throws -> T {
        var envelope: BiliEnvelope<T> = try await sendEnvelope(
            url: url,
            method: method,
            queryItems: queryItems,
            headers: headers,
            body: body,
            role: role,
            signing: signing,
            timestamp: timestamp
        )

        if signing == .wbi && envelope.code == -352 {
            await ensureAnonymousFingerprintCoalesced()
            _ = try? await router.activateBuvidIfNeeded(for: role, using: self)
            _ = try? await refreshWbiMixinKeyCoalesced(force: true)
            envelope = try await sendEnvelope(
                url: url,
                method: method,
                queryItems: queryItems,
                headers: headers,
                body: body,
                role: role,
                signing: signing,
                timestamp: timestamp
            )
        }

        guard envelope.code == 0 else {
            throw BiliAPIError.apiError(code: envelope.code, message: envelope.message)
        }
        guard let payload = envelope.data else {
            throw BiliAPIError.decodingFailed("Missing data payload in BiliEnvelope")
        }
        return payload
    }

    private func refreshWbiMixinKeyCoalesced(force: Bool) async throws -> String {
        if !force, let cached = await wbiSigner.currentMixinKey() {
            return cached
        }
        if force {
            await wbiSigner.invalidate()
        }
        if let running = wbiRefreshTask {
            return try await running.value
        }
        let task = Task<String, Error> { [weak self] in
            guard let self else { throw CancellationError() }
            return try await self.fetchWbiMixinKey()
        }
        wbiRefreshTask = task
        defer { wbiRefreshTask = nil }
        return try await task.value
    }

    private func fetchWbiMixinKey() async throws -> String {
        guard let navURL = URL(string: "\(BiliHost.api)/x/web-interface/nav") else {
            throw BiliAPIError.invalidURL
        }
        let envelope: BiliEnvelope<NavResponsePayload> = try await sendEnvelope(
            url: navURL,
            method: .get,
            role: .anonymous,
            signing: .none
        )
        guard let wbi = envelope.data?.wbiImg else {
            throw BiliAPIError.decodingFailed("Missing wbi_img in /x/web-interface/nav response")
        }
        return await wbiSigner.updateKeys(imgURL: wbi.imgURL, subURL: wbi.subURL)
    }
}
