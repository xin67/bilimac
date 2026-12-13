import Testing
import BiliMedia

@Test("PlaybackEngineKind covers both avplayer and mpv")
func playbackEngineKindCoversBothBackends() {
    let allKinds = PlaybackEngineKind.allCases
    #expect(allKinds.count == 2)
    #expect(allKinds.contains(.avplayer))
    #expect(allKinds.contains(.mpv))
    #expect(PlaybackEngineKind.avplayer.rawValue == "avplayer")
    #expect(PlaybackEngineKind.mpv.rawValue == "mpv")
}
