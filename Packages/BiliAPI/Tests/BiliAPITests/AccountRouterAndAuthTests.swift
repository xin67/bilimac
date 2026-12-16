import Foundation
import Testing
import BiliAPI

private final class MockURLProtocol: URLProtocol, @unchecked Sendable {
    typealias Handler = @Sendable (URLRequest, Data?) throws -> (HTTPURLResponse, Data)

    private static let lock = NSLock()
    nonisolated(unsafe) private static var handler: Handler?

    static func setHandler(_ newHandler: Handler?) {
        lock.withLock {
            handler = newHandler
        }
    }

    private static func currentHandler() -> Handler? {
        lock.withLock {
            handler
        }
    }

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let current = Self.currentHandler() else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }

        let bodyData = Self.extractBody(from: request)
        do {
            let (response, data) = try current(request, bodyData)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}

    private static func extractBody(from request: URLRequest) -> Data? {
        if let body = request.httpBody {
            return body
        }
        guard let stream = request.httpBodyStream else {
            return nil
        }
        stream.open()
        defer { stream.close() }
        var result = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: buffer.count)
            if read <= 0 { break }
            result.append(buffer, count: read)
        }
        return result
    }
}

private func makeMockClient(
    store: any CredentialStoreProtocol = InMemoryCredentialStore()
) -> BiliClient {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [MockURLProtocol.self]
    return BiliClient(credentialStore: store, sessionConfiguration: config)
}

private func makeJSONResponse(
    url: URL,
    statusCode: Int = 200,
    headers: [String: String] = [:],
    json: String
) -> (HTTPURLResponse, Data) {
    var allHeaders = ["Content-Type": "application/json"]
    for (k, v) in headers {
        allHeaders[k] = v
    }
    let response = HTTPURLResponse(
        url: url,
        statusCode: statusCode,
        httpVersion: "HTTP/1.1",
        headerFields: allHeaders
    )!
    return (response, Data(json.utf8))
}

@Suite("AccountRouter, CredentialStore, and AuthService Flows", .serialized)
struct AccountRouterAndAuthTests {
    @Test("InMemoryCredentialStore reads, writes, lists, deletes, and redacts description")
    func inMemoryCredentialStoreLifecycle() async throws {
        let store = InMemoryCredentialStore()
        let creds = BiliCredentials(
            mid: 123456,
            accessKey: "secret_access_token",
            refreshToken: "secret_refresh_token",
            cookies: [
                "SESSDATA": "secret_sessdata",
                "bili_jct": "csrf_token_value",
                "DedeUserID": "123456",
            ]
        )

        #expect(creds.csrf == "csrf_token_value")
        #expect(creds.isLoggedIn)
        #expect(!creds.description.contains("secret_sessdata"))
        #expect(!creds.description.contains("secret_access_token"))

        try await store.save(creds, for: .main)
        let loaded = try await store.load(for: .main)
        #expect(loaded == creds)
        #expect(try await store.allRoles() == [.main])

        try await store.delete(for: .main)
        #expect(try await store.load(for: .main) == nil)
        #expect(try await store.allRoles().isEmpty)
    }

    @Test("AccountRouter separates AppSign requests (no Cookie) from Web requests (with Cookie)")
    func accountRouterSplitsAppAndWebRequests() async throws {
        let store = InMemoryCredentialStore()
        let mainCreds = BiliCredentials(
            mid: 42,
            accessKey: "app_access_key_001",
            refreshToken: "refresh_001",
            cookies: [
                "SESSDATA": "sess_val",
                "bili_jct": "csrf_val",
                "DedeUserID": "42",
                "buvid3": "B3-TEST",
            ]
        )
        try await store.save(mainCreds, for: .main)
        let router = AccountRouter(credentialStore: store)

        // 1. App domain request: must include appkey, sign, access_key, and NO Cookie
        let appURL = URL(string: "\(BiliHost.app)/x/v2/feed/index")!
        let appRequest = try await router.prepareRequest(
            url: appURL,
            method: .get,
            queryItems: [SignedQueryItem(name: "idx", value: "0")],
            role: .main,
            timestamp: 1_702_200_000
        )
        let appQuery = appRequest.url?.query ?? ""
        #expect(appQuery.contains("appkey=\(BiliAppCreds.appKey)"))
        #expect(appQuery.contains("access_key=app_access_key_001"))
        #expect(appQuery.contains("ts=1702200000"))
        #expect(appQuery.contains("sign="))
        #expect(appRequest.value(forHTTPHeaderField: "Cookie") == nil)
        #expect(appRequest.value(forHTTPHeaderField: "User-Agent") == BiliAppCreds.userAgentHD)

        // 2. Web/API domain request: must include Cookie and Referer, and NO appkey/sign
        let webURL = URL(string: "\(BiliHost.api)/x/web-interface/nav")!
        let webRequest = try await router.prepareRequest(
            url: webURL,
            method: .get,
            role: .main
        )
        let cookieHeader = webRequest.value(forHTTPHeaderField: "Cookie") ?? ""
        #expect(cookieHeader.contains("SESSDATA=sess_val"))
        #expect(cookieHeader.contains("bili_jct=csrf_val"))
        #expect(cookieHeader.contains("buvid3=B3-TEST"))
        #expect(webRequest.value(forHTTPHeaderField: "Referer") == BiliHost.web)
        let webQuery = webRequest.url?.query ?? ""
        #expect(!webQuery.contains("appkey="))

        // 3. TV Login endpoint: must NOT inject main account Cookie
        let qrURL = URL(string: "\(BiliHost.passport)/x/passport-tv-login/qrcode/auth_code")!
        let qrRequest = try await router.prepareRequest(
            url: qrURL,
            method: .post,
            queryItems: [SignedQueryItem(name: "local_id", value: "0")],
            role: .main,
            timestamp: 1_702_200_000
        )
        #expect(qrRequest.value(forHTTPHeaderField: "Cookie") == nil)
        let qrQuery = qrRequest.url?.query ?? ""
        #expect(qrQuery.contains("sign="))
        #expect(!qrQuery.contains("access_key="))

        // 4. Unauthenticated heartbeat request must be rejected
        let heartbeatURL = URL(string: "\(BiliHost.api)/x/click-interface/web/heartbeat")!
        await #expect(throws: BiliAPIError.unauthenticated) {
            _ = try await router.prepareRequest(
                url: heartbeatURL,
                method: .post,
                role: .heartbeat
            )
        }
    }

    @Test("MockURLProtocol verifies QR poll state machine 86039 -> 86090 -> 0 and credential persistence")
    func qrLoginPollingStateMachine() async throws {
        let store = InMemoryCredentialStore()
        let client = makeMockClient(store: store)
        let authService = AuthService(client: client)

        let pollIndexLock = NSLock()
        nonisolated(unsafe) var pollStep = 0

        defer { MockURLProtocol.setHandler(nil) }
        MockURLProtocol.setHandler { request, _ in
            guard let url = request.url else {
                throw URLError(.badURL)
            }
            if url.path.contains("/qrcode/auth_code") {
                #expect(request.value(forHTTPHeaderField: "Cookie") == nil)
                let query = url.query ?? ""
                #expect(query.contains("appkey="))
                #expect(query.contains("sign="))
                #expect(query.contains("mobi_app=android_hd"))
                return makeJSONResponse(
                    url: url,
                    json: """
                    {"code":0,"message":"0","data":{"url":"https://passport.bilibili.com/h5-app/passport/login/scan?navhide=1&auth_code=TEST_AUTH_CODE","auth_code":"TEST_AUTH_CODE"}}
                    """
                )
            }

            if url.path.contains("/qrcode/poll") {
                #expect(request.value(forHTTPHeaderField: "Cookie") == nil)
                let query = url.query ?? ""
                #expect(query.contains("auth_code=TEST_AUTH_CODE"))
                #expect(query.contains("sign="))

                let currentStep = pollIndexLock.withLock { () -> Int in
                    let value = pollStep
                    pollStep += 1
                    return value
                }

                switch currentStep {
                case 0:
                    return makeJSONResponse(
                        url: url,
                        json: #"{"code":86039,"message":"二维码尚未确认"}"#
                    )
                case 1:
                    return makeJSONResponse(
                        url: url,
                        json: #"{"code":86090,"message":"二维码已扫码未确认"}"#
                    )
                case 2:
                    return makeJSONResponse(
                        url: url,
                        json: """
                        {
                          "code": 0,
                          "message": "0",
                          "data": {
                            "access_token": "tok_access_123",
                            "refresh_token": "tok_refresh_456",
                            "token_info": {
                              "mid": 987654,
                              "access_token": "tok_access_123",
                              "refresh_token": "tok_refresh_456"
                            },
                            "cookie_info": {
                              "cookies": [
                                {"name": "SESSDATA", "value": "sess_confirmed"},
                                {"name": "bili_jct", "value": "jct_confirmed"},
                                {"name": "DedeUserID", "value": "987654"}
                              ]
                            }
                          }
                        }
                        """
                    )
                default:
                    return makeJSONResponse(
                        url: url,
                        json: #"{"code":86038,"message":"二维码已失效"}"#
                    )
                }
            }

            throw URLError(.unsupportedURL)
        }

        let qr = try await authService.getQRCode(timestamp: 1_702_200_000)
        #expect(qr.authCode == "TEST_AUTH_CODE")
        #expect(qr.url.contains("TEST_AUTH_CODE"))

        let status1 = try await authService.pollQRCode(authCode: qr.authCode, timestamp: 1_702_200_001)
        #expect(status1 == .waiting)

        let status2 = try await authService.pollQRCode(authCode: qr.authCode, timestamp: 1_702_200_002)
        #expect(status2 == .scanned)

        let status3 = try await authService.pollQRCode(authCode: qr.authCode, timestamp: 1_702_200_003)
        guard case let .confirmed(creds) = status3 else {
            Issue.record("Expected .confirmed status on third poll")
            return
        }
        #expect(creds.mid == 987654)
        #expect(creds.accessKey == "tok_access_123")
        #expect(creds.refreshToken == "tok_refresh_456")
        #expect(creds.cookies["SESSDATA"] == "sess_confirmed")
        #expect(creds.csrf == "jct_confirmed")

        let persisted = try await store.load(for: .main)
        #expect(persisted == creds)

        let status4 = try await authService.pollQRCode(authCode: qr.authCode, timestamp: 1_702_200_004)
        #expect(status4 == .expired)
    }

    @Test("BiliEnvelope decodes non-zero API errors and HTTP status errors")
    func envelopeAndHTTPErrorDecoding() async throws {
        let client = makeMockClient()
        let testURL = URL(string: "\(BiliHost.api)/x/web-interface/view")!

        defer { MockURLProtocol.setHandler(nil) }

        MockURLProtocol.setHandler { request, _ in
            makeJSONResponse(
                url: request.url!,
                json: #"{"code":-404,"message":"啥都木有"}"#
            )
        }

        await #expect(throws: BiliAPIError.apiError(code: -404, message: "啥都木有")) {
            let _: EmptyResponseData = try await client.request(url: testURL, role: .anonymous)
        }

        MockURLProtocol.setHandler { request, _ in
            makeJSONResponse(
                url: request.url!,
                statusCode: 503,
                json: #"{"code":0,"message":"service unavailable"}"#
            )
        }

        await #expect(throws: BiliAPIError.httpStatus(503)) {
            let _: EmptyResponseData = try await client.request(url: testURL, role: .anonymous)
        }
    }

    @Test("Nav refreshes WbiSigner, Set-Cookie updates store, spi/buvidActive run once, and logout clears Keychain")
    func navWbiRefreshSpiBuvidActiveAndLogout() async throws {
        let store = InMemoryCredentialStore()
        try await store.save(
            BiliCredentials(
                mid: 777,
                accessKey: "ak_777",
                cookies: [
                    "SESSDATA": "sess_777",
                    "bili_jct": "csrf_777",
                    "DedeUserID": "777",
                ]
            ),
            for: .main
        )

        let client = makeMockClient(store: store)
        let authService = AuthService(client: client)

        let countLock = NSLock()
        nonisolated(unsafe) var spiCalls = 0
        nonisolated(unsafe) var activeCalls = 0
        nonisolated(unsafe) var logoutBodyCaptured = ""

        defer { MockURLProtocol.setHandler(nil) }
        MockURLProtocol.setHandler { request, bodyData in
            guard let url = request.url else { throw URLError(.badURL) }

            if url.path == "/x/frontend/finger/spi" {
                countLock.withLock { spiCalls += 1 }
                return makeJSONResponse(
                    url: url,
                    json: #"{"code":0,"message":"0","data":{"b_3":"BUVID3_ANON","b_4":"BUVID4_ANON"}}"#
                )
            }

            if url.path == "/x/web-interface/nav" {
                return makeJSONResponse(
                    url: url,
                    headers: ["Set-Cookie": "sid=updated_sid_value; Path=/"],
                    json: """
                    {
                      "code": 0,
                      "message": "0",
                      "data": {
                        "isLogin": true,
                        "mid": 777,
                        "uname": "BiliTester",
                        "face": "https://i0.hdslb.com/face.jpg",
                        "vipStatus": 1,
                        "wbi_img": {
                          "img_url": "https://i0.hdslb.com/bfs/wbi/7cd084941338484aae1ad9425b84077c.png",
                          "sub_url": "https://i0.hdslb.com/bfs/wbi/4932caff0ff746eab6f01bf08b70ac45.png"
                        }
                      }
                    }
                    """
                )
            }

            if url.path == "/x/internal/gaia-gateway/ExClimbWuzhi" {
                countLock.withLock { activeCalls += 1 }
                return makeJSONResponse(url: url, json: #"{"code":0,"message":"0","data":{}}"#)
            }

            if url.path == "/login/exit/v2" {
                let captured = bodyData.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                countLock.withLock { logoutBodyCaptured = captured }
                return makeJSONResponse(url: url, json: #"{"code":0,"status":true,"data":{}}"#)
            }

            throw URLError(.unsupportedURL)
        }

        // Anonymous spi fingerprint runs once and caches in store
        let fp1 = try await client.router.ensureAnonymousFingerprint(using: client)
        let fp2 = try await client.router.ensureAnonymousFingerprint(using: client)
        #expect(fp1 == AnonymousFingerprint(buvid3: "BUVID3_ANON", buvid4: "BUVID4_ANON"))
        #expect(fp2 == fp1)
        #expect(countLock.withLock { spiCalls } == 1)

        // Nav refreshes WbiSigner and captures Set-Cookie
        let nav = try await authService.fetchNavUserInfo(role: .main)
        #expect(nav.isLogin)
        #expect(nav.mid == 777)
        #expect(nav.uname == "BiliTester")
        #expect(nav.vipStatus == 1)
        #expect(await client.wbiSigner.currentMixinKey() == "ea1db124af3c7062474693fa704f4ff8")

        let updatedCreds = try await store.load(for: .main)
        #expect(updatedCreds?.cookies["sid"] == "updated_sid_value")

        // buvidActive runs strictly once per logged-in session
        let firstActivation = try await client.router.activateBuvidIfNeeded(for: .main, using: client)
        let secondActivation = try await client.router.activateBuvidIfNeeded(for: .main, using: client)
        #expect(firstActivation == true)
        #expect(secondActivation == false)
        #expect(countLock.withLock { activeCalls } == 1)

        // Logout posts biliCSRF and wipes store
        try await authService.logout(role: .main)
        #expect(countLock.withLock { logoutBodyCaptured } == "biliCSRF=csrf_777")
        #expect(try await store.load(for: .main) == nil)
    }

    @Test("Multi-account pool supports independent per-role binding, explicit anonymous override, and Set-Cookie guard")
    func multiAccountPoolAndRoleIsolation() async throws {
        let store = InMemoryCredentialStore()
        let router = AccountRouter(credentialStore: store)

        let mainCreds = BiliCredentials(
            mid: 1001,
            accessKey: "ak_main",
            cookies: ["SESSDATA": "sess_main", "bili_jct": "jct_main", "DedeUserID": "1001"]
        )
        let rcmdCreds = BiliCredentials(
            mid: 2002,
            accessKey: "ak_rcmd",
            cookies: ["SESSDATA": "sess_rcmd", "bili_jct": "jct_rcmd", "DedeUserID": "2002"]
        )
        let videoCreds = BiliCredentials(
            mid: 3003,
            accessKey: "ak_video",
            cookies: ["SESSDATA": "sess_video", "bili_jct": "jct_video", "DedeUserID": "3003"]
        )

        try await router.saveCredentials(mainCreds, for: .main)
        try await router.saveAccountToPool(rcmdCreds)
        try await router.saveAccountToPool(videoCreds)

        let pool = try await router.accountPool()
        #expect(pool.map(\.mid) == [1001, 2002, 3003])

        // Bind independent accounts to recommend & video, and explicit anonymous to heartbeat
        try await router.assignAccount(mid: 2002, to: .recommend)
        try await router.assignAccount(mid: 3003, to: .video)
        try await router.setRoleAnonymous(.heartbeat)

        let testURL = URL(string: "\(BiliHost.api)/x/web-interface/nav")!
        let mainReq = try await router.prepareRequest(url: testURL, role: .main)
        let rcmdReq = try await router.prepareRequest(url: testURL, role: .recommend)
        let videoReq = try await router.prepareRequest(url: testURL, role: .video)
        let hbNavReq = try await router.prepareRequest(url: testURL, role: .heartbeat)

        #expect((mainReq.value(forHTTPHeaderField: "Cookie") ?? "").contains("SESSDATA=sess_main"))
        #expect((rcmdReq.value(forHTTPHeaderField: "Cookie") ?? "").contains("SESSDATA=sess_rcmd"))
        #expect((videoReq.value(forHTTPHeaderField: "Cookie") ?? "").contains("SESSDATA=sess_video"))
        // Explicit anonymous override must NOT fall back to main account
        #expect(!(hbNavReq.value(forHTTPHeaderField: "Cookie") ?? "").contains("SESSDATA="))

        // Heartbeat report must throw unauthenticated in anonymous mode
        let heartbeatURL = URL(string: "\(BiliHost.api)/x/click-interface/web/heartbeat")!
        await #expect(throws: BiliAPIError.unauthenticated) {
            _ = try await router.prepareRequest(url: heartbeatURL, method: .post, role: .heartbeat)
        }

        // Set-Cookie response on anonymous-override role must NOT clobber its anonymous override status
        let fakeResponse = HTTPURLResponse(
            url: testURL,
            statusCode: 200,
            httpVersion: "HTTP/1.1",
            headerFields: ["Set-Cookie": "b_nut=999999; Path=/"]
        )!
        try await router.captureSetCookies(from: fakeResponse, for: .heartbeat)
        #expect(try await router.credentials(for: .heartbeat)?.isAnonymousOverride == true)

        // Switching recommend to followMain clears its direct override and falls back to main
        try await router.setRoleFollowMain(.recommend)
        try await router.captureSetCookies(from: fakeResponse, for: .recommend)
        #expect(try await router.credentials(for: .recommend) == nil)
        let rcmdFollowReq = try await router.prepareRequest(url: testURL, role: .recommend)
        #expect((rcmdFollowReq.value(forHTTPHeaderField: "Cookie") ?? "").contains("SESSDATA=sess_main"))
    }
}
