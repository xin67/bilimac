import CoreGraphics
import Foundation
import Testing
import BiliMedia

@Test("AVPlayerEngine initial state, playback property mutations, and idempotent shutdown")
@MainActor
func avPlayerEngineLifecycleAndProperties() async {
    let engine = AVPlayerEngine()

    #expect(engine.engineKind == .avplayer)
    #expect(engine.state == .idle)
    #expect(engine.currentTime == 0)
    #expect(engine.duration == 0)
    #expect(engine.bufferedRanges.isEmpty)
    #expect(engine.videoSize == .zero)
    #expect(engine.rate == 1.0)
    #expect(engine.volume == 1.0)
    #expect(engine.isMuted == false)

    engine.volume = 0.65
    #expect(engine.volume == 0.65)
    #expect(engine.player.volume == 0.65)

    // Volume clamping
    engine.volume = 2.0
    #expect(engine.volume == 1.0)
    engine.volume = -0.5
    #expect(engine.volume == 0.0)

    engine.isMuted = true
    #expect(engine.isMuted == true)
    #expect(engine.player.isMuted == true)

    engine.rate = 1.5
    #expect(engine.rate == 1.5)

    // Seek when no item is loaded returns false cleanly
    let seekResult = await engine.seek(to: 10)
    #expect(seekResult == false)

    // Shutdown is idempotent and resets state to .idle
    engine.shutdown()
    engine.shutdown()
    #expect(engine.state == .idle)
    #expect(engine.player.currentItem == nil)
    #expect(engine.currentTime == 0)
    #expect(engine.duration == 0)
}
