import Foundation
import Testing
import BiliAPI
import BiliWire

private final class M5MockURLProtocol: URLProtocol, @unchecked Sendable {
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

private func makeM5SessionConfig() -> URLSessionConfiguration {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [M5MockURLProtocol.self]
    return config
}

@Suite("M5 Danmaku gRPC and SponsorBlock Tests", .serialized)
struct DanmakuAndSponsorBlockTests {
    @Test("DanmakuService computes 6-minute segment index and decodes DmSegMobile gRPC response")
    func danmakuServiceSegmentFetchAndDecode() async throws {
        #expect(DanmakuService.segmentIndex(for: 0) == 1)
        #expect(DanmakuService.segmentIndex(for: 359.9) == 1)
        #expect(DanmakuService.segmentIndex(for: 360.0) == 2)
        #expect(DanmakuService.segmentIndex(for: 721.0) == 3)

        let client = BiliClient(
            credentialStore: InMemoryCredentialStore(),
            sessionConfiguration: makeM5SessionConfig()
        )
        let service = DanmakuService(client: client)

        // Build DmSegMobileReply protobuf (unsorted items + 1 empty content item + state = 0)
        var replyWriter = ProtoWriter()
        replyWriter.message(field: 1) { elem in
            elem.int64(field: 1, value: 9002)
            elem.int32(field: 2, value: 12_500)
            elem.int32(field: 3, value: 5) // top
            elem.int32(field: 4, value: 25)
            elem.varint(field: 5, value: 0xFF66_00)
            elem.string(field: 6, value: "hash_top")
            elem.string(field: 7, value: "顶部弹幕")
            elem.int64(field: 8, value: 1_702_200_100)
            elem.int32(field: 9, value: 8)
            elem.string(field: 12, value: "9002")
        }
        replyWriter.message(field: 1) { elem in
            elem.int64(field: 1, value: 9001)
            elem.int32(field: 2, value: 3_200)
            elem.int32(field: 3, value: 1) // scroll
            elem.int32(field: 4, value: 25)
            elem.varint(field: 5, value: 0xFFFFFF)
            elem.string(field: 6, value: "hash_scroll")
            elem.string(field: 7, value: "前方高能")
            elem.int64(field: 8, value: 1_702_200_050)
            elem.int32(field: 9, value: 9)
        }
        replyWriter.message(field: 1) { elem in
            elem.int64(field: 1, value: 9003)
            elem.int32(field: 2, value: 5_000)
            elem.int32(field: 3, value: 4)
            elem.string(field: 7, value: "   ") // empty -> filtered out
        }
        replyWriter.int32(field: 2, value: 0) // open

        let framedReply = try GrpcFrameCodec.encode(replyWriter.data, compressThreshold: 64)

        defer { M5MockURLProtocol.setHandler(nil) }
        M5MockURLProtocol.setHandler { request, bodyData in
            let url = request.url!
            #expect(url.path == "/bilibili.community.service.dm.v1.DM/DmSegMobile")
            #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/grpc")

            let unwrappedReq = try GrpcFrameCodec.decode(bodyData ?? Data())
            var reqReader = ProtoReader(data: unwrappedReq)
            let fields = try reqReader.readAllFields()
            #expect(fields.first(where: { $0.fieldNumber == 1 })?.int64Value == 114_514)
            #expect(fields.first(where: { $0.fieldNumber == 2 })?.int64Value == 191_9810)
            #expect(fields.first(where: { $0.fieldNumber == 3 })?.int32Value == 1)
            #expect(fields.first(where: { $0.fieldNumber == 4 })?.int64Value == 2)

            let response = HTTPURLResponse(
                url: url,
                statusCode: 200,
                httpVersion: "HTTP/2",
                headerFields: ["Grpc-Status": "0", "Content-Type": "application/grpc"]
            )!
            return (response, framedReply)
        }

        let page = try await service.fetchSegment(cid: 191_9810, aid: 114_514, segmentIndex: 2)
        #expect(page.segmentIndex == 2)
        #expect(page.isClosed == false)
        #expect(page.items.count == 2)

        // Sorted ascending by progressMs
        #expect(page.items[0].id == 9001)
        #expect(page.items[0].progressMs == 3_200)
        #expect(page.items[0].progressSeconds == 3.2)
        #expect(page.items[0].mode == .scroll)
        #expect(page.items[0].content == "前方高能")

        #expect(page.items[1].id == 9002)
        #expect(page.items[1].progressMs == 12_500)
        #expect(page.items[1].mode == .top)
        #expect(page.items[1].colorRGB == 0xFF66_00)
        #expect(page.items[1].content == "顶部弹幕")
    }

    @Test("SponsorBlockService parses HTTP 200 segments, filters invalid ranges, and returns empty array on 404")
    func sponsorBlockServiceFetch200And404() async throws {
        let service = SponsorBlockService(
            baseURL: BiliHost.sponsorBlock,
            sessionConfiguration: makeM5SessionConfig()
        )

        defer { M5MockURLProtocol.setHandler(nil) }

        // 1. HTTP 200 response
        M5MockURLProtocol.setHandler { request, _ in
            let url = request.url!
            let query = url.query ?? ""
            #expect(url.host == "bsbsb.top")
            #expect(url.path == "/api/skipSegments")
            #expect(query.contains("videoID=BV1sb411c7mA"))
            #expect(query.contains("cid=98765"))
            #expect(request.value(forHTTPHeaderField: "Cookie") == nil)

            let json = """
            [
              {
                "UUID": "seg-outro",
                "category": "outro",
                "actionType": "skip",
                "segment": [180.0, 200.0],
                "votes": 5,
                "videoDuration": 205.0
              },
              {
                "UUID": "seg-sponsor",
                "category": "sponsor",
                "actionType": "skip",
                "segment": [30.5, 65.0],
                "votes": 12,
                "videoDuration": 205.0
              },
              {
                "UUID": "seg-invalid",
                "category": "sponsor",
                "actionType": "skip",
                "segment": [50.0, 40.0]
              }
            ]
            """
            let response = HTTPURLResponse(
                url: url,
                statusCode: 200,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"]
            )!
            return (response, Data(json.utf8))
        }

        let segments = try await service.fetchSkipSegments(bvid: "BV1sb411c7mA", cid: 98765)
        #expect(segments.count == 2)
        #expect(segments[0].uuid == "seg-sponsor")
        #expect(segments[0].category == .sponsor)
        #expect(segments[0].startTime == 30.5)
        #expect(segments[0].endTime == 65.0)
        #expect(segments[1].uuid == "seg-outro")
        #expect(segments[1].category == .outro)

        // 2. HTTP 404 response -> returns [] silently without throwing
        M5MockURLProtocol.setHandler { request, _ in
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 404,
                httpVersion: "HTTP/1.1",
                headerFields: nil
            )!
            return (response, Data("Not Found".utf8))
        }

        let emptySegments = try await service.fetchSkipSegments(bvid: "BV1none411c7mB", cid: 111)
        #expect(emptySegments.isEmpty)
    }

    @Test("SponsorBlockMatcher enforces 0.5s tail guard, anti-loop UUID tracking, and seek-back reset")
    func sponsorBlockMatcherAntiLoopLogic() {
        let sponsorSeg = SponsorSegment(
            uuid: "uuid-sponsor-1",
            category: .sponsor,
            actionType: .skip,
            startTime: 30.0,
            endTime: 60.0
        )
        let introSeg = SponsorSegment(
            uuid: "uuid-intro-1",
            category: .intro,
            actionType: .skip,
            startTime: 0.0,
            endTime: 10.0
        )
        let muteSeg = SponsorSegment(
            uuid: "uuid-mute-1",
            category: .sponsor,
            actionType: .mute,
            startTime: 70.0,
            endTime: 80.0
        )
        let allSegments = [introSeg, sponsorSeg, muteSeg]
        let enabled: Set<SponsorSegmentCategory> = [.sponsor]

        // Category not enabled -> no auto match
        #expect(SponsorBlockMatcher.matchSegment(at: 5.0, segments: allSegments, enabledCategories: enabled, skippedUUIDs: []) == nil)

        // Non-skip actionType -> no auto match
        #expect(SponsorBlockMatcher.matchSegment(at: 75.0, segments: allSegments, enabledCategories: enabled, skippedUUIDs: []) == nil)

        // Inside enabled skip segment -> matches
        let matched = SponsorBlockMatcher.matchSegment(at: 35.0, segments: allSegments, enabledCategories: enabled, skippedUUIDs: [])
        #expect(matched == sponsorSeg)

        // Within last 0.5s of segment -> protected, does NOT trigger
        #expect(SponsorBlockMatcher.matchSegment(at: 59.6, segments: allSegments, enabledCategories: enabled, skippedUUIDs: []) == nil)

        // Already skipped UUID -> does NOT re-trigger
        let skipped: Set<String> = ["uuid-sponsor-1"]
        #expect(SponsorBlockMatcher.matchSegment(at: 35.0, segments: allSegments, enabledCategories: enabled, skippedUUIDs: skipped) == nil)

        // Seeking to 29.0 (not before startTime - 2.0 = 28.0) keeps skipped state
        let stillSkipped = SponsorBlockMatcher.pruneSkippedUUIDs(for: 29.0, segments: allSegments, skippedUUIDs: skipped)
        #expect(stillSkipped.contains("uuid-sponsor-1"))

        // Seeking back before startTime - 2.0 (27.5 < 28.0) resets skipped state so it can trigger again
        let pruned = SponsorBlockMatcher.pruneSkippedUUIDs(for: 27.5, segments: allSegments, skippedUUIDs: skipped)
        #expect(!pruned.contains("uuid-sponsor-1"))
        #expect(SponsorBlockMatcher.matchSegment(at: 30.5, segments: allSegments, enabledCategories: enabled, skippedUUIDs: pruned) == sponsorSeg)
    }
}
