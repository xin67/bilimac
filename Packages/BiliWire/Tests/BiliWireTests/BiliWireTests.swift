import Testing
import BiliWire

@Test("BiliWire version string is non-empty")
func biliWireVersionIsNonEmpty() {
    #expect(!BiliWireInfo.version.isEmpty)
    #expect(BiliWireInfo.version == "0.1.0")
}
