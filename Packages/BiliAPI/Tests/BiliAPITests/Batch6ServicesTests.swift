import Foundation
import Testing
@testable import BiliAPI

@Suite("Batch6Services Tests (M18)")
struct Batch6ServicesTests {
    @Test("CommentTranslateService parses multi-segment Google Translate response")
    func testParseGoogleTranslateResponse() throws {
        let json = """
        [
          [
            ["你好世界，", "Hello world, ", null, null, 1],
            ["这是一个测试。", "this is a test.", null, null, 1]
          ],
          null,
          "en"
        ]
        """
        let result = try CommentTranslateService.parseGoogleTranslateResponse(
            Data(json.utf8),
            originalText: "Hello world, this is a test.",
            targetLanguage: "zh-CN"
        )
        #expect(result.translatedText == "你好世界，这是一个测试。")
        #expect(result.detectedSourceLanguage == "en")
        #expect(result.targetLanguage == "zh-CN")
    }

    @Test("OfflineMediaAssetFormatter exports valid Bilibili XML danmaku with escaping")
    func testExportDanmakuXML() {
        let items = [
            DanmakuItem(
                id: 1001,
                progressMs: 12500,
                mode: .scroll,
                fontSize: 25,
                colorRGB: 0xFFFFFF,
                content: "A & B <test>",
                ctime: 1700000000,
                midHash: "abc123"
            ),
            DanmakuItem(
                id: 1002,
                progressMs: 30000,
                mode: .top,
                fontSize: 18,
                colorRGB: 0xFF0000,
                content: "高能预警",
                ctime: 1700000005,
                midHash: "def456"
            ),
        ]

        let xml = OfflineMediaAssetFormatter.formatDanmakuXML(items, cid: 88888)
        #expect(xml.contains("<chatid>88888</chatid>"))
        #expect(xml.contains("12.500,1,25,16777215,1700000000,0,abc123,1001"))
        #expect(xml.contains("A &amp; B &lt;test&gt;"))
        #expect(xml.contains("30.000,5,18,16711680,1700000005,0,def456,1002"))
    }

    @Test("OfflineMediaAssetFormatter round-trips WebVTT subtitle cues")
    func testWebVTTRoundTrip() {
        let cues = [
            SubtitleCue(id: 0, from: 1.25, to: 4.5, content: "第一行字幕"),
            SubtitleCue(id: 1, from: 65.0, to: 70.125, content: "第二行\n多行字幕"),
        ]
        let vtt = OfflineMediaAssetFormatter.formatWebVTT(cues)
        #expect(vtt.hasPrefix("WEBVTT"))
        #expect(vtt.contains("00:00:01.250 --> 00:00:04.500"))
        #expect(vtt.contains("00:01:05.000 --> 00:01:10.125"))

        let parsed = OfflineMediaAssetFormatter.parseWebVTT(vtt)
        #expect(parsed.count == 2)
        #expect(parsed[0].content == "第一行字幕")
        #expect(parsed[1].content == "第二行\n多行字幕")
        #expect(abs(parsed[1].from - 65.0) < 0.01)
    }

    @Test("OfflineMediaAssetFormatter round-trips Bilibili XML danmaku")
    func testDanmakuXMLRoundTrip() {
        let items = [
            DanmakuItem(
                id: 2002,
                progressMs: 42500,
                mode: .bottom,
                fontSize: 22,
                colorRGB: 0x00FF00,
                content: "底部字幕 \"quoted\" & 'single'",
                ctime: 1700000020,
                midHash: "hash2"
            ),
            DanmakuItem(
                id: 2001,
                progressMs: 8250,
                mode: .scroll,
                fontSize: 25,
                colorRGB: 0xFFFFFF,
                content: "A & B <test>",
                ctime: 1700000010,
                midHash: "hash1"
            ),
            DanmakuItem(
                id: 2003,
                progressMs: 15000,
                mode: .top,
                fontSize: 28,
                colorRGB: 0xFF0000,
                content: "顶部高能",
                ctime: 1700000015,
                midHash: "hash3"
            ),
        ]

        let xml = OfflineMediaAssetFormatter.formatDanmakuXML(items, cid: 99999)
        let parsed = OfflineMediaAssetFormatter.parseDanmakuXML(xml)

        #expect(parsed.count == 3)
        #expect(parsed[0].id == 2001)
        #expect(parsed[0].progressMs == 8250)
        #expect(parsed[0].mode == .scroll)
        #expect(parsed[0].content == "A & B <test>")
        #expect(parsed[1].id == 2003)
        #expect(parsed[1].mode == .top)
        #expect(parsed[2].id == 2002)
        #expect(parsed[2].mode == .bottom)
        #expect(parsed[2].content == "底部字幕 \"quoted\" & 'single'")
        #expect(parsed[2].colorRGB == 0x00FF00)
    }

    @Test("VideoService decodes multi-section ugc_season and navigates episodes")
    func testUgcSeasonDecodingAndNavigation() throws {
        let json = """
        {
          "bvid": "BV1SEAS0001",
          "aid": 1001,
          "cid": 10001,
          "title": "合集第 1 集",
          "desc": "测试合集",
          "pic": "",
          "duration": 180,
          "pubdate": 1700000000,
          "owner": {"mid": 42, "name": "测试UP", "face": ""},
          "stat": {"view": 100, "danmaku": 10, "reply": 5, "favorite": 2, "coin": 1, "share": 0, "like": 20},
          "pages": [{"cid": 10001, "page": 1, "part": "P1", "duration": 180}],
          "ugc_season": {
            "id": 9001,
            "title": "Swift 6 实战合集",
            "cover": "",
            "mid": 42,
            "intro": "系列教程",
            "ep_count": 3,
            "sections": [
              {
                "id": 10,
                "season_id": 9001,
                "title": "基础篇",
                "episodes": [
                  {"id": 501, "aid": 1001, "cid": 10001, "bvid": "BV1SEAS0001", "title": "合集第 1 集", "arc": {"duration": 180, "pic": "", "pubdate": 1700000000}},
                  {"id": 502, "aid": 1002, "cid": 10002, "bvid": "BV1SEAS0002", "title": "合集第 2 集", "arc": {"duration": 240, "pic": "", "pubdate": 1700000100}}
                ]
              },
              {
                "id": 11,
                "season_id": 9001,
                "title": "进阶篇",
                "episodes": [
                  {"id": 503, "aid": 1003, "cid": 10003, "bvid": "BV1SEAS0003", "title": "合集第 3 集", "arc": {"duration": 300, "pic": "", "pubdate": 1700000200}}
                ]
              }
            ]
          }
        }
        """
        let detail = try VideoService.decodeDetail(from: Data(json.utf8), fallbackBvid: "BV1SEAS0001")
        let season = try #require(detail.ugcSeason)
        #expect(season.title == "Swift 6 实战合集")
        #expect(season.sections.count == 2)
        #expect(season.allEpisodes.count == 3)
        #expect(season.indexOf(bvid: "BV1SEAS0001", aid: 1001) == 0)
        let next1 = try #require(season.nextEpisode(afterBvid: "BV1SEAS0001", aid: 1001))
        #expect(next1.bvid == "BV1SEAS0002")
        let next2 = try #require(season.nextEpisode(afterBvid: "BV1SEAS0002", aid: 1002))
        #expect(next2.bvid == "BV1SEAS0003")
        #expect(season.nextEpisode(afterBvid: "BV1SEAS0003", aid: 1003) == nil)
        let card = next2.toVideoCardItem(fallbackOwner: detail.owner)
        #expect(card.bvid == "BV1SEAS0003")
        #expect(card.owner.name == "测试UP")
        #expect(card.duration == 300)
    }
}
