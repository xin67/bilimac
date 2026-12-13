import Foundation
import Testing
import BiliAPI

private final class M8MockURLProtocol: URLProtocol, @unchecked Sendable {
    typealias Handler = @Sendable (URLRequest, Data?) throws -> (HTTPURLResponse, Data)

    private static let lock = NSLock()
    nonisolated(unsafe) private static var handler: Handler?

    static func setHandler(_ newHandler: Handler?) {
        lock.withLock { handler = newHandler }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let current = Self.lock.withLock { Self.handler }
        guard let current else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }

        let bodyData = Self.readBody(from: request)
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

    private static func readBody(from request: URLRequest) -> Data? {
        if let body = request.httpBody {
            return body
        }
        guard let stream = request.httpBodyStream else {
            return nil
        }
        stream.open()
        defer { stream.close() }
        var output = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            output.append(buffer, count: count)
        }
        return output
    }
}

private func makeM8Client(
    loggedIn: Bool = true,
    csrf: String = "csrf_m8_token"
) async throws -> BiliClient {
    let store = InMemoryCredentialStore()
    if loggedIn {
        var cookies: [String: String] = [
            "SESSDATA": "sess_m8_test",
            "DedeUserID": "202608",
        ]
        if !csrf.isEmpty {
            cookies["bili_jct"] = csrf
        }
        try await store.save(
            BiliCredentials(
                mid: 202_608,
                accessKey: "ak_m8",
                refreshToken: "rt_m8",
                cookies: cookies
            ),
            for: .main
        )
    }

    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [M8MockURLProtocol.self]
    let signer = WbiSigner()
    await signer.updateKeys(
        imgKey: "7cd084941338484aae1ad9425b84077c",
        subKey: "4932caff0ff746eab6f01bf08b70ac45"
    )
    return BiliClient(credentialStore: store, wbiSigner: signer, sessionConfiguration: config)
}

private func makeM8JSONResponse(url: URL, statusCode: Int = 200, json: String) -> (HTTPURLResponse, Data) {
    let response = HTTPURLResponse(
        url: url,
        statusCode: statusCode,
        httpVersion: "HTTP/2",
        headerFields: ["Content-Type": "application/json"]
    )!
    return (response, Data(json.utf8))
}

@Suite("M8 Search, Library Management, and Live Services", .serialized)
struct SearchLibraryLiveM8Tests {
    // MARK: - SearchService

    @Test("SearchService.fetchTrending parses WBI square trending list, normalizes icon URLs, and skips empty keywords")
    func searchTrendingParsing() async throws {
        let client = try await makeM8Client()
        let service = SearchService(client: client)

        defer { M8MockURLProtocol.setHandler(nil) }
        M8MockURLProtocol.setHandler { request, _ in
            let url = request.url!
            let query = url.query ?? ""
            #expect(url.path == "/x/web-interface/wbi/search/square")
            #expect(query.contains("limit=8"))
            #expect(query.contains("platform=web"))
            #expect(query.contains("w_rid="))

            return makeM8JSONResponse(
                url: url,
                json: """
                {
                  "code": 0,
                  "message": "0",
                  "data": {
                    "trending": {
                      "list": [
                        {
                          "keyword": "Swift 6 并发",
                          "show_name": "Swift 6 严格并发实战",
                          "icon": "//i0.hdslb.com/bfs/activity-plat/hot.png",
                          "position": 1
                        },
                        {
                          "keyword": "   ",
                          "show_name": "无效空词",
                          "position": 2
                        },
                        {
                          "keyword": "macOS 原生开发",
                          "show_name": "",
                          "icon": "http://i0.hdslb.com/bfs/activity-plat/new.png"
                        }
                      ]
                    }
                  }
                }
                """
            )
        }

        let items = try await service.fetchTrending(limit: 8)
        #expect(items.count == 2)

        #expect(items[0].keyword == "Swift 6 并发")
        #expect(items[0].showName == "Swift 6 严格并发实战")
        #expect(items[0].icon == "https://i0.hdslb.com/bfs/activity-plat/hot.png")
        #expect(items[0].position == 1)

        #expect(items[1].keyword == "macOS 原生开发")
        #expect(items[1].showName == "macOS 原生开发")
        #expect(items[1].icon == "https://i0.hdslb.com/bfs/activity-plat/new.png")
        #expect(items[1].position == 3)
    }

    @Test("SearchService.searchUsers decodes UP items, strips HTML tags, maps toSpaceRoute, and blocks v_voucher")
    func searchUsersParsingSpaceRouteAndVoucher() async throws {
        let client = try await makeM8Client()
        let service = SearchService(client: client)

        defer { M8MockURLProtocol.setHandler(nil) }
        M8MockURLProtocol.setHandler { request, _ in
            let url = request.url!
            let query = url.query ?? ""
            #expect(url.path == "/x/web-interface/wbi/search/type")
            #expect(query.contains("search_type=bili_user"))
            #expect(query.contains("page=2"))
            #expect(query.contains("page_size=20"))
            #expect(query.contains("platform=pc"))
            #expect(query.contains("web_location=1430654"))
            #expect(query.contains("w_rid="))

            return makeM8JSONResponse(
                url: url,
                json: """
                {
                  "code": 0,
                  "message": "0",
                  "data": {
                    "page": 2,
                    "pagesize": 20,
                    "numResults": 42,
                    "numPages": 3,
                    "result": [
                      {
                        "mid": 946974,
                        "uname": "<em class=\\"keyword\\">影视</em>飓风",
                        "upic": "//i1.hdslb.com/bfs/face/mediastorm.jpg",
                        "usign": "无限进步",
                        "fans": 10500000,
                        "videos": 620,
                        "level": 6,
                        "is_live": 1,
                        "room_id": 225588,
                        "official_verify": {"desc": "bilibili 知名科技UP主"}
                      },
                      {
                        "mid": 0,
                        "uname": "无效用户"
                      }
                    ]
                  }
                }
                """
            )
        }

        let userPage = try await service.searchUsers(keyword: "影视", page: 2)
        #expect(userPage.page == 2)
        #expect(userPage.pageSize == 20)
        #expect(userPage.numResults == 42)
        #expect(userPage.numPages == 3)
        #expect(userPage.items.count == 1)

        let up = userPage.items[0]
        #expect(up.mid == 946_974)
        #expect(up.uname == "影视飓风")
        #expect(up.upic == "https://i1.hdslb.com/bfs/face/mediastorm.jpg")
        #expect(up.usign == "无限进步")
        #expect(up.fans == 10_500_000)
        #expect(up.videos == 620)
        #expect(up.level == 6)
        #expect(up.officialVerifyDesc == "bilibili 知名科技UP主")
        #expect(up.isLive == true)
        #expect(up.roomId == 225_588)

        let route = up.toSpaceRoute()
        #expect(route == UserSpaceRoute(
            mid: 946_974,
            name: "影视飓风",
            face: "https://i1.hdslb.com/bfs/face/mediastorm.jpg"
        ))

        // v_voucher risk control check -> strictly throws -352
        M8MockURLProtocol.setHandler { request, _ in
            makeM8JSONResponse(
                url: request.url!,
                json: #"{"code":0,"message":"0","data":{"v_voucher":"voucher_m8_risk","result":[]}}"#
            )
        }

        await #expect(throws: BiliAPIError.apiError(code: -352, message: "触发风控验证")) {
            _ = try await service.searchUsers(keyword: "影视")
        }
    }

    // MARK: - LibraryService

    @Test("LibraryService.deleteHistory sends kid=archive_<aid> and CSRF, and throws unauthenticated when logged out")
    func libraryDeleteHistory() async throws {
        let client = try await makeM8Client(loggedIn: true, csrf: "csrf_hist_999")
        let service = LibraryService(client: client)

        let bodyLock = NSLock()
        nonisolated(unsafe) var capturedBody = ""
        nonisolated(unsafe) var capturedContentType = ""

        defer { M8MockURLProtocol.setHandler(nil) }
        M8MockURLProtocol.setHandler { request, bodyData in
            let url = request.url!
            #expect(url.path == "/x/v2/history/delete")
            #expect(request.httpMethod == "POST")
            let bodyText = bodyData.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            let contentType = request.value(forHTTPHeaderField: "Content-Type") ?? ""
            bodyLock.withLock {
                capturedBody = bodyText
                capturedContentType = contentType
            }
            return makeM8JSONResponse(url: url, json: #"{"code":0,"message":"0","data":{}}"#)
        }

        try await service.deleteHistory(aid: 112_233_445)
        let body = bodyLock.withLock { capturedBody }
        let contentType = bodyLock.withLock { capturedContentType }
        #expect(contentType == "application/x-www-form-urlencoded")
        #expect(body.contains("kid=archive_112233445"))
        #expect(body.contains("csrf=csrf_hist_999"))

        // Unauthenticated (no credentials) -> strictly throws .unauthenticated without hitting network
        M8MockURLProtocol.setHandler { _, _ in
            Issue.record("Unauthenticated deleteHistory must not send network request")
            throw URLError(.cancelled)
        }
        let anonClient = try await makeM8Client(loggedIn: false)
        let anonService = LibraryService(client: anonClient)
        await #expect(throws: BiliAPIError.unauthenticated) {
            try await anonService.deleteHistory(aid: 112_233_445)
        }

        // Logged-in cookie missing CSRF -> strictly throws .unauthenticated
        let noCsrfClient = try await makeM8Client(loggedIn: true, csrf: "")
        let noCsrfService = LibraryService(client: noCsrfClient)
        await #expect(throws: BiliAPIError.unauthenticated) {
            try await noCsrfService.deleteHistory(aid: 112_233_445)
        }
    }

    @Test("LibraryService.deleteFromWatchLater sends aid and CSRF, and throws unauthenticated when logged out")
    func libraryDeleteFromWatchLater() async throws {
        let client = try await makeM8Client(loggedIn: true, csrf: "csrf_wl_777")
        let service = LibraryService(client: client)

        let bodyLock = NSLock()
        nonisolated(unsafe) var capturedBody = ""
        nonisolated(unsafe) var capturedContentType = ""

        defer { M8MockURLProtocol.setHandler(nil) }
        M8MockURLProtocol.setHandler { request, bodyData in
            let url = request.url!
            #expect(url.path == "/x/v2/history/toview/del")
            #expect(request.httpMethod == "POST")
            let bodyText = bodyData.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            let contentType = request.value(forHTTPHeaderField: "Content-Type") ?? ""
            bodyLock.withLock {
                capturedBody = bodyText
                capturedContentType = contentType
            }
            return makeM8JSONResponse(url: url, json: #"{"code":0,"message":"0","data":{}}"#)
        }

        try await service.deleteFromWatchLater(aid: 998_877_665)
        let body = bodyLock.withLock { capturedBody }
        let contentType = bodyLock.withLock { capturedContentType }
        #expect(contentType == "application/x-www-form-urlencoded")
        #expect(body.contains("aid=998877665"))
        #expect(body.contains("csrf=csrf_wl_777"))

        // Unauthenticated (no credentials) -> strictly throws .unauthenticated without hitting network
        M8MockURLProtocol.setHandler { _, _ in
            Issue.record("Unauthenticated deleteFromWatchLater must not send network request")
            throw URLError(.cancelled)
        }
        let anonClient = try await makeM8Client(loggedIn: false)
        let anonService = LibraryService(client: anonClient)
        await #expect(throws: BiliAPIError.unauthenticated) {
            try await anonService.deleteFromWatchLater(aid: 998_877_665)
        }

        // Logged-in cookie missing CSRF -> strictly throws .unauthenticated
        let noCsrfClient = try await makeM8Client(loggedIn: true, csrf: "")
        let noCsrfService = LibraryService(client: noCsrfClient)
        await #expect(throws: BiliAPIError.unauthenticated) {
            try await noCsrfService.deleteFromWatchLater(aid: 998_877_665)
        }
    }

    // MARK: - LiveService

    @Test("LiveService.fetchRecommendRooms supports WBI user recommend and area-filtered list with cover fallbacks")
    func liveFetchRecommendRooms() async throws {
        let client = try await makeM8Client()
        let service = LiveService(client: client)

        defer { M8MockURLProtocol.setHandler(nil) }
        M8MockURLProtocol.setHandler { request, _ in
            let url = request.url!
            let query = url.query ?? ""
            #expect(url.host == "api.live.bilibili.com")
            #expect(query.contains("platform=web"))
            #expect(query.contains("w_rid="))

            if url.path == "/xlive/web-interface/v1/second/getUserRecommend" {
                #expect(query.contains("page=1"))
                #expect(query.contains("page_size=24"))
                return makeM8JSONResponse(
                    url: url,
                    json: """
                    {
                      "code": 0,
                      "message": "0",
                      "data": {
                        "list": [
                          {
                            "roomid": 22908869,
                            "uid": 2071691173,
                            "title": "默认推荐直播间",
                            "uname": "赛事官方",
                            "face": "//i0.hdslb.com/bfs/face/rec.jpg",
                            "system_cover": "http://i0.hdslb.com/bfs/live/sys.jpg",
                            "area_name": "游戏赛事",
                            "parent_name": "赛事",
                            "online": 99000
                          }
                        ]
                      }
                    }
                    """
                )
            }

            #expect(url.path == "/xlive/web-interface/v1/second/getListByArea")
            #expect(query.contains("parent_area_id=2"))
            #expect(query.contains("area_id=86"))
            #expect(query.contains("sort_type=online"))
            #expect(query.contains("page=1"))
            #expect(query.contains("page_size=24"))

            return makeM8JSONResponse(
                url: url,
                json: """
                {
                  "code": 0,
                  "message": "0",
                  "data": {
                    "list": [
                      {
                        "roomid": 21452505,
                        "uid": 10086,
                        "title": "SwiftUI 深夜写代码",
                        "uname": "苹果开发主播",
                        "face": "//i0.hdslb.com/bfs/face/live1.jpg",
                        "cover": "http://i0.hdslb.com/bfs/live/cover1.jpg",
                        "area_name": "编程",
                        "parent_name": "知识",
                        "online": 18234
                      },
                      {
                        "roomid": 334455,
                        "uid": 10087,
                        "uname": "备选封面主播",
                        "user_cover": "//i0.hdslb.com/bfs/live/user_cover2.jpg",
                        "area_name": "聊天电台",
                        "parent_name": "娱乐",
                        "online": 620
                      },
                      {
                        "roomid": 0,
                        "title": "应被过滤的无效房间"
                      }
                    ]
                  }
                }
                """
            )
        }

        let defaultRooms = try await service.fetchRecommendRooms(page: 1, pageSize: 24)
        #expect(defaultRooms.count == 1)
        #expect(defaultRooms[0].roomId == 22_908_869)
        #expect(defaultRooms[0].cover == "https://i0.hdslb.com/bfs/live/sys.jpg")

        let rooms = try await service.fetchRecommendRooms(parentAreaId: 2, areaId: 86, page: 1, pageSize: 24)
        #expect(rooms.count == 2)

        #expect(rooms[0].roomId == 21_452_505)
        #expect(rooms[0].uid == 10_086)
        #expect(rooms[0].title == "SwiftUI 深夜写代码")
        #expect(rooms[0].uname == "苹果开发主播")
        #expect(rooms[0].face == "https://i0.hdslb.com/bfs/face/live1.jpg")
        #expect(rooms[0].cover == "https://i0.hdslb.com/bfs/live/cover1.jpg")
        #expect(rooms[0].areaName == "编程")
        #expect(rooms[0].parentAreaName == "知识")
        #expect(rooms[0].online == 18_234)

        #expect(rooms[1].roomId == 334_455)
        #expect(rooms[1].title == "直播间 334455")
        #expect(rooms[1].cover == "https://i0.hdslb.com/bfs/live/user_cover2.jpg")
    }

    @Test("LiveService.fetchRoomDetail parses room & anchor info and rejects invalid roomId")
    func liveFetchRoomDetail() async throws {
        let client = try await makeM8Client()
        let service = LiveService(client: client)

        await #expect(throws: BiliAPIError.apiError(code: -400, message: "无效的直播间号")) {
            _ = try await service.fetchRoomDetail(roomId: 0)
        }

        defer { M8MockURLProtocol.setHandler(nil) }
        M8MockURLProtocol.setHandler { request, _ in
            let url = request.url!
            let query = url.query ?? ""
            #expect(url.host == "api.live.bilibili.com")
            #expect(url.path == "/xlive/web-room/v1/index/getInfoByRoom")
            #expect(query.contains("room_id=21452505"))
            #expect(query.contains("w_rid="))

            return makeM8JSONResponse(
                url: url,
                json: """
                {
                  "code": 0,
                  "message": "0",
                  "data": {
                    "room_info": {
                      "room_id": 21452505,
                      "short_id": 666,
                      "uid": 946974,
                      "title": "新品实测直播",
                      "area_name": "数码",
                      "parent_area_name": "知识",
                      "online": 95270,
                      "live_status": 1,
                      "keyframe": "//i0.hdslb.com/bfs/live/keyframe.jpg"
                    },
                    "anchor_info": {
                      "base_info": {
                        "uname": "影视飓风",
                        "face": "http://i0.hdslb.com/bfs/face/anchor.jpg"
                      }
                    }
                  }
                }
                """
            )
        }

        let detail = try await service.fetchRoomDetail(roomId: 21_452_505)
        #expect(detail.roomId == 21_452_505)
        #expect(detail.shortId == 666)
        #expect(detail.uid == 946_974)
        #expect(detail.title == "新品实测直播")
        #expect(detail.areaName == "数码")
        #expect(detail.parentAreaName == "知识")
        #expect(detail.online == 95_270)
        #expect(detail.liveStatus == 1)
        #expect(detail.isLive == true)
        #expect(detail.cover == "https://i0.hdslb.com/bfs/live/keyframe.jpg")
        #expect(detail.uname == "影视飓风")
        #expect(detail.face == "https://i0.hdslb.com/bfs/face/anchor.jpg")
    }

    @Test("LiveService.fetchRoomPlayInfo prioritizes http_hls + fmp4/ts + avc streams and maps quality options")
    func liveFetchRoomPlayInfoPriorityAndQuality() async throws {
        let client = try await makeM8Client()
        let service = LiveService(client: client)

        await #expect(throws: BiliAPIError.apiError(code: -400, message: "无效的直播间号")) {
            _ = try await service.fetchRoomPlayInfo(roomId: -1)
        }

        defer { M8MockURLProtocol.setHandler(nil) }
        M8MockURLProtocol.setHandler { request, _ in
            let url = request.url!
            let params = Dictionary(
                (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? [])
                    .map { ($0.name, $0.value ?? "") },
                uniquingKeysWith: { first, _ in first }
            )
            #expect(url.host == "api.live.bilibili.com")
            #expect(url.path == "/xlive/web-room/v2/index/getRoomPlayInfo")
            #expect(params["room_id"] == "21452505")
            #expect(params["protocol"] == "0,1")
            #expect(params["format"] == "0,1,2")
            #expect(params["codec"] == "0,1")
            #expect(params["qn"] == "10000")

            // Deliberately unsorted protocols/formats/codecs to verify sorting priority:
            // http_hls > http_stream; fmp4 > ts > flv; avc > hevc.
            return makeM8JSONResponse(
                url: url,
                json: """
                {
                  "code": 0,
                  "message": "0",
                  "data": {
                    "room_id": 21452505,
                    "live_status": 1,
                    "playurl_info": {
                      "playurl": {
                        "g_qn_desc": [
                          {"qn": 10000, "desc": "原画"},
                          {"qn": 10000, "desc": "重复原画不崩溃"},
                          {"qn": 400, "desc": "蓝光"},
                          {"qn": 250, "desc": "超清"},
                          {"qn": 150, "desc": "高清"}
                        ],
                        "stream": [
                          {
                            "protocol_name": "http_stream",
                            "format": [
                              {
                                "format_name": "flv",
                                "codec": [
                                  {
                                    "codec_name": "avc",
                                    "current_qn": 400,
                                    "accept_qn": [400, 150],
                                    "base_url": "/live-bvc/flv_avc.flv",
                                    "url_info": [
                                      {"host": "https://flv.example.com", "extra": "?token=flv1"}
                                    ]
                                  }
                                ]
                              }
                            ]
                          },
                          {
                            "protocol_name": "http_hls",
                            "format": [
                              {
                                "format_name": "ts",
                                "codec": [
                                  {
                                    "codec_name": "hevc",
                                    "current_qn": 10000,
                                    "accept_qn": [10000, 400],
                                    "base_url": "/live-bvc/hls_ts_hevc.m3u8",
                                    "url_info": [
                                      {"host": "https://hls.example.com", "extra": "?token=ts_hevc"}
                                    ]
                                  },
                                  {
                                    "codec_name": "avc",
                                    "current_qn": 10000,
                                    "accept_qn": [10000, 400],
                                    "base_url": "/live-bvc/hls_ts_avc.m3u8",
                                    "url_info": [
                                      {"host": "https://hls.example.com", "extra": "?token=ts_avc"}
                                    ]
                                  }
                                ]
                              },
                              {
                                "format_name": "fmp4",
                                "codec": [
                                  {
                                    "codec_name": "hevc",
                                    "current_qn": 10000,
                                    "accept_qn": [10000, 400, 250, 999],
                                    "base_url": "/live-bvc/hls_fmp4_hevc.m3u8",
                                    "url_info": [
                                      {"host": "https://hls.example.com", "extra": "?token=fmp4_hevc"}
                                    ]
                                  },
                                  {
                                    "codec_name": "avc",
                                    "current_qn": 10000,
                                    "accept_qn": [10000, 400, 250, 999],
                                    "base_url": "/live-bvc/hls_fmp4_avc.m3u8",
                                    "url_info": [
                                      {"host": "https://hls.example.com", "extra": "?token=fmp4_avc_1"},
                                      {"host": "https://hls.example.com", "extra": "?token=fmp4_avc_1"},
                                      {"host": "https://hls-backup.example.com", "extra": "?token=fmp4_avc_2"}
                                    ]
                                  }
                                ]
                              }
                            ]
                          }
                        ]
                      }
                    }
                  }
                }
                """
            )
        }

        let playInfo = try await service.fetchRoomPlayInfo(roomId: 21_452_505, qn: 10000)
        #expect(playInfo.roomId == 21_452_505)
        #expect(playInfo.liveStatus == 1)
        #expect(playInfo.isLive == true)
        #expect(playInfo.currentQn == 10_000)

        // Exact priority ordering & URL deduplication:
        // 1-2: http_hls + fmp4 + avc (primary + backup, duplicate removed)
        // 3:   http_hls + fmp4 + hevc
        // 4:   http_hls + ts + avc
        // 5:   http_hls + ts + hevc
        // 6:   http_stream + flv + avc
        #expect(playInfo.streamURLs.map(\.absoluteString) == [
            "https://hls.example.com/live-bvc/hls_fmp4_avc.m3u8?token=fmp4_avc_1",
            "https://hls-backup.example.com/live-bvc/hls_fmp4_avc.m3u8?token=fmp4_avc_2",
            "https://hls.example.com/live-bvc/hls_fmp4_hevc.m3u8?token=fmp4_hevc",
            "https://hls.example.com/live-bvc/hls_ts_avc.m3u8?token=ts_avc",
            "https://hls.example.com/live-bvc/hls_ts_hevc.m3u8?token=ts_hevc",
            "https://flv.example.com/live-bvc/flv_avc.flv?token=flv1",
        ])

        // Quality list mapped from accept_qn + g_qn_desc with fallback label for unknown qn
        #expect(playInfo.qualityOptions == [
            LiveQualityOption(qn: 10_000, label: "原画"),
            LiveQualityOption(qn: 400, label: "蓝光"),
            LiveQualityOption(qn: 250, label: "超清"),
            LiveQualityOption(qn: 999, label: "画质 999"),
        ])

        // Verify ts fallback when fmp4 is absent & fallback quality mapping when accept_qn is empty
        M8MockURLProtocol.setHandler { request, _ in
            makeM8JSONResponse(
                url: request.url!,
                json: """
                {
                  "code": 0,
                  "message": "0",
                  "data": {
                    "room_id": 21452505,
                    "live_status": 1,
                    "playurl_info": {
                      "playurl": {
                        "g_qn_desc": [
                          {"qn": 400, "desc": "蓝光"},
                          {"qn": 150, "desc": "高清"}
                        ],
                        "stream": [
                          {
                            "protocol_name": "http_stream",
                            "format": [
                              {
                                "format_name": "flv",
                                "codec": [
                                  {
                                    "codec_name": "avc",
                                    "base_url": "/live-bvc/only_flv.flv",
                                    "url_info": [{"host": "https://flv.example.com", "extra": ""}]
                                  }
                                ]
                              }
                            ]
                          },
                          {
                            "protocol_name": "http_hls",
                            "format": [
                              {
                                "format_name": "ts",
                                "codec": [
                                  {
                                    "codec_name": "hevc",
                                    "current_qn": 400,
                                    "base_url": "/live-bvc/ts_hevc.m3u8",
                                    "url_info": [{"host": "https://hls.example.com", "extra": ""}]
                                  },
                                  {
                                    "codec_name": "avc",
                                    "current_qn": 400,
                                    "base_url": "/live-bvc/ts_avc.m3u8",
                                    "url_info": [{"host": "https://hls.example.com", "extra": ""}]
                                  }
                                ]
                              }
                            ]
                          }
                        ]
                      }
                    }
                  }
                }
                """
            )
        }

        let tsFallback = try await service.fetchRoomPlayInfo(roomId: 21_452_505, qn: 400)
        #expect(tsFallback.currentQn == 400)
        #expect(tsFallback.streamURLs.first?.absoluteString == "https://hls.example.com/live-bvc/ts_avc.m3u8")
        #expect(tsFallback.qualityOptions == [
            LiveQualityOption(qn: 400, label: "蓝光"),
            LiveQualityOption(qn: 150, label: "高清"),
        ])
    }
}
