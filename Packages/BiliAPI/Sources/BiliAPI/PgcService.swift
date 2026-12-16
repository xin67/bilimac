import Foundation
import BiliWire

private struct PgcEnvelope<T: Decodable & Sendable>: Decodable, Sendable {
    let code: Int
    let message: String?
    let result: T?
    let data: T?
}

private struct PgcIndexResultPayload: Decodable, Sendable {
    struct Entry: Decodable, Sendable {
        let seasonId: Int64?
        let mediaId: Int64?
        let title: String?
        let cover: String?
        let badge: String?
        let indexShow: String?
        let score: String?
        let order: String?
        let subTitle: String?

        private enum CodingKeys: String, CodingKey {
            case seasonId = "season_id"
            case mediaId = "media_id"
            case title
            case cover
            case badge
            case indexShow = "index_show"
            case score
            case order
            case subTitle = "subTitle"
        }
    }

    let hasNext: Int?
    let list: [Entry]?

    private enum CodingKeys: String, CodingKey {
        case hasNext = "has_next"
        case list
    }
}

private struct PgcFollowListPayload: Decodable, Sendable {
    struct Entry: Decodable, Sendable {
        let seasonId: Int64?
        let mediaId: Int64?
        let title: String?
        let cover: String?
        let badge: String?
        let progress: String?
        let evaluate: String?

        private enum CodingKeys: String, CodingKey {
            case seasonId = "season_id"
            case mediaId = "media_id"
            case title
            case cover
            case badge
            case progress
            case evaluate
        }
    }

    let list: [Entry]?
    let total: Int?
    let pn: Int?
    let ps: Int?
}

private struct PgcSeasonDetailPayload: Decodable, Sendable {
    struct Rating: Decodable, Sendable {
        let score: Double?
        let count: Int64?
    }

    struct Area: Decodable, Sendable {
        let name: String?
    }

    struct NewEp: Decodable, Sendable {
        let desc: String?
    }

    struct Publish: Decodable, Sendable {
        let pubTimeShow: String?

        private enum CodingKeys: String, CodingKey {
            case pubTimeShow = "pub_time_show"
        }
    }

    struct Progress: Decodable, Sendable {
        let lastEpId: Int64?
        let lastTime: Int?

        private enum CodingKeys: String, CodingKey {
            case lastEpId = "last_ep_id"
            case lastTime = "last_time"
        }
    }

    struct UserStatus: Decodable, Sendable {
        let follow: Int?
        let followStatus: Int?
        let progress: Progress?

        private enum CodingKeys: String, CodingKey {
            case follow
            case followStatus = "follow_status"
            case progress
        }
    }

    struct StatRaw: Decodable, Sendable {
        let views: Int64?
        let danmakus: Int64?
        let likes: Int64?
        let coins: Int64?
        let favorite: Int64?
        let favorites: Int64?
        let share: Int64?
        let reply: Int64?
        let follow: Int64?
    }

    struct SeasonRaw: Decodable, Sendable {
        let seasonId: Int64?
        let seasonTitle: String?
        let cover: String?
        let badge: String?

        private enum CodingKeys: String, CodingKey {
            case seasonId = "season_id"
            case seasonTitle = "season_title"
            case cover
            case badge
        }
    }

    struct EpisodeRaw: Decodable, Sendable {
        let id: Int64?
        let epId: Int64?
        let aid: Int64?
        let cid: Int64?
        let bvid: String?
        let title: String?
        let longTitle: String?
        let showTitle: String?
        let cover: String?
        let badge: String?
        let duration: Int?
        let pubTime: Int64?
        let shareCopy: String?

        private enum CodingKeys: String, CodingKey {
            case id
            case epId = "ep_id"
            case aid
            case cid
            case bvid
            case title
            case longTitle = "long_title"
            case showTitle = "show_title"
            case cover
            case badge
            case duration
            case pubTime = "pub_time"
            case shareCopy = "share_copy"
        }
    }

    struct SectionRaw: Decodable, Sendable {
        let id: Int64?
        let title: String?
        let type: Int?
        let episodes: [EpisodeRaw]?
    }

    let seasonId: Int64?
    let mediaId: Int64?
    let type: Int?
    let title: String?
    let seasonTitle: String?
    let subtitle: String?
    let evaluate: String?
    let actors: String?
    let cover: String?
    let badge: String?
    let newEp: NewEp?
    let publish: Publish?
    let rating: Rating?
    let areas: [Area]?
    let styles: [String]?
    let userStatus: UserStatus?
    let stat: StatRaw?
    let episodes: [EpisodeRaw]?
    let seasons: [SeasonRaw]?
    let section: [SectionRaw]?

    private enum CodingKeys: String, CodingKey {
        case seasonId = "season_id"
        case mediaId = "media_id"
        case type
        case title
        case seasonTitle = "season_title"
        case subtitle
        case evaluate
        case actors
        case cover
        case badge
        case newEp = "new_ep"
        case publish
        case rating
        case areas
        case styles
        case userStatus = "user_status"
        case stat
        case episodes
        case seasons
        case section
    }
}

public struct PgcService: Sendable {
    public let client: BiliClient

    public init(client: BiliClient) {
        self.client = client
    }

    public func fetchIndex(
        seasonType: PgcSeasonType = .anime,
        page: Int = 1,
        pageSize: Int = 20
    ) async throws -> PgcIndexPage {
        guard let url = URL(string: "\(BiliHost.api)/pgc/season/index/result") else {
            throw BiliAPIError.invalidURL
        }

        let queryItems = [
            SignedQueryItem(name: "season_type", value: String(seasonType.rawValue)),
            SignedQueryItem(name: "type", value: "1"),
            SignedQueryItem(name: "order", value: "2"),
            SignedQueryItem(name: "sort", value: "0"),
            SignedQueryItem(name: "page", value: String(max(1, page))),
            SignedQueryItem(name: "pagesize", value: String(max(1, pageSize))),
        ]

        let (data, _) = try await client.sendRaw(
            url: url,
            method: .get,
            queryItems: queryItems,
            headers: ["Referer": "\(BiliHost.web)/"],
            role: .recommend,
            signing: .none
        )

        let envelope = try JSONDecoder().decode(PgcEnvelope<PgcIndexResultPayload>.self, from: data)
        guard envelope.code == 0 else {
            throw BiliAPIError.apiError(code: envelope.code, message: envelope.message ?? "PGC 索引请求失败")
        }

        let payload = envelope.data ?? envelope.result
        let items = (payload?.list ?? []).compactMap { entry -> PgcCardItem? in
            guard let seasonId = entry.seasonId, seasonId > 0 else { return nil }
            return PgcCardItem(
                seasonId: seasonId,
                mediaId: entry.mediaId ?? 0,
                title: entry.title ?? "",
                cover: entry.cover ?? "",
                badge: entry.badge ?? "",
                indexShow: entry.indexShow ?? "",
                score: entry.score ?? entry.order ?? "",
                subtitle: entry.subTitle ?? ""
            )
        }

        return PgcIndexPage(items: items, hasNext: (payload?.hasNext ?? 0) == 1)
    }

    public func fetchFollowList(
        mid: Int64,
        type: Int = 1,
        page: Int = 1,
        pageSize: Int = 20
    ) async throws -> PgcFollowPage {
        guard mid > 0 else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.api)/x/space/bangumi/follow/list") else {
            throw BiliAPIError.invalidURL
        }

        let payload: PgcFollowListPayload = try await client.request(
            url: url,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "vmid", value: String(mid)),
                SignedQueryItem(name: "type", value: String(type)),
                SignedQueryItem(name: "pn", value: String(max(1, page))),
                SignedQueryItem(name: "ps", value: String(max(1, pageSize))),
            ],
            role: .main,
            signing: .none
        )

        let items = (payload.list ?? []).compactMap { entry -> PgcCardItem? in
            guard let seasonId = entry.seasonId, seasonId > 0 else { return nil }
            return PgcCardItem(
                seasonId: seasonId,
                mediaId: entry.mediaId ?? 0,
                title: entry.title ?? "",
                cover: entry.cover ?? "",
                badge: entry.badge ?? "",
                indexShow: entry.progress ?? "",
                subtitle: entry.evaluate ?? ""
            )
        }
        let total = payload.total ?? items.count
        let pn = payload.pn ?? page
        let ps = payload.ps ?? pageSize
        return PgcFollowPage(items: items, total: total, hasMore: pn * ps < total && !items.isEmpty)
    }

    public func fetchSeasonDetail(seasonId: Int64? = nil, epId: Int64? = nil) async throws -> PgcSeasonDetail {
        guard (seasonId ?? 0) > 0 || (epId ?? 0) > 0 else {
            throw BiliAPIError.apiError(code: -400, message: "无效的番剧 ID")
        }
        guard let url = URL(string: "\(BiliHost.api)/pgc/view/web/season") else {
            throw BiliAPIError.invalidURL
        }

        var queryItems: [SignedQueryItem] = []
        if let seasonId, seasonId > 0 {
            queryItems.append(SignedQueryItem(name: "season_id", value: String(seasonId)))
        } else if let epId, epId > 0 {
            queryItems.append(SignedQueryItem(name: "ep_id", value: String(epId)))
        }

        let (data, _) = try await client.sendRaw(
            url: url,
            method: .get,
            queryItems: queryItems,
            headers: ["Referer": "\(BiliHost.web)/"],
            role: .main,
            signing: .none
        )

        let envelope = try JSONDecoder().decode(PgcEnvelope<PgcSeasonDetailPayload>.self, from: data)
        guard envelope.code == 0, let payload = envelope.result ?? envelope.data else {
            throw BiliAPIError.apiError(code: envelope.code, message: envelope.message ?? "加载番剧详情失败")
        }

        func convertEpisode(_ raw: PgcSeasonDetailPayload.EpisodeRaw) -> PgcEpisode? {
            let resolvedId = raw.id ?? raw.epId ?? 0
            guard resolvedId > 0 else { return nil }
            return PgcEpisode(
                epId: resolvedId,
                aid: raw.aid ?? 0,
                cid: raw.cid ?? 0,
                bvid: raw.bvid ?? "",
                title: raw.title ?? "第 \(resolvedId) 话",
                longTitle: raw.longTitle ?? "",
                showTitle: raw.showTitle ?? "",
                cover: raw.cover ?? "",
                badge: raw.badge ?? "",
                duration: raw.duration ?? 0,
                pubTime: raw.pubTime ?? 0,
                shareCopy: raw.shareCopy ?? ""
            )
        }

        let episodes = (payload.episodes ?? []).compactMap(convertEpisode)

        let seasons = (payload.seasons ?? []).compactMap { raw -> PgcSeasonBrief? in
            guard let sid = raw.seasonId, sid > 0 else { return nil }
            return PgcSeasonBrief(
                seasonId: sid,
                seasonTitle: raw.seasonTitle ?? "第 \(sid) 季",
                cover: raw.cover ?? "",
                badge: raw.badge ?? ""
            )
        }

        let sections = (payload.section ?? []).compactMap { raw -> PgcSection? in
            let eps = (raw.episodes ?? []).compactMap(convertEpisode)
            guard !eps.isEmpty else { return nil }
            return PgcSection(
                id: raw.id ?? Int64(raw.title?.hashValue ?? 0),
                title: raw.title ?? "相关内容",
                type: raw.type ?? 0,
                episodes: eps
            )
        }

        let stat = PgcStat(
            views: payload.stat?.views ?? 0,
            danmakus: payload.stat?.danmakus ?? 0,
            likes: payload.stat?.likes ?? 0,
            coins: payload.stat?.coins ?? 0,
            favorites: payload.stat?.favorite ?? payload.stat?.favorites ?? 0,
            share: payload.stat?.share ?? 0,
            reply: payload.stat?.reply ?? 0,
            follow: payload.stat?.follow ?? 0
        )

        let resolvedSeasonId = payload.seasonId ?? seasonId ?? 0
        var resolvedIsFollowed = (payload.userStatus?.follow ?? 0) == 1
        var resolvedFollowStatus = payload.userStatus?.followStatus ?? 2
        var resolvedLastEpId = payload.userStatus?.progress?.lastEpId ?? 0
        var resolvedLastTime = payload.userStatus?.progress?.lastTime ?? 0

        // `/pgc/view/web/season` is cached and omits per-user follow/progress status;
        // query `/pgc/view/web/season/user/status` (matching PiliPlus) for authoritative state.
        if resolvedSeasonId > 0,
           let userStatus = try? await fetchSeasonUserStatus(seasonId: resolvedSeasonId) {
            resolvedIsFollowed = userStatus.isFollowed
            if userStatus.followStatus > 0 {
                resolvedFollowStatus = userStatus.followStatus
            }
            if userStatus.lastEpId > 0 {
                resolvedLastEpId = userStatus.lastEpId
                resolvedLastTime = userStatus.lastTime
            }
        }

        return PgcSeasonDetail(
            seasonId: resolvedSeasonId,
            mediaId: payload.mediaId ?? 0,
            type: payload.type ?? 1,
            title: payload.title ?? "",
            seasonTitle: payload.seasonTitle ?? "",
            subtitle: payload.subtitle ?? "",
            evaluate: payload.evaluate ?? "",
            actors: payload.actors ?? "",
            cover: payload.cover ?? "",
            badge: payload.badge ?? "",
            newEpDesc: payload.newEp?.desc ?? "",
            pubTimeShow: payload.publish?.pubTimeShow ?? "",
            ratingScore: payload.rating?.score ?? 0,
            ratingCount: payload.rating?.count ?? 0,
            areas: (payload.areas ?? []).compactMap(\.name),
            styles: payload.styles ?? [],
            isFollowed: resolvedIsFollowed,
            followStatus: resolvedFollowStatus,
            lastEpId: resolvedLastEpId,
            lastTime: resolvedLastTime,
            stat: stat,
            episodes: episodes,
            seasons: seasons,
            sections: sections
        )
    }

    public struct PgcUserSeasonStatus: Sendable, Equatable {
        public let isFollowed: Bool
        public let followStatus: Int
        public let lastEpId: Int64
        public let lastTime: Int
    }

    public func fetchSeasonUserStatus(seasonId: Int64) async throws -> PgcUserSeasonStatus {
        guard seasonId > 0 else {
            throw BiliAPIError.apiError(code: -400, message: "无效的番剧 ID")
        }
        guard let url = URL(string: "\(BiliHost.api)/pgc/view/web/season/user/status") else {
            throw BiliAPIError.invalidURL
        }

        let (data, _) = try await client.sendRaw(
            url: url,
            method: .get,
            queryItems: [SignedQueryItem(name: "season_id", value: String(seasonId))],
            headers: ["Referer": "\(BiliHost.web)/bangumi/play/ss\(seasonId)"],
            role: .main,
            signing: .none
        )

        let envelope = try JSONDecoder().decode(
            PgcEnvelope<PgcSeasonDetailPayload.UserStatus>.self,
            from: data
        )
        guard envelope.code == 0, let status = envelope.result ?? envelope.data else {
            throw BiliAPIError.apiError(code: envelope.code, message: envelope.message ?? "获取追番状态失败")
        }

        return PgcUserSeasonStatus(
            isFollowed: (status.follow ?? 0) == 1,
            followStatus: status.followStatus ?? 2,
            lastEpId: status.progress?.lastEpId ?? 0,
            lastTime: status.progress?.lastTime ?? 0
        )
    }

    public func setFollow(seasonId: Int64, follow: Bool) async throws {
        guard seasonId > 0 else {
            throw BiliAPIError.apiError(code: -400, message: "无效的番剧 ID")
        }
        guard let creds = try await client.router.credentials(for: .main),
              creds.isLoggedIn,
              !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }

        let path = follow ? "/pgc/web/follow/add" : "/pgc/web/follow/del"
        guard let url = URL(string: "\(BiliHost.api)\(path)") else {
            throw BiliAPIError.invalidURL
        }

        let body = [
            "season_id=\(seasonId)",
            "csrf=\(BiliCrypto.rfc3986Encode(creds.csrf))",
        ].joined(separator: "&")

        let (data, _) = try await client.sendRaw(
            url: url,
            method: .post,
            headers: [
                "Content-Type": "application/x-www-form-urlencoded",
                "Origin": BiliHost.web,
                "Referer": "\(BiliHost.web)/",
            ],
            body: Data(body.utf8),
            role: .main,
            signing: .none
        )

        let envelope = try JSONDecoder().decode(PgcEnvelope<EmptyResponseData>.self, from: data)
        guard envelope.code == 0 else {
            throw BiliAPIError.apiError(code: envelope.code, message: envelope.message ?? "追番操作失败")
        }
    }

    /// Updates follow status: 1 = 想看, 2 = 在看, 3 = 看过
    public func updateFollowStatus(seasonId: Int64, status: Int) async throws {
        guard seasonId > 0 else {
            throw BiliAPIError.apiError(code: -400, message: "无效的番剧 ID")
        }
        guard let creds = try await client.router.credentials(for: .main),
              creds.isLoggedIn,
              !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }

        guard let url = URL(string: "\(BiliHost.api)/pgc/web/follow/status/update") else {
            throw BiliAPIError.invalidURL
        }

        let body = [
            "season_id=\(seasonId)",
            "status=\(status)",
            "csrf=\(BiliCrypto.rfc3986Encode(creds.csrf))",
        ].joined(separator: "&")

        let (data, _) = try await client.sendRaw(
            url: url,
            method: .post,
            headers: [
                "Content-Type": "application/x-www-form-urlencoded",
                "Origin": BiliHost.web,
                "Referer": "\(BiliHost.web)/",
            ],
            body: Data(body.utf8),
            role: .main,
            signing: .none
        )

        let envelope = try JSONDecoder().decode(PgcEnvelope<EmptyResponseData>.self, from: data)
        guard envelope.code == 0 else {
            throw BiliAPIError.apiError(code: envelope.code, message: envelope.message ?? "更新追番状态失败")
        }
    }
}
