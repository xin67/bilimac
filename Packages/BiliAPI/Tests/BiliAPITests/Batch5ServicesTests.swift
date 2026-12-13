import Foundation
import Testing
@testable import BiliAPI
import BiliWire

@Suite("Batch5Services Tests (M17)")
struct Batch5ServicesTests {
    @Test("WhisperKeywordBlockService decodes gRPC KeywordBlockingListReply")
    func testDecodeKeywordBlockingListReply() throws {
        var writer = ProtoWriter()
        writer.message(field: 1) { item in
            item.string(field: 1, value: "广告")
        }
        writer.message(field: 1) { item in
            item.string(field: 1, value: "代练")
        }
        writer.int32(field: 2, value: 50)
        writer.int32(field: 3, value: 20)
        writer.string(field: 4, value: "最多添加50个关键词")

        let decoded = try WhisperKeywordBlockService.decodeListReply(writer.data)
        #expect(decoded.keywords == ["广告", "代练"])
        #expect(decoded.listLimit == 50)
        #expect(decoded.charLimit == 20)
        #expect(decoded.listLimitText == "最多添加50个关键词")
    }

    @Test("WhisperKeywordBlockService decodes toast message")
    func testDecodeToastReply() {
        var writer = ProtoWriter()
        writer.string(field: 1, value: "添加成功")
        #expect(WhisperKeywordBlockService.decodeToastReply(writer.data) == "添加成功")
    }

    @Test("PgcTimelineDay formats Chinese weekday labels")
    func testTimelineWeekdayLabels() {
        let monday = PgcTimelineDay(date: "12-11", dateTimestamp: 1, dayOfWeek: 1, isToday: false, episodes: [])
        let sunday = PgcTimelineDay(date: "12-17", dateTimestamp: 2, dayOfWeek: 7, isToday: true, episodes: [])
        #expect(monday.weekdayLabel == "周一")
        #expect(sunday.weekdayLabel == "周日")
        #expect(sunday.isToday)
    }

    @Test("GaiaVgateChallenge stores geetest fields cleanly")
    func testGaiaVgateChallenge() {
        let challenge = GaiaVgateChallenge(token: "tok_123", gt: "gt_abc", challenge: "chal_xyz")
        #expect(challenge.token == "tok_123")
        #expect(challenge.gt == "gt_abc")
        #expect(challenge.challenge == "chal_xyz")
    }
}
