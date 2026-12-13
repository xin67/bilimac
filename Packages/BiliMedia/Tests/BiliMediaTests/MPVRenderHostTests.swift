import Foundation
import QuartzCore
import Testing
@testable import BiliMedia

@Suite("M6 MPV Render Host & Subtitle Tests")
struct MPVRenderHostTests {
    @MainActor
    @Test("MPVMetalHostNSView creates CAMetalLayer backing and non-zero hostViewID")
    func metalHostCreatesLayer() {
        let hostView = MPVMetalHostNSView(frame: .init(x: 0, y: 0, width: 640, height: 360))
        #expect(hostView.wantsLayer == true)
        #expect(hostView.layer is CAMetalLayer)
        #expect(hostView.hostViewID != 0)
    }

    @MainActor
    @Test("MPVPlaybackEngine attach and detach render host updates attachment state")
    func engineAttachDetachHost() {
        let engine = MPVPlaybackEngine(searchPaths: [])
        #expect(engine.isRenderHostAttached == false)

        let hostView = MPVMetalHostNSView(frame: .zero)
        engine.attachRenderHost(hostView)
        #expect(engine.isRenderHostAttached == true)

        engine.detachRenderHost()
        #expect(engine.isRenderHostAttached == false)
    }

    @Test("MediaPlaybackSource preserves optional subtitle URLs and preferences")
    func playbackSourceSubtitlesAndPreferences() {
        let videoURL = URL(string: "https://example.com/video.m4s")!
        let subtitleURL = URL(string: "https://example.com/sub.vtt")!
        let referer = URL(string: "https://www.bilibili.com/video/BV1xx/")!

        let source = MediaPlaybackSource(
            video: MediaTrackDescriptor(urls: [videoURL], bandwidth: 2_000_000, codecs: "hev1"),
            audio: nil,
            referer: referer,
            userAgent: "BiliMacTest",
            startTime: 42.5,
            subtitleURLs: [subtitleURL]
        )

        #expect(source.subtitleURLs == [subtitleURL])
        #expect(source.startTime == 42.5)
        #expect(VideoCodecPreference.hevc.displayName == "HEVC (H.265)")
        #expect(AudioQualityPreference.hiRes.displayName == "Hi-Res 无损")
    }

    @Test("MPVPlaybackEngine.discoverGLSLShaders filters and sorts .glsl files")
    func discoverGLSLShaders() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("bilimac-glsl-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        try Data("shader b".utf8).write(to: tempDir.appendingPathComponent("02_upscale.glsl"))
        try Data("shader a".utf8).write(to: tempDir.appendingPathComponent("01_restore.GLSL"))
        try Data("ignore".utf8).write(to: tempDir.appendingPathComponent("README.txt"))

        let found = MPVPlaybackEngine.discoverGLSLShaders(in: tempDir)
        let names = found.map { URL(fileURLWithPath: $0).lastPathComponent }
        #expect(names == ["01_restore.GLSL", "02_upscale.glsl"])
    }
}
