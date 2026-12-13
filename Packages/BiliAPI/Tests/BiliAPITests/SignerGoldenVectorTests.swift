import Foundation
import Testing
import BiliAPI

private struct SignGoldenVectors: Decodable {
    struct WbiVector: Decodable {
        let imgKey: String
        let subKey: String
        let expectedMixinKey: String
        let inputParams: [String: String]
        let wts: Int
        let expectedQuery: String
        let expectedWRid: String

        private enum CodingKeys: String, CodingKey {
            case imgKey = "img_key"
            case subKey = "sub_key"
            case expectedMixinKey = "expected_mixin_key"
            case inputParams = "input_params"
            case wts
            case expectedQuery = "expected_query"
            case expectedWRid = "expected_w_rid"
        }
    }

    struct AppSignVector: Decodable {
        let appkey: String
        let appsec: String
        let inputParams: [String: String]
        let ts: Int
        let expectedQuery: String
        let expectedSign: String

        private enum CodingKeys: String, CodingKey {
            case appkey
            case appsec
            case inputParams = "input_params"
            case ts
            case expectedQuery = "expected_query"
            case expectedSign = "expected_sign"
        }
    }

    let wbi: WbiVector
    let appSign: AppSignVector

    private enum CodingKeys: String, CodingKey {
        case wbi
        case appSign = "app_sign"
    }
}

private func loadGoldenVectors() throws -> SignGoldenVectors {
    guard let url = Bundle.module.url(
        forResource: "sign_golden_vectors",
        withExtension: "json",
        subdirectory: "Fixtures"
    ) else {
        throw BiliAPIError.decodingFailed("Missing Fixtures/sign_golden_vectors.json in test bundle")
    }
    let data = try Data(contentsOf: url)
    return try JSONDecoder().decode(SignGoldenVectors.self, from: data)
}

@Test("WbiSigner matches golden vector mixinKey, query filtering, and w_rid")
func wbiSignerMatchesGoldenVector() throws {
    let vectors = try loadGoldenVectors()
    let wbi = vectors.wbi

    let computedMixinKey = WbiSigner.mixinKey(imgKey: wbi.imgKey, subKey: wbi.subKey)
    #expect(computedMixinKey == wbi.expectedMixinKey)

    let extractedImg = WbiSigner.extractKey(from: "https://i0.hdslb.com/bfs/wbi/\(wbi.imgKey).png")
    let extractedSub = WbiSigner.extractKey(from: "https://i0.hdslb.com/bfs/wbi/\(wbi.subKey).png")
    #expect(extractedImg == wbi.imgKey)
    #expect(extractedSub == wbi.subKey)

    let signed = WbiSigner.sign(
        params: wbi.inputParams,
        mixinKey: computedMixinKey,
        wts: wbi.wts
    )
    #expect(signed.encodedQueryWithoutSignature == wbi.expectedQuery)
    #expect(signed.wRid == wbi.expectedWRid)
    #expect(signed.signedQuery == "\(wbi.expectedQuery)&w_rid=\(wbi.expectedWRid)")
    #expect(WbiSigner.filterValue("a!b'c(d)e*f") == "abcdef")
}

@Test("WbiSigner caches mixinKey per calendar day and supports invalidation")
func wbiSignerDailyCache() async throws {
    let vectors = try loadGoldenVectors()
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current

    let signer = WbiSigner(calendar: calendar)
    let day1 = Date(timeIntervalSince1970: 1_702_200_000)
    let sameDayLater = day1.addingTimeInterval(3_600)
    let nextDay = day1.addingTimeInterval(86_400)

    let updated = await signer.updateKeys(
        imgURL: "https://i0.hdslb.com/bfs/wbi/\(vectors.wbi.imgKey).png",
        subURL: "https://i0.hdslb.com/bfs/wbi/\(vectors.wbi.subKey).png",
        now: day1
    )
    #expect(updated == vectors.wbi.expectedMixinKey)
    #expect(await signer.currentMixinKey(now: sameDayLater) == vectors.wbi.expectedMixinKey)
    #expect(await signer.currentMixinKey(now: nextDay) == nil)

    await signer.updateKeys(imgKey: vectors.wbi.imgKey, subKey: vectors.wbi.subKey, now: day1)
    await signer.invalidate()
    #expect(await signer.currentMixinKey(now: day1) == nil)
}

@Test("AppSigner matches golden vector query sorting and sign")
func appSignerMatchesGoldenVector() throws {
    let vectors = try loadGoldenVectors()
    let app = vectors.appSign

    let signed = AppSigner.sign(
        params: app.inputParams,
        appKey: app.appkey,
        appSec: app.appsec,
        ts: app.ts
    )
    #expect(signed.encodedQueryWithoutSignature == app.expectedQuery)
    #expect(signed.sign == app.expectedSign)
    #expect(signed.signedQuery == "\(app.expectedQuery)&sign=\(app.expectedSign)")
}

@Test("AppSigner preserves special characters and expands array parameters")
func appSignerPreservesSpecialCharsAndArrayParams() {
    let signed = AppSigner.sign(
        multiParams: [
            "tag": ["a!", "b*"],
            "note": ["hello world"],
        ],
        appKey: BiliAppCreds.appKey,
        appSec: BiliAppCreds.appSec,
        ts: 1_702_200_000
    )

    #expect(signed.encodedQueryWithoutSignature.contains("note=hello%20world"))
    #expect(signed.encodedQueryWithoutSignature.contains("tag=a%21&tag=b%2A"))
    #expect(signed.sign.count == 32)
}
