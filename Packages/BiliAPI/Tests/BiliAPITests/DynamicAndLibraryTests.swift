import Foundation
import Testing
import BiliAPI

private final class M4MockURLProtocol: URLProtocol, @unchecked Sendable {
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

private func makeM4Client(loggedIn: Bool = true) async throws -> BiliClient {
    let store = InMemoryCredentialStore()
    if loggedIn {
        try await store.save(
            BiliCredentials(
                mid: 202601,
                accessKey: "ak_m4",
                refreshToken: "rt_m4",
                cookies: [
                    "SESSDATA": "sess_m4_test",
                    "bili_jct": "csrf_m4_token",
                    "DedeUserID": "202601",
                ]
            ),
            for: .main
        )
    }

    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [M4MockURLProtocol.self]
    let signer = WbiSigner()
    await signer.updateKeys(
        imgKey: "7cd084941338484aae1ad9425b84077c",
        subKey: "4932caff0ff746eab6f01bf08b70ac45"
    )
    return BiliClient(credentialStore: store, wbiSigner: signer, sessionConfiguration: config)
}

private func makeM4JSONResponse(url: URL, json: String) -> (HTTPURLResponse, Data) {
    let response = HTTPURLResponse(
        url: url,
        statusCode: 200,
        httpVersion: "HTTP/2",
        headerFields: ["Content-Type": "application/json"]
    )!
    return (response, Data(json.utf8))
}

@Suite("M4 Dynamic, Library, and Video Interaction Services", .serialized)
struct DynamicAndLibraryTests {
    @Test("DynamicService.fetchFeed decodes video and draw dynamics with offset and hasMore")
    func dynamicServiceFeedDecoding() async throws {
        let client = try await makeM4Client()
        let service = DynamicService(client: client)

        defer { M4MockURLProtocol.setHandler(nil) }
        M4MockURLProtocol.setHandler { request, _ in
            let url = request.url!
            let query = url.query ?? ""
            #expect(url.path == "/x/polymer/web-dynamic/v1/feed/all")
            #expect(query.contains("type=all"))
            #expect(query.contains("offset=cursor_001"))
            #expect(query.contains("features="))

            return makeM4JSONResponse(
                url: url,
                json: """
                {
                  "code": 0,
                  "message": "0",
                  "data": {
                    "has_more": true,
                    "offset": "cursor_002",
                    "items": [
                      {
                        "id_str": "dyn_1001",
                        "type": "DYNAMIC_TYPE_AV",
                        "modules": {
                          "module_author": {
                            "mid": 888,
                            "name": "SwiftUP",
                            "face": "//i0.hdslb.com/up_face.jpg",
                            "pub_action": "投稿了视频",
                            "pub_time": "10分钟前"
                          },
                          "module_dynamic": {
                            "desc": {"text": "新视频上线啦"},
                            "major": {
                              "type": "MAJOR_TYPE_ARCHIVE",
                              "archive": {
                                "aid": "123456",
                                "bvid": "BV1dyn411c7mA",
                                "title": "macOS 多窗口实战",
                                "cover": "http://i0.hdslb.com/dyn_cover.jpg",
                                "duration_text": "08:30",
                                "stat": {"play": "2.5万", "danmaku": "320"}
                              }
                            }
                          }
                        }
                      },
                      {
                        "id_str": "dyn_1002",
                        "type": "DYNAMIC_TYPE_DRAW",
                        "modules": {
                          "module_author": {
                            "mid": 999,
                            "name": "DrawUP",
                            "face": "https://i0.hdslb.com/draw_face.jpg",
                            "pub_action": "发布了动态",
                            "pub_time": "1小时前"
                          },
                          "module_dynamic": {
                            "desc": {"text": "图文动态正文"},
                            "major": {
                              "type": "MAJOR_TYPE_DRAW",
                              "draw": {
                                "items": [
                                  {"src": "//i0.hdslb.com/draw_1.jpg"}
                                ]
                              }
                            }
                          }
                        }
                      }
                    ]
                  }
                }
                """
            )
        }

        let page = try await service.fetchFeed(type: .all, offset: "cursor_001")
        #expect(page.hasMore == true)
        #expect(page.offset == "cursor_002")
        #expect(page.items.count == 2)

        let videoDyn = page.items[0]
        #expect(videoDyn.idStr == "dyn_1001")
        #expect(videoDyn.type == "DYNAMIC_TYPE_AV")
        #expect(videoDyn.author.name == "SwiftUP")
        #expect(videoDyn.text == "新视频上线啦")
        let card = try #require(videoDyn.video)
        #expect(card.bvid == "BV1dyn411c7mA")
        #expect(card.aid == 123_456)
        #expect(card.duration == 510)
        #expect(card.stat.view == 25_000)

        let drawDyn = page.items[1]
        #expect(drawDyn.type == "DYNAMIC_TYPE_DRAW")
        #expect(drawDyn.text == "图文动态正文")
        #expect(drawDyn.video == nil)
        #expect(drawDyn.images == ["https://i0.hdslb.com/draw_1.jpg"])
    }

    @Test("LibraryService covers history cursor, WBI watch later, addToWatchLater CSRF, and favorites")
    func libraryServiceEndToEnd() async throws {
        let client = try await makeM4Client(loggedIn: true)
        let service = LibraryService(client: client)

        let bodyLock = NSLock()
        nonisolated(unsafe) var capturedWatchLaterBody = ""

        defer { M4MockURLProtocol.setHandler(nil) }
        M4MockURLProtocol.setHandler { request, bodyData in
            let url = request.url!
            let query = url.query ?? ""

            switch url.path {
            case "/x/web-interface/history/cursor":
                #expect(query.contains("type=archive"))
                #expect(query.contains("max=500"))
                #expect(query.contains("view_at=1702200000"))
                return makeM4JSONResponse(
                    url: url,
                    json: """
                    {
                      "code": 0,
                      "message": "0",
                      "data": {
                        "cursor": {"max": 400, "view_at": 1702190000},
                        "list": [
                          {
                            "title": "历史记录测试视频",
                            "cover": "//i0.hdslb.com/hist.jpg",
                            "author_name": "HistUP",
                            "author_mid": 111,
                            "author_face": "//i0.hdslb.com/hface.jpg",
                            "duration": 300,
                            "progress": 120,
                            "view_at": 1702195000,
                            "history": {"oid": 5001, "bvid": "BV1his411c7mB", "cid": 6001}
                          }
                        ]
                      }
                    }
                    """
                )

            case "/x/v2/history/toview/web":
                #expect(query.contains("viewed=0"))
                #expect(query.contains("asc=false"))
                #expect(query.contains("need_split=true"))
                #expect(query.contains("web_location=333.881"))
                #expect(query.contains("w_rid="))
                return makeM4JSONResponse(
                    url: url,
                    json: """
                    {
                      "code": 0,
                      "message": "0",
                      "data": {
                        "count": 1,
                        "list": [
                          {
                            "aid": 7001,
                            "bvid": "BV1wl411c7mC",
                            "cid": 8001,
                            "title": "稍后再看测试",
                            "pic": "https://i0.hdslb.com/wl.jpg",
                            "duration": 240,
                            "owner": {"mid": 222, "name": "WLUP", "face": "https://i0.hdslb.com/wlf.jpg"},
                            "stat": {"view": 3333}
                          }
                        ]
                      }
                    }
                    """
                )

            case "/x/v2/history/toview/add":
                #expect(request.httpMethod == "POST")
                let bodyText = bodyData.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                bodyLock.withLock { capturedWatchLaterBody = bodyText }
                return makeM4JSONResponse(url: url, json: #"{"code":0,"message":"0","data":{}}"#)

            case "/x/v3/fav/folder/created/list":
                #expect(query.contains("up_mid=202601"))
                return makeM4JSONResponse(
                    url: url,
                    json: """
                    {
                      "code": 0,
                      "message": "0",
                      "data": {
                        "list": [
                          {"id": 90001, "title": "默认收藏夹", "media_count": 42}
                        ]
                      }
                    }
                    """
                )

            case "/x/v3/fav/resource/list":
                #expect(query.contains("media_id=90001"))
                #expect(query.contains("order=mtime"))
                #expect(query.contains("platform=web"))
                return makeM4JSONResponse(
                    url: url,
                    json: """
                    {
                      "code": 0,
                      "message": "0",
                      "data": {
                        "has_more": true,
                        "medias": [
                          {
                            "id": 95001,
                            "bvid": "BV1fav411c7mD",
                            "title": "收藏视频测试",
                            "cover": "https://i0.hdslb.com/fav.jpg",
                            "duration": 180,
                            "pubtime": 1702100000,
                            "upper": {"mid": 333, "name": "FavUP", "face": "https://i0.hdslb.com/ff.jpg"},
                            "cnt_info": {"play": 9900, "danmaku": 88, "reply": 12, "collect": 345}
                          }
                        ]
                      }
                    }
                    """
                )

            default:
                throw URLError(.unsupportedURL)
            }
        }

        let history = try await service.fetchHistory(max: 500, viewAt: 1_702_200_000, pageSize: 20)
        #expect(history.cursorMax == 400)
        #expect(history.cursorViewAt == 1_702_190_000)
        #expect(history.items.count == 1)
        #expect(history.items[0].progress == 120)
        #expect(history.items[0].toVideoCardItem().bvid == "BV1his411c7mB")

        let watchLater = try await service.fetchWatchLater(page: 1, pageSize: 20)
        #expect(watchLater.count == 1)
        #expect(watchLater.items[0].bvid == "BV1wl411c7mC")

        try await service.addToWatchLater(bvid: "BV1wl411c7mC")
        let addBody = bodyLock.withLock { capturedWatchLaterBody }
        #expect(addBody.contains("bvid=BV1wl411c7mC"))
        #expect(addBody.contains("csrf=csrf_m4_token"))

        let folders = try await service.fetchFavFolders(mid: 202_601)
        #expect(folders == [FavFolder(id: 90_001, title: "默认收藏夹", mediaCount: 42)])

        let favPage = try await service.fetchFavResources(mediaId: 90_001)
        #expect(favPage.hasMore == true)
        #expect(favPage.items.count == 1)
        #expect(favPage.items[0].bvid == "BV1fav411c7mD")
        #expect(favPage.items[0].stat.view == 9_900)

        // Unauthenticated addToWatchLater throws unauthenticated
        let anonClient = try await makeM4Client(loggedIn: false)
        let anonService = LibraryService(client: anonClient)
        await #expect(throws: BiliAPIError.unauthenticated) {
            try await anonService.addToWatchLater(bvid: "BV1wl411c7mC")
        }
    }

    @Test("VideoService covers relation query, like/unlike form payload, and tripleAction decoding")
    func videoServiceInteractions() async throws {
        let client = try await makeM4Client(loggedIn: true)
        let service = VideoService(client: client)

        let bodyLock = NSLock()
        nonisolated(unsafe) var likeBodies: [String] = []
        nonisolated(unsafe) var tripleBody = ""

        defer { M4MockURLProtocol.setHandler(nil) }
        M4MockURLProtocol.setHandler { request, bodyData in
            let url = request.url!
            let bodyText = bodyData.flatMap { String(data: $0, encoding: .utf8) } ?? ""

            switch url.path {
            case "/x/web-interface/archive/relation":
                let query = url.query ?? ""
                #expect(query.contains("bvid=BV1int411c7mE"))
                return makeM4JSONResponse(
                    url: url,
                    json: #"{"code":0,"message":"0","data":{"like":true,"coin":2,"favorite":true}}"#
                )

            case "/x/web-interface/archive/like":
                #expect(request.httpMethod == "POST")
                bodyLock.withLock { likeBodies.append(bodyText) }
                return makeM4JSONResponse(url: url, json: #"{"code":0,"message":"0","data":{}}"#)

            case "/x/web-interface/archive/like/triple":
                #expect(request.httpMethod == "POST")
                bodyLock.withLock { tripleBody = bodyText }
                return makeM4JSONResponse(
                    url: url,
                    json: #"{"code":0,"message":"0","data":{"like":true,"coin":true,"fav":true}}"#
                )

            default:
                throw URLError(.unsupportedURL)
            }
        }

        let relation = try await service.fetchRelation(bvid: "BV1int411c7mE")
        #expect(relation == VideoRelationStatus(liked: true, coinCount: 2, favorited: true))

        try await service.setLike(bvid: "BV1int411c7mE", like: true)
        try await service.setLike(bvid: "BV1int411c7mE", like: false)
        let capturedLikes = bodyLock.withLock { likeBodies }
        #expect(capturedLikes.count == 2)
        #expect(capturedLikes[0].contains("bvid=BV1int411c7mE"))
        #expect(capturedLikes[0].contains("like=1"))
        #expect(capturedLikes[0].contains("csrf=csrf_m4_token"))
        #expect(capturedLikes[1].contains("like=2"))
        #expect(capturedLikes[1].contains("csrf=csrf_m4_token"))

        let triple = try await service.tripleAction(bvid: "BV1int411c7mE")
        #expect(triple == TripleActionResult(liked: true, coined: true, favorited: true))
        let capturedTriple = bodyLock.withLock { tripleBody }
        #expect(capturedTriple.contains("bvid=BV1int411c7mE"))
        #expect(capturedTriple.contains("csrf=csrf_m4_token"))
        #expect(capturedTriple.contains("source=web_normal"))
        #expect(capturedTriple.contains("eab_x=2"))
        #expect(capturedTriple.contains("ramval=0"))
        #expect(capturedTriple.contains("ga=1"))
    }
}
