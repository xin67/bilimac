import Foundation
import Testing
import BiliAPI
import BiliWire

private final class FeedMockURLProtocol: URLProtocol, @unchecked Sendable {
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

private func makeFeedMockClient(
    store: any CredentialStoreProtocol = InMemoryCredentialStore(),
    seedWbi: Bool = true
) async -> BiliClient {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [FeedMockURLProtocol.self]
    let signer = WbiSigner()
    if seedWbi {
        await signer.updateKeys(
            imgKey: "7cd084941338484aae1ad9425b84077c",
            subKey: "4932caff0ff746eab6f01bf08b70ac45"
        )
    }
    return BiliClient(credentialStore: store, wbiSigner: signer, sessionConfiguration: config)
}

private func makeResponse(
    url: URL,
    statusCode: Int = 200,
    headers: [String: String] = [:],
    data: Data
) -> (HTTPURLResponse, Data) {
    let response = HTTPURLResponse(
        url: url,
        statusCode: statusCode,
        httpVersion: "HTTP/2",
        headerFields: headers
    )!
    return (response, data)
}

private func makeJSON(
    url: URL,
    statusCode: Int = 200,
    json: String
) -> (HTTPURLResponse, Data) {
    makeResponse(
        url: url,
        statusCode: statusCode,
        headers: ["Content-Type": "application/json"],
        data: Data(json.utf8)
    )
}

@Suite("M2 gRPC Client and Read-Only Feeds/Search/Video/Reply Services", .serialized)
struct FeedSearchVideoGrpcTests {
    @Test("GrpcClient attaches required metadata headers, authorization, and handles Grpc-Status success & error")
    func grpcClientHeadersAndStatusHandling() async throws {
        let store = InMemoryCredentialStore()
        try await store.save(
            BiliCredentials(
                mid: 1001,
                accessKey: "grpc_access_token_xyz",
                cookies: [
                    "SESSDATA": "sess_1001",
                    "buvid3": "BUVID3_GRPC_TEST",
                ]
            ),
            for: .main
        )
        let client = await makeFeedMockClient(store: store)
        let grpc = GrpcClient(client: client)

        defer { FeedMockURLProtocol.setHandler(nil) }

        // 1. Success path with compressed gRPC response payload
        var responseProto = ProtoWriter()
        responseProto.string(field: 1, value: String(repeating: "BiliMac-OK-", count: 12))
        let expectedResponseBytes = responseProto.data
        let framedResponse = try GrpcFrameCodec.encode(expectedResponseBytes, compressThreshold: 64)

        FeedMockURLProtocol.setHandler { request, bodyData in
            let url = request.url!
            #expect(url.absoluteString == "https://app.bilibili.com/bilibili.app.view.v1.View/View")
            #expect(request.httpMethod == "POST")
            #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/grpc")
            #expect(request.value(forHTTPHeaderField: "authorization") == "identify_v1 grpc_access_token_xyz")
            #expect(request.value(forHTTPHeaderField: "buvid") == "BUVID3_GRPC_TEST")
            #expect(request.value(forHTTPHeaderField: "grpc-encoding") == "gzip")
            #expect(request.value(forHTTPHeaderField: "gzip-accept-encoding") == "gzip,identity")
            #expect(request.value(forHTTPHeaderField: "Cookie") == nil)

            let metaBin = request.value(forHTTPHeaderField: "x-bili-metadata-bin") ?? ""
            let deviceBin = request.value(forHTTPHeaderField: "x-bili-device-bin") ?? ""
            let networkBin = request.value(forHTTPHeaderField: "x-bili-network-bin") ?? ""
            let localeBin = request.value(forHTTPHeaderField: "x-bili-locale-bin") ?? ""
            let fawkesBin = request.value(forHTTPHeaderField: "x-bili-fawkes-req-bin") ?? ""
            #expect(!metaBin.isEmpty)
            #expect(!deviceBin.isEmpty)
            #expect(!networkBin.isEmpty)
            #expect(!localeBin.isEmpty)
            #expect(!fawkesBin.isEmpty)

            let unwrappedReq = try GrpcFrameCodec.decode(bodyData ?? Data())
            #expect(unwrappedReq == Data([0x08, 0x2A]))

            return makeResponse(
                url: url,
                headers: ["grpc-status": "0", "Content-Type": "application/grpc"],
                data: framedResponse
            )
        }

        let decoded = try await grpc.unaryCall(
            path: "/bilibili.app.view.v1.View/View",
            requestPayload: Data([0x08, 0x2A]),
            role: .main
        )
        #expect(decoded == expectedResponseBytes)

        // 2. Non-zero Grpc-Status with Grpc-Status-Details-Bin error details
        var innerError = ProtoWriter()
        innerError.int32(field: 1, value: -400)
        innerError.string(field: 2, value: "参数非法")

        var outerStatus = ProtoWriter()
        outerStatus.int32(field: 1, value: 3)
        outerStatus.string(field: 2, value: "invalid")
        outerStatus.message(field: 3) { anyDetail in
            anyDetail.string(field: 1, value: "type.googleapis.com/bilibili.rpc.Status")
            anyDetail.bytes(field: 2, value: innerError.data)
        }
        let detailsB64 = outerStatus.data.base64EncodedString().replacingOccurrences(of: "=", with: "")

        FeedMockURLProtocol.setHandler { request, _ in
            makeResponse(
                url: request.url!,
                headers: [
                    "Grpc-Status": "3",
                    "Grpc-Status-Details-Bin": detailsB64,
                ],
                data: Data()
            )
        }

        await #expect(throws: BiliAPIError.apiError(code: -400, message: "参数非法")) {
            _ = try await grpc.unaryCall(
                path: "/bilibili.app.view.v1.View/View",
                requestPayload: Data([0x08, 0x01]),
                role: .main
            )
        }
    }

    @Test("FeedService filters non-av cards on recommended feed and decodes popular feed")
    func feedServiceRecommendedAndPopular() async throws {
        let client = await makeFeedMockClient()
        let feedService = FeedService(client: client)

        defer { FeedMockURLProtocol.setHandler(nil) }
        FeedMockURLProtocol.setHandler { request, _ in
            let url = request.url!
            let query = url.query ?? ""

            if url.path == "/x/web-interface/wbi/index/top/feed/rcmd" {
                #expect(query.contains("plat=1"))
                #expect(query.contains("feed_version=V1"))
                #expect(query.contains("fresh_type=4"))
                #expect(query.contains("x_num=3"))
                #expect(query.contains("y_num=4"))
                #expect(query.contains("w_rid="))

                return makeJSON(
                    url: url,
                    json: """
                    {
                      "code": 0,
                      "message": "0",
                      "data": {
                        "item": [
                          {
                            "id": 10001,
                            "bvid": "BV1xx411c7mD",
                            "cid": 20001,
                            "goto": "av",
                            "title": "Swift 6 原生 macOS 实战",
                            "pic": "http://i0.hdslb.com/bfs/archive/cover1.jpg",
                            "duration": 365,
                            "pubdate": 1702200000,
                            "owner": {"mid": 55, "name": "DevUp", "face": "//i0.hdslb.com/face1.jpg"},
                            "stat": {"view": 12345, "like": 678, "danmaku": 90}
                          },
                          {
                            "id": 99999,
                            "bvid": "",
                            "goto": "ad",
                            "title": "商业推广卡片",
                            "pic": "https://i0.hdslb.com/ad.jpg",
                            "duration": 15
                          },
                          {
                            "id": 88888,
                            "goto": "live",
                            "title": "直播卡片",
                            "pic": "https://i0.hdslb.com/live.jpg",
                            "duration": 0
                          }
                        ]
                      }
                    }
                    """
                )
            }

            if url.path == "/x/web-interface/popular" {
                #expect(query.contains("pn=2"))
                #expect(query.contains("ps=20"))
                return makeJSON(
                    url: url,
                    json: """
                    {
                      "code": 0,
                      "message": "0",
                      "data": {
                        "list": [
                          {
                            "aid": 20002,
                            "bvid": "BV1yy411c7mE",
                            "cid": 30002,
                            "title": "全站热门测试视频",
                            "pic": "https://i0.hdslb.com/bfs/archive/pop1.jpg",
                            "duration": 612,
                            "pubdate": 1702200100,
                            "owner": {"mid": 66, "name": "PopUp", "face": "https://i0.hdslb.com/face2.jpg"},
                            "stat": {"view": 543210, "danmaku": 1200, "reply": 340, "favorite": 560, "coin": 780, "share": 90, "like": 15000}
                          }
                        ]
                      }
                    }
                    """
                )
            }

            throw URLError(.unsupportedURL)
        }

        let rcmd = try await feedService.fetchRecommended(ps: 12, freshIdx: 1, desktop: true)
        #expect(rcmd.count == 1)
        #expect(rcmd[0].bvid == "BV1xx411c7mD")
        #expect(rcmd[0].pic == "https://i0.hdslb.com/bfs/archive/cover1.jpg")
        #expect(rcmd[0].owner.name == "DevUp")
        #expect(rcmd[0].owner.face == "https://i0.hdslb.com/face1.jpg")

        let popular = try await feedService.fetchPopular(page: 2, pageSize: 20)
        #expect(popular.count == 1)
        #expect(popular[0].bvid == "BV1yy411c7mE")
        #expect(popular[0].stat.view == 543_210)
    }

    @Test("SearchService strips HTML highlight tags, detects v_voucher risk control, and fetches suggest")
    func searchServiceCleaningRiskControlAndSuggest() async throws {
        let client = await makeFeedMockClient()
        let searchService = SearchService(client: client)

        defer { FeedMockURLProtocol.setHandler(nil) }

        // 1. Normal video search with <em> highlight tags and protocol-relative cover URL
        FeedMockURLProtocol.setHandler { request, _ in
            let url = request.url!
            let query = url.query ?? ""

            if url.path == "/x/web-interface/wbi/search/type" {
                #expect(request.value(forHTTPHeaderField: "Origin") == "https://search.bilibili.com")
                let referer = request.value(forHTTPHeaderField: "Referer") ?? ""
                #expect(referer.hasPrefix("https://search.bilibili.com/video?keyword="))
                #expect(query.contains("search_type=video"))
                #expect(query.contains("platform=pc"))
                #expect(query.contains("web_location=1430654"))
                #expect(query.contains("w_rid="))

                return makeJSON(
                    url: url,
                    json: """
                    {
                      "code": 0,
                      "message": "0",
                      "data": {
                        "page": 1,
                        "pagesize": 20,
                        "numResults": 1,
                        "numPages": 1,
                        "result": [
                          {
                            "aid": 30003,
                            "bvid": "BV1zz411c7mF",
                            "title": "原生 <em class=\\"keyword\\">SwiftUI</em> &amp; macOS 教程",
                            "pic": "//i0.hdslb.com/bfs/archive/search1.jpg",
                            "author": "MacBuilder",
                            "mid": 77,
                            "play": 88900,
                            "video_review": 412,
                            "duration": "12:34",
                            "pubdate": 1702200200
                          }
                        ]
                      }
                    }
                    """
                )
            }

            if url.path == "/x/web-interface/suggest" {
                #expect(query.contains("highlight=0"))
                #expect(query.contains("w_rid="))
                return makeJSON(
                    url: url,
                    json: """
                    {
                      "code": 0,
                      "result": {
                        "tag": [
                          {"value": "swiftui macos", "name": "swiftui macos"},
                          {"value": "swift 6 concurrency", "name": "swift 6 concurrency"}
                        ]
                      }
                    }
                    """
                )
            }

            throw URLError(.unsupportedURL)
        }

        let page = try await searchService.searchVideos(keyword: "SwiftUI", page: 1, order: .click)
        #expect(page.items.count == 1)
        #expect(page.items[0].title == "原生 SwiftUI & macOS 教程")
        #expect(page.items[0].pic == "https://i0.hdslb.com/bfs/archive/search1.jpg")
        #expect(page.items[0].duration == 754)

        let suggestions = try await searchService.fetchSuggest(term: "swift")
        #expect(suggestions == ["swiftui macos", "swift 6 concurrency"])

        // 2. Risk control v_voucher check -> throws -352
        FeedMockURLProtocol.setHandler { request, _ in
            makeJSON(
                url: request.url!,
                json: #"{"code":0,"message":"0","data":{"v_voucher":"voucher_abc123","result":[]}}"#
            )
        }

        await #expect(throws: BiliAPIError.apiError(code: -352, message: "触发风控验证")) {
            _ = try await searchService.searchVideos(keyword: "SwiftUI")
        }
    }

    @Test("VideoService decodes detail, related videos, and DASH PlayStreamInfo with try_look rule")
    func videoServiceDetailRelatedAndPlayURL() async throws {
        let store = InMemoryCredentialStore()
        let client = await makeFeedMockClient(store: store)
        let videoService = VideoService(client: client)

        defer { FeedMockURLProtocol.setHandler(nil) }
        FeedMockURLProtocol.setHandler { request, _ in
            let url = request.url!
            let query = url.query ?? ""

            if url.path == "/x/web-interface/wbi/view" {
                #expect(query.contains("bvid=BV1xx411c7mD"))
                #expect(query.contains("w_rid="))
                return makeJSON(
                    url: url,
                    json: """
                    {
                      "code": 0,
                      "message": "0",
                      "data": {
                        "bvid": "BV1xx411c7mD",
                        "aid": 10001,
                        "cid": 20001,
                        "title": "视频详情标题",
                        "desc": "完整简介内容",
                        "pic": "https://i0.hdslb.com/detail.jpg",
                        "duration": 420,
                        "pubdate": 1702200000,
                        "owner": {"mid": 55, "name": "DetailUP", "face": "https://i0.hdslb.com/face.jpg"},
                        "stat": {"view": 99999, "danmaku": 500, "reply": 120, "favorite": 800, "coin": 600, "share": 200, "like": 4500},
                        "pages": [
                          {"cid": 20001, "page": 1, "part": "第一部分", "duration": 200},
                          {"cid": 20002, "page": 2, "part": "第二部分", "duration": 220}
                        ]
                      }
                    }
                    """
                )
            }

            if url.path == "/x/web-interface/archive/related" {
                #expect(query.contains("bvid=BV1xx411c7mD"))
                return makeJSON(
                    url: url,
                    json: """
                    {
                      "code": 0,
                      "message": "0",
                      "data": [
                        {
                          "bvid": "BV1rel411c7mA",
                          "aid": 50001,
                          "cid": 60001,
                          "title": "相关推荐视频",
                          "pic": "https://i0.hdslb.com/rel.jpg",
                          "duration": 180,
                          "pubdate": 1702200500,
                          "owner": {"mid": 88, "name": "RelUP", "face": "https://i0.hdslb.com/relface.jpg"},
                          "stat": {"view": 4000}
                        }
                      ]
                    }
                    """
                )
            }

            if url.path == "/x/player/wbi/playurl" {
                #expect(query.contains("fnval=4048"))
                #expect(query.contains("fourk=1"))
                #expect(query.contains("gaia_source=pre-load"))
                #expect(query.contains("isGaiaAvoided=true"))
                #expect(query.contains("web_location=1315873"))
                #expect(query.contains("try_look=1"))
                #expect(query.contains("w_rid="))

                return makeJSON(
                    url: url,
                    json: """
                    {
                      "code": 0,
                      "message": "0",
                      "data": {
                        "quality": 80,
                        "accept_quality": [116, 80, 64, 32],
                        "accept_description": ["1080P 60帧", "1080P 高清", "720P 高清", "480P 清晰"],
                        "dash": {
                          "duration": 420,
                          "video": [
                            {
                              "id": 80,
                              "baseUrl": "https://upos.example.com/video_80.m4s",
                              "backupUrl": ["https://backup.example.com/video_80.m4s"],
                              "bandwidth": 3500000,
                              "mimeType": "video/mp4",
                              "codecs": "avc1.640028",
                              "width": 1920,
                              "height": 1080
                            }
                          ],
                          "audio": [
                            {
                              "id": 30280,
                              "base_url": "https://upos.example.com/audio_30280.m4s",
                              "backup_url": ["https://backup.example.com/audio_30280.m4s"],
                              "bandwidth": 192000,
                              "mime_type": "audio/mp4",
                              "codecs": "mp4a.40.2",
                              "width": 0,
                              "height": 0
                            }
                          ]
                        }
                      }
                    }
                    """
                )
            }

            throw URLError(.unsupportedURL)
        }

        let detail = try await videoService.fetchDetail(bvid: "BV1xx411c7mD")
        #expect(detail.title == "视频详情标题")
        #expect(detail.pages.count == 2)
        #expect(detail.pages[1].part == "第二部分")
        #expect(detail.stat.like == 4500)

        let related = try await videoService.fetchRelated(bvid: "BV1xx411c7mD")
        #expect(related.count == 1)
        #expect(related[0].bvid == "BV1rel411c7mA")

        let stream = try await videoService.fetchPlayURL(bvid: "BV1xx411c7mD", cid: 20001, qn: 80, tryLook: true)
        #expect(stream.quality == 80)
        #expect(stream.acceptQuality == [116, 80, 64, 32])
        #expect(stream.dash?.video.count == 1)
        #expect(stream.dash?.video[0].baseURL == "https://upos.example.com/video_80.m4s")
        #expect(stream.dash?.video[0].width == 1920)
        #expect(stream.dash?.audio.count == 1)
        #expect(stream.dash?.audio[0].id == 30280)
        #expect(stream.dash?.audio[0].baseURL == "https://upos.example.com/audio_30280.m4s")
    }

    @Test("ReplyService supports both Web reply list and gRPC MainList")
    func replyServiceWebAndGrpc() async throws {
        let client = await makeFeedMockClient()
        let replyService = ReplyService(client: client)

        var grpcReplyProto = ProtoWriter()
        grpcReplyProto.message(field: 1) { cursor in
            cursor.bool(field: 3, value: true)
        }
        grpcReplyProto.message(field: 2) { reply in
            reply.int64(field: 2, value: 888_001)
            reply.int64(field: 3, value: 10001)
            reply.int64(field: 5, value: 42)
            reply.int64(field: 9, value: 99)
            reply.int64(field: 10, value: 1_702_200_999)
            reply.int64(field: 11, value: 3)
            reply.message(field: 12) { content in
                content.string(field: 1, value: "gRPC 评论测试内容")
            }
            reply.message(field: 13) { member in
                member.string(field: 2, value: "GrpcUser")
                member.string(field: 4, value: "//i0.hdslb.com/grpc_avatar.jpg")
            }
        }
        grpcReplyProto.message(field: 20) { pagination in
            pagination.string(field: 1, value: "next_cursor_token")
        }
        let framedGrpcReply = try GrpcFrameCodec.encode(grpcReplyProto.data)

        defer { FeedMockURLProtocol.setHandler(nil) }
        FeedMockURLProtocol.setHandler { request, _ in
            let url = request.url!
            if url.path == "/x/v2/reply" {
                return makeJSON(
                    url: url,
                    json: """
                    {
                      "code": 0,
                      "message": "0",
                      "data": {
                        "replies": [
                          {
                            "rpid": 777001,
                            "oid": 10001,
                            "mid": 12,
                            "ctime": 1702200888,
                            "like": 45,
                            "rcount": 2,
                            "member": {"uname": "WebUser", "avatar": "//i0.hdslb.com/web_avatar.jpg"},
                            "content": {"message": "Web 评论测试内容"}
                          }
                        ]
                      }
                    }
                    """
                )
            }

            if url.path == "/bilibili.main.community.reply.v1.Reply/MainList" {
                return makeResponse(
                    url: url,
                    headers: ["Grpc-Status": "0"],
                    data: framedGrpcReply
                )
            }

            throw URLError(.unsupportedURL)
        }

        let webReplies = try await replyService.fetchReplies(oid: 10001)
        #expect(webReplies.count == 1)
        #expect(webReplies[0].rpid == 777_001)
        #expect(webReplies[0].uname == "WebUser")
        #expect(webReplies[0].message == "Web 评论测试内容")

        let grpcPage = try await replyService.fetchMainListGrpc(oid: 10001)
        #expect(grpcPage.isEnd == true)
        #expect(grpcPage.nextOffset == "next_cursor_token")
        #expect(grpcPage.replies.count == 1)
        #expect(grpcPage.replies[0].rpid == 888_001)
        #expect(grpcPage.replies[0].uname == "GrpcUser")
        #expect(grpcPage.replies[0].message == "gRPC 评论测试内容")
    }
}
