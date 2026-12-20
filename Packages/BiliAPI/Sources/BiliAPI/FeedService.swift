import Foundation

private struct RecommendedFeedPayload: Decodable, Sendable {
    struct Item: Decodable, Sendable {
        let id: Int64?
        let bvid: String?
        let cid: Int64?
        let goto: String?
        let title: String?
        let pic: String?
        let duration: Int?
        let pubdate: Int64?
        let isFollowed: Int?
        let owner: VideoOwner?
        let stat: VideoStat?

        private enum CodingKeys: String, CodingKey {
            case id, bvid, cid, goto, title, pic, duration, pubdate, owner, stat
            case isFollowed = "is_followed"
        }
    }

    let item: [Item]?
}

private struct AppRecommendedFeedPayload: Decodable, Sendable {
    struct PlayerArgs: Decodable, Sendable {
        let aid: Int64?
        let cid: Int64?
        let duration: Int?
    }

    struct Args: Decodable, Sendable {
        let upId: Int64?
        let upName: String?
        let aid: Int64?

        private enum CodingKeys: String, CodingKey {
            case upId = "up_id"
            case upName = "up_name"
            case aid
        }
    }

    struct Mask: Decodable, Sendable {
        struct Avatar: Decodable, Sendable {
            let cover: String?
            let upId: Int64?

            private enum CodingKeys: String, CodingKey {
                case cover
                case upId = "up_id"
            }
        }
        let avatar: Avatar?
    }

    struct RcmdReasonStyle: Decodable, Sendable {
        let text: String?
    }

    struct Item: Decodable, Sendable {
        let cardGoto: String?
        let goto: String?
        let param: String?
        let bvid: String?
        let title: String?
        let cover: String?
        let coverLeftText1: String?
        let coverLeftText2: String?
        let coverRightText: String?
        let canPlay: Int?
        let adInfo: EmptyResponseData?
        let playerArgs: PlayerArgs?
        let args: Args?
        let mask: Mask?
        let rcmdReason: String?
        let rcmdReasonStyle: RcmdReasonStyle?

        private enum CodingKeys: String, CodingKey {
            case cardGoto = "card_goto"
            case goto, param, bvid, title, cover
            case coverLeftText1 = "cover_left_text_1"
            case coverLeftText2 = "cover_left_text_2"
            case coverRightText = "cover_right_text"
            case canPlay = "can_play"
            case adInfo = "ad_info"
            case playerArgs = "player_args"
            case args, mask
            case rcmdReason = "rcmd_reason"
            case rcmdReasonStyle = "rcmd_reason_style"
        }
    }

    let items: [Item]?
}

private struct PopularFeedPayload: Decodable, Sendable {
    struct Item: Decodable, Sendable {
        let aid: Int64?
        let bvid: String?
        let cid: Int64?
        let title: String?
        let pic: String?
        let duration: Int?
        let pubdate: Int64?
        let owner: VideoOwner?
        let stat: VideoStat?
    }

    let list: [Item]?
}

public enum RankingCategory: Int, CaseIterable, Identifiable, Sendable {
    case all = 0
    case douga = 1
    case music = 3
    case dance = 129
    case game = 4
    case knowledge = 36
    case tech = 188
    case life = 160
    case food = 211
    case kichiku = 119

    public var id: Int { rawValue }

    public var displayName: String {
        switch self {
        case .all: return "全站"
        case .douga: return "动画"
        case .music: return "音乐"
        case .dance: return "舞蹈"
        case .game: return "游戏"
        case .knowledge: return "知识"
        case .tech: return "科技"
        case .life: return "生活"
        case .food: return "美食"
        case .kichiku: return "鬼畜"
        }
    }
}

public struct PopularWeeklyIssue: Identifiable, Hashable, Sendable {
    public var id: Int { number }
    public let number: Int
    public let subject: String
    public let name: String

    public init(number: Int, subject: String, name: String) {
        self.number = number
        self.subject = subject
        self.name = name
    }
}

public struct FeedService: Sendable {
    public let client: BiliClient

    public init(client: BiliClient) {
        self.client = client
    }

    public func fetchRecommended(
        ps: Int = 12,
        freshIdx: Int = 1,
        desktop: Bool = true,
        isRefresh: Bool = false
    ) async throws -> [VideoCardItem] {
        guard let url = URL(string: "\(BiliHost.api)/x/web-interface/wbi/index/top/feed/rcmd") else {
            throw BiliAPIError.invalidURL
        }

        let freshType: Int
        if freshIdx <= 0 {
            freshType = 0
        } else if isRefresh {
            freshType = 3
        } else {
            freshType = 4
        }

        var queryItems: [SignedQueryItem] = [
            SignedQueryItem(name: "ps", value: String(ps)),
            SignedQueryItem(name: "fresh_idx", value: String(freshIdx)),
            SignedQueryItem(name: "fresh_idx_1h", value: String(freshIdx)),
            SignedQueryItem(name: "fresh_type", value: String(freshType)),
        ]

        if desktop {
            queryItems.append(contentsOf: [
                SignedQueryItem(name: "plat", value: "1"),
                SignedQueryItem(name: "feed_version", value: "V1"),
                SignedQueryItem(name: "x_num", value: "3"),
                SignedQueryItem(name: "y_num", value: "4"),
                SignedQueryItem(name: "pc_wx_install", value: "0"),
                SignedQueryItem(name: "pc_wx_gm_install", value: "0"),
            ])
        } else {
            queryItems.append(contentsOf: [
                SignedQueryItem(name: "version", value: "1"),
                SignedQueryItem(name: "feed_version", value: "V8"),
                SignedQueryItem(name: "homepage_ver", value: "1"),
                SignedQueryItem(name: "brush", value: String(freshIdx)),
            ])
        }

        let payload: RecommendedFeedPayload = try await client.request(
            url: url,
            method: .get,
            queryItems: queryItems,
            role: .recommend,
            signing: .wbi
        )

        let rawItems = payload.item ?? []
        return rawItems.compactMap { item -> VideoCardItem? in
            guard item.goto == "av" else { return nil }
            let aid = item.id ?? 0
            let bvid = BiliIdConverter.resolveBvid(bvid: item.bvid ?? "", aid: aid)
            guard !bvid.isEmpty || aid > 0 else { return nil }
            return VideoCardItem(
                bvid: bvid,
                aid: aid,
                cid: item.cid ?? 0,
                title: item.title ?? "",
                pic: item.pic ?? "",
                duration: item.duration ?? 0,
                pubdate: item.pubdate ?? 0,
                owner: item.owner ?? VideoOwner(),
                stat: item.stat ?? VideoStat(),
                isFollowed: (item.isFollowed ?? 0) == 1
            )
        }
    }

    /// App 端推荐流（参考 PiliPlus VideoHttp.rcmdVideoListApp: https://app.bilibili.com/x/v2/feed/index）
    public func fetchRecommendedApp(freshIdx: Int = 1) async throws -> [VideoCardItem] {
        guard let url = URL(string: "\(BiliHost.app)/x/v2/feed/index") else {
            throw BiliAPIError.invalidURL
        }
        let idx = max(1, freshIdx)
        let queryItems: [SignedQueryItem] = [
            SignedQueryItem(name: "build", value: "8430300"),
            SignedQueryItem(name: "column", value: "2"),
            SignedQueryItem(name: "flush", value: "8"),
            SignedQueryItem(name: "fnval", value: "976"),
            SignedQueryItem(name: "force_host", value: "2"),
            SignedQueryItem(name: "fourk", value: "1"),
            SignedQueryItem(name: "idx", value: String(idx)),
            SignedQueryItem(name: "mobi_app", value: "android_i"),
            SignedQueryItem(name: "platform", value: "android"),
            SignedQueryItem(name: "pull", value: idx == 1 ? "true" : "false"),
            SignedQueryItem(name: "qn", value: "32"),
        ]

        let payload: AppRecommendedFeedPayload = try await client.request(
            url: url,
            method: .get,
            queryItems: queryItems,
            role: .recommend,
            signing: .app()
        )

        return (payload.items ?? []).compactMap { item -> VideoCardItem? in
            if item.cardGoto == "ad_av" || item.cardGoto == "ad_web_s" || item.adInfo != nil {
                return nil
            }
            if let canPlay = item.canPlay, canPlay != 1 {
                return nil
            }
            let goto = item.goto ?? item.cardGoto ?? ""
            guard goto == "av" else { return nil }
            let aid = item.playerArgs?.aid ?? item.args?.aid ?? Int64(item.param ?? "") ?? 0
            let bvid = BiliIdConverter.resolveBvid(bvid: item.bvid ?? "", aid: aid)
            guard !bvid.isEmpty || aid > 0 else { return nil }
            let duration = item.playerArgs?.duration ?? BiliDurationParser.parse(item.coverRightText ?? "")
            let viewCount = Self.parseCompactCount(item.coverLeftText1)
            let danmakuCount = Self.parseCompactCount(item.coverLeftText2)
            let reason = (item.rcmdReasonStyle?.text ?? item.rcmdReason ?? "")
            let followed = reason.contains("已关注")
            return VideoCardItem(
                bvid: bvid,
                aid: aid,
                cid: item.playerArgs?.cid ?? 0,
                title: item.title ?? "",
                pic: item.cover ?? "",
                duration: duration,
                pubdate: 0,
                owner: VideoOwner(
                    mid: item.args?.upId ?? item.mask?.avatar?.upId ?? 0,
                    name: item.args?.upName ?? "",
                    face: item.mask?.avatar?.cover ?? ""
                ),
                stat: VideoStat(view: viewCount, danmaku: danmakuCount),
                isFollowed: followed
            )
        }
    }

    private static func parseCompactCount(_ raw: String?) -> Int64 {
        guard let raw else { return 0 }
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty { return 0 }
        if cleaned.hasSuffix("万") {
            let numStr = String(cleaned.dropLast())
            if let val = Double(numStr) { return Int64(val * 10_000) }
        } else if cleaned.hasSuffix("亿") {
            let numStr = String(cleaned.dropLast())
            if let val = Double(numStr) { return Int64(val * 100_000_000) }
        }
        return Int64(cleaned) ?? 0
    }

    public func fetchPopular(page: Int = 1, pageSize: Int = 20) async throws -> [VideoCardItem] {
        guard let url = URL(string: "\(BiliHost.api)/x/web-interface/popular") else {
            throw BiliAPIError.invalidURL
        }

        let queryItems = [
            SignedQueryItem(name: "pn", value: String(page)),
            SignedQueryItem(name: "ps", value: String(pageSize)),
        ]

        let payload: PopularFeedPayload = try await client.request(
            url: url,
            method: .get,
            queryItems: queryItems,
            role: .recommend,
            signing: .none
        )

        return Self.mapPopularList(payload.list)
    }

    public func fetchRanking(rid: Int = 0) async throws -> [VideoCardItem] {
        guard let url = URL(string: "\(BiliHost.api)/x/web-interface/ranking/v2") else {
            throw BiliAPIError.invalidURL
        }

        let payload: PopularFeedPayload = try await client.request(
            url: url,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "rid", value: String(rid)),
                SignedQueryItem(name: "type", value: "all"),
            ],
            role: .recommend,
            signing: .wbi
        )

        return Self.mapPopularList(payload.list)
    }

    public func fetchWeeklySeriesList() async throws -> [PopularWeeklyIssue] {
        guard let url = URL(string: "\(BiliHost.api)/x/web-interface/popular/series/list") else {
            throw BiliAPIError.invalidURL
        }

        struct WeeklyListPayload: Decodable, Sendable {
            struct Entry: Decodable, Sendable {
                let number: Int
                let subject: String?
                let name: String?
            }
            let list: [Entry]?
        }

        let payload: WeeklyListPayload = try await client.request(
            url: url,
            method: .get,
            role: .recommend,
            signing: .none
        )

        return (payload.list ?? []).map { entry in
            PopularWeeklyIssue(
                number: entry.number,
                subject: entry.subject ?? "",
                name: entry.name ?? "第 \(entry.number) 期"
            )
        }
    }

    public func fetchWeeklyDetail(number: Int) async throws -> [VideoCardItem] {
        guard number > 0 else { return [] }
        guard let url = URL(string: "\(BiliHost.api)/x/web-interface/popular/series/one") else {
            throw BiliAPIError.invalidURL
        }

        let payload: PopularFeedPayload = try await client.request(
            url: url,
            method: .get,
            queryItems: [SignedQueryItem(name: "number", value: String(number))],
            role: .recommend,
            signing: .none
        )

        return Self.mapPopularList(payload.list)
    }

    public func fetchPreciousVideos() async throws -> [VideoCardItem] {
        guard let url = URL(string: "\(BiliHost.api)/x/web-interface/popular/precious") else {
            throw BiliAPIError.invalidURL
        }

        let payload: PopularFeedPayload = try await client.request(
            url: url,
            method: .get,
            queryItems: [SignedQueryItem(name: "page_size", value: "100")],
            role: .recommend,
            signing: .none
        )

        return Self.mapPopularList(payload.list)
    }

    public func fetchRegionDynamic(rid: Int, ps: Int = 24) async throws -> [VideoCardItem] {
        // 1. Prefer partition ranking/v2 (WBI-signed) for high-quality partition recommendations
        if let ranked = try? await fetchRanking(rid: rid), !ranked.isEmpty {
            return Array(ranked.prefix(max(ps, 30)))
        }

        // 2. Fallback to /x/web-interface/newlist (supports all partitions including anime/guochuang)
        struct RegionArchivesPayload: Decodable, Sendable {
            let archives: [PopularFeedPayload.Item]?
        }

        if let newlistURL = URL(string: "\(BiliHost.api)/x/web-interface/newlist") {
            if let payload: RegionArchivesPayload = try? await client.request(
                url: newlistURL,
                method: .get,
                queryItems: [
                    SignedQueryItem(name: "rid", value: String(rid)),
                    SignedQueryItem(name: "pn", value: "1"),
                    SignedQueryItem(name: "ps", value: String(ps)),
                ],
                role: .recommend,
                signing: .none
            ) {
                let mapped = Self.mapPopularList(payload.archives)
                if !mapped.isEmpty {
                    return mapped
                }
            }
        }

        // 3. Final fallback to /x/web-interface/region/feed/rcmd
        guard let rcmdURL = URL(string: "\(BiliHost.api)/x/web-interface/region/feed/rcmd") else {
            throw BiliAPIError.invalidURL
        }
        let payload: RegionArchivesPayload = try await client.request(
            url: rcmdURL,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "display_id", value: "1"),
                SignedQueryItem(name: "request_cnt", value: String(ps)),
                SignedQueryItem(name: "from_region", value: String(rid)),
            ],
            role: .recommend,
            signing: .wbi
        )
        return Self.mapPopularList(payload.archives)
    }

    private static func mapPopularList(_ rawList: [PopularFeedPayload.Item]?) -> [VideoCardItem] {
        (rawList ?? []).compactMap { item -> VideoCardItem? in
            let aid = item.aid ?? 0
            let bvid = BiliIdConverter.resolveBvid(bvid: item.bvid ?? "", aid: aid)
            guard !bvid.isEmpty || aid > 0 else { return nil }
            return VideoCardItem(
                bvid: bvid,
                aid: aid,
                cid: item.cid ?? 0,
                title: item.title ?? "",
                pic: item.pic ?? "",
                duration: item.duration ?? 0,
                pubdate: item.pubdate ?? 0,
                owner: item.owner ?? VideoOwner(),
                stat: item.stat ?? VideoStat()
            )
        }
    }
}
