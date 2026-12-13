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
        let owner: VideoOwner?
        let stat: VideoStat?
    }

    let item: [Item]?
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
            let bvid = item.bvid ?? ""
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
            let bvid = item.bvid ?? ""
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
