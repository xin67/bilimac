import Foundation
import Testing
import BiliAPI

private final class SegmentBaseMockURLProtocol: URLProtocol, @unchecked Sendable {
    typealias Handler = @Sendable (URLRequest) throws -> (HTTPURLResponse, Data)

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
        do {
            let (response, data) = try current(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

@Suite("M3 DashSegmentBase Decoding", .serialized)
struct DashSegmentBaseTests {
    @Test("VideoService.fetchPlayURL decodes both camelCase SegmentBase and snake_case segment_base")
    func fetchPlayURLDecodesBothSegmentBaseNamingStyles() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SegmentBaseMockURLProtocol.self]

        let signer = WbiSigner()
        await signer.updateKeys(
            imgKey: "7cd084941338484aae1ad9425b84077c",
            subKey: "4932caff0ff746eab6f01bf08b70ac45"
        )
        let client = BiliClient(
            credentialStore: InMemoryCredentialStore(),
            wbiSigner: signer,
            sessionConfiguration: config
        )
        let videoService = VideoService(client: client)

        defer { SegmentBaseMockURLProtocol.setHandler(nil) }
        SegmentBaseMockURLProtocol.setHandler { request in
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: "HTTP/2",
                headerFields: ["Content-Type": "application/json"]
            )!
            let json = """
            {
              "code": 0,
              "message": "0",
              "data": {
                "quality": 80,
                "accept_quality": [80, 64],
                "accept_description": ["1080P 高清", "720P 高清"],
                "dash": {
                  "duration": 180,
                  "video": [
                    {
                      "id": 80,
                      "baseUrl": "https://upos.example.com/v80.m4s",
                      "backupUrl": ["https://backup.example.com/v80.m4s"],
                      "bandwidth": 3000000,
                      "mimeType": "video/mp4",
                      "codecs": "avc1.640028",
                      "width": 1920,
                      "height": 1080,
                      "SegmentBase": {
                        "Initialization": "0-999",
                        "indexRange": "1000-1499"
                      }
                    }
                  ],
                  "audio": [
                    {
                      "id": 30280,
                      "base_url": "https://upos.example.com/a30280.m4s",
                      "backup_url": [],
                      "bandwidth": 192000,
                      "mime_type": "audio/mp4",
                      "codecs": "mp4a.40.2",
                      "width": 0,
                      "height": 0,
                      "segment_base": {
                        "initialization": "0-799",
                        "index_range": "800-1199"
                      }
                    }
                  ]
                }
              }
            }
            """
            return (response, Data(json.utf8))
        }

        let info = try await videoService.fetchPlayURL(bvid: "BV1test411c7mD", cid: 12345, qn: 80)
        let videoStream = try #require(info.dash?.video.first)
        let audioStream = try #require(info.dash?.audio.first)

        #expect(videoStream.segmentBase == DashSegmentBase(initialization: "0-999", indexRange: "1000-1499"))
        #expect(audioStream.segmentBase == DashSegmentBase(initialization: "0-799", indexRange: "800-1199"))
    }
}
