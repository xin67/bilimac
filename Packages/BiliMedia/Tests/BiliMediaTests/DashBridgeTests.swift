import Foundation
import Testing
import BiliMedia

private struct SyntheticTrackFile: Sendable {
    let data: Data
    let initRange: String
    let indexRange: String
    let initBytes: Data
    let segment0Bytes: Data
    let segment1Bytes: Data
}

private func makeSyntheticTrackFile(prefixByte: UInt8) -> SyntheticTrackFile {
    let initBytes = Data((0..<32).map { UInt8(($0 + Int(prefixByte)) & 0xFF) })
    let seg0Bytes = Data((0..<48).map { UInt8(($0 + 64 + Int(prefixByte)) & 0xFF) })
    let seg1Bytes = Data((0..<64).map { UInt8(($0 + 128 + Int(prefixByte)) & 0xFF) })

    let sidx = makeSidxBox(
        version: 0,
        timescale: 1000,
        earliestPresentationTime: 0,
        firstOffset: 0,
        entries: [
            (size: UInt32(seg0Bytes.count), duration: 2000),
            (size: UInt32(seg1Bytes.count), duration: 3000),
        ]
    )

    let initStart = 0
    let initEnd = initBytes.count - 1
    let indexStart = initBytes.count
    let indexEnd = indexStart + sidx.count - 1

    var full = Data()
    full.append(initBytes)
    full.append(sidx)
    full.append(seg0Bytes)
    full.append(seg1Bytes)

    return SyntheticTrackFile(
        data: full,
        initRange: "\(initStart)-\(initEnd)",
        indexRange: "\(indexStart)-\(indexEnd)",
        initBytes: initBytes,
        segment0Bytes: seg0Bytes,
        segment1Bytes: seg1Bytes
    )
}

private final class MockMediaByteFetcher: MediaByteFetching, Sendable {
    let filesByURL: [URL: Data]

    init(filesByURL: [URL: Data]) {
        self.filesByURL = filesByURL
    }

    func fetch(
        urls: [URL],
        byteRange: ByteSpan,
        referer: URL,
        userAgent: String
    ) async throws -> Data {
        for url in urls {
            guard let file = filesByURL[url] else { continue }
            let low = Int(byteRange.lower)
            let high = Int(byteRange.upper)
            guard low >= 0, high < file.count, low <= high else {
                throw BiliMediaError.upstreamFailed("Out of bounds range \(byteRange.rangeHeaderValue)")
            }
            return Data(file[low...high])
        }
        throw BiliMediaError.upstreamFailed("No matching mock URL")
    }
}

@Test("DashBridge serves HLS v7 master/media playlists, init.mp4, Range 206 segments, and closes cleanly")
func dashBridgeEndToEndLoopbackHLS() async throws {
    let videoFile = makeSyntheticTrackFile(prefixByte: 0x10)
    let audioFile = makeSyntheticTrackFile(prefixByte: 0x80)

    let videoBackupURL = URL(string: "https://backup.example.com/video.m4s")!
    let videoDeadPrimaryURL = URL(string: "https://dead-primary.example.com/video.m4s")!
    let audioURL = URL(string: "https://cdn.example.com/audio.m4s")!

    let fetcher = MockMediaByteFetcher(filesByURL: [
        videoBackupURL: videoFile.data,
        audioURL: audioFile.data,
    ])

    let source = MediaPlaybackSource(
        video: MediaTrackDescriptor(
            urls: [videoDeadPrimaryURL, videoBackupURL],
            bandwidth: 3_500_000,
            codecs: "avc1.640028",
            width: 1920,
            height: 1080,
            initializationRange: videoFile.initRange,
            indexRange: videoFile.indexRange
        ),
        audio: MediaTrackDescriptor(
            urls: [audioURL],
            bandwidth: 192_000,
            codecs: "mp4a.40.2",
            initializationRange: audioFile.initRange,
            indexRange: audioFile.indexRange
        ),
        referer: URL(string: "https://www.bilibili.com/video/BV1test")!,
        userAgent: "BiliMacTestUA/1.0"
    )

    let bridge = DashBridge(fetcher: fetcher)
    defer { bridge.close() }

    let masterURL = try await bridge.start(source: source)
    #expect(masterURL.host == "127.0.0.1")
    #expect(masterURL.lastPathComponent == "master.m3u8")
    #expect(bridge.listeningPort != nil)

    let session = URLSession(configuration: .ephemeral)
    let baseURL = masterURL.deletingLastPathComponent()

    // 1. master.m3u8
    let (masterData, masterResp) = try await session.data(from: masterURL)
    let masterHTTP = try #require(masterResp as? HTTPURLResponse)
    #expect(masterHTTP.statusCode == 200)
    let masterText = try #require(String(data: masterData, encoding: .utf8))
    #expect(masterText.contains("#EXTM3U"))
    #expect(masterText.contains("#EXT-X-VERSION:7"))
    #expect(masterText.contains(#"#EXT-X-MEDIA:TYPE=AUDIO"#))
    #expect(masterText.contains("v/index.m3u8"))

    // 2. v/index.m3u8
    let (vIndexData, vIndexResp) = try await session.data(from: baseURL.appendingPathComponent("v/index.m3u8"))
    let vIndexHTTP = try #require(vIndexResp as? HTTPURLResponse)
    #expect(vIndexHTTP.statusCode == 200)
    let vIndexText = try #require(String(data: vIndexData, encoding: .utf8))
    #expect(vIndexText.contains("#EXT-X-PLAYLIST-TYPE:VOD"))
    #expect(vIndexText.contains(#"#EXT-X-MAP:URI="init.mp4""#))
    #expect(vIndexText.contains("0.m4s"))
    #expect(vIndexText.contains("1.m4s"))
    #expect(vIndexText.contains("#EXT-X-ENDLIST"))

    // 3. v/init.mp4 (GET & HEAD)
    let initURL = baseURL.appendingPathComponent("v/init.mp4")
    let (initData, initResp) = try await session.data(from: initURL)
    let initHTTP = try #require(initResp as? HTTPURLResponse)
    #expect(initHTTP.statusCode == 200)
    #expect(initData == videoFile.initBytes)

    var headReq = URLRequest(url: initURL)
    headReq.httpMethod = "HEAD"
    let (headData, headResp) = try await session.data(for: headReq)
    let headHTTP = try #require(headResp as? HTTPURLResponse)
    #expect(headHTTP.statusCode == 200)
    #expect(headData.isEmpty)
    #expect(headHTTP.value(forHTTPHeaderField: "Content-Length") == "\(videoFile.initBytes.count)")

    // 4. v/0.m4s with Range: bytes=4-15 -> 206 Partial Content
    var rangeReq = URLRequest(url: baseURL.appendingPathComponent("v/0.m4s"))
    rangeReq.setValue("bytes=4-15", forHTTPHeaderField: "Range")
    let (partialData, partialResp) = try await session.data(for: rangeReq)
    let partialHTTP = try #require(partialResp as? HTTPURLResponse)
    #expect(partialHTTP.statusCode == 206)
    #expect(partialHTTP.value(forHTTPHeaderField: "Content-Range") == "bytes 4-15/\(videoFile.segment0Bytes.count)")
    #expect(partialData == Data(videoFile.segment0Bytes[4...15]))

    // 5. a/0.m4s full audio segment
    let (audioData, audioResp) = try await session.data(from: baseURL.appendingPathComponent("a/0.m4s"))
    let audioHTTP = try #require(audioResp as? HTTPURLResponse)
    #expect(audioHTTP.statusCode == 200)
    #expect(audioData == audioFile.segment0Bytes)

    // 6. Unauthorized token path -> 403 Forbidden
    let badTokenURL = URL(string: "http://127.0.0.1:\(masterURL.port!)/invalid-token/master.m3u8")!
    let (_, badResp) = try await session.data(from: badTokenURL)
    let badHTTP = try #require(badResp as? HTTPURLResponse)
    #expect(badHTTP.statusCode == 403)

    // 7. Close bridge and verify port is released
    bridge.close()
    #expect(bridge.listeningPort == nil)

    var closedRequestFailed = false
    do {
        _ = try await session.data(from: masterURL)
    } catch {
        closedRequestFailed = true
    }
    #expect(closedRequestFailed)
}
