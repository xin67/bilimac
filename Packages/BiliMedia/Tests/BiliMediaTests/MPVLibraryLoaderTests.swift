import Foundation
import Testing
import BiliMedia

@Test("MPVLibraryLoader safely reports unavailable when pointing to non-existent path")
func mpvLibraryLoaderSafeFallback() {
    let missingPath = "/nonexistent/bilimac/path/libmpv.dylib"
    let probe = MPVLibraryLoader.probe(searchPaths: [missingPath])
    #expect(probe.isAvailable == false)
    #expect(probe.resolvedPath == nil)
    #expect(MPVLibraryLoader.load(searchPaths: [missingPath]) == nil)
}

@Test("MPVPlaybackEngine throws mpvUnavailable cleanly when libmpv is absent and shuts down idempotently")
@MainActor
func mpvPlaybackEngineUnavailableBehavior() async {
    let missingPath = "/nonexistent/bilimac/path/libmpv.dylib"
    let engine = MPVPlaybackEngine(searchPaths: [missingPath])
    #expect(engine.engineKind == .mpv)
    #expect(engine.state == .idle)

    let source = MediaPlaybackSource(
        video: MediaTrackDescriptor(urls: [URL(string: "https://example.com/v.m4s")!]),
        referer: URL(string: "https://www.bilibili.com")!,
        userAgent: "BiliMacTestUA/1.0"
    )

    var caughtUnavailable = false
    do {
        try await engine.load(source)
    } catch let error as BiliMediaError {
        if case .mpvUnavailable = error {
            caughtUnavailable = true
        }
    } catch {
        caughtUnavailable = false
    }

    #expect(caughtUnavailable)
    if case .failed = engine.state {
        // expected
    } else {
        Issue.record("Expected engine.state to be .failed when libmpv is unavailable")
    }

    engine.shutdown()
    engine.shutdown()
    #expect(engine.state == .idle)
}
