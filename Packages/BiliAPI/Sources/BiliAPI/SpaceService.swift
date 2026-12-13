import Foundation
import BiliWire

private struct SpaceAccInfoPayload: Decodable, Sendable {
    struct Official: Decodable, Sendable {
        let title: String?
    }

    let mid: Int64?
    let name: String?
    let sex: String?
    let face: String?
    let sign: String?
    let level: Int?
    let topPhoto: String?
    let official: Official?
    let isFollowed: Bool?

    private enum CodingKeys: String, CodingKey {
        case mid
        case name
        case sex
        case face
        case sign
        case level
        case topPhoto = "top_photo"
        case official
        case isFollowed = "is_followed"
    }
}

private struct RelationStatPayload: Decodable, Sendable {
    let mid: Int64?
    let following: Int64?
    let follower: Int64?
}

private struct SpaceUpStatPayload: Decodable, Sendable {
    let likes: Int64?
}

private struct SpaceArcSearchPayload: Decodable, Sendable {
    struct ListContainer: Decodable, Sendable {
        struct VListItem: Decodable, Sendable {
            let aid: Int64?
            let bvid: String?
            let title: String?
            let pic: String?
            let author: String?
            let mid: Int64?
            let created: Int64?
            let length: String?
            let play: FlexibleSpaceCount?
            let comment: Int64?
            let videoReview: Int64?

            private enum CodingKeys: String, CodingKey {
                case aid
                case bvid
                case title
                case pic
                case author
                case mid
                case created
                case length
                case play
                case comment
                case videoReview = "video_review"
            }
        }

        let vlist: [VListItem]?
    }

    struct PageInfo: Decodable, Sendable {
        let pn: Int?
        let ps: Int?
        let count: Int?
    }

    let list: ListContainer?
    let page: PageInfo?
}

private struct FlexibleSpaceCount: Decodable, Sendable {
    let value: Int64

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let intVal = try? container.decode(Int64.self) {
            self.value = intVal
        } else if let strVal = try? container.decode(String.self) {
            self.value = FlexibleStatParser.parseInt64(from: strVal)
        } else {
            self.value = 0
        }
    }
}

public struct SpaceService: Sendable {
    public let client: BiliClient
    private let dynamicService: DynamicService

    public init(client: BiliClient) {
        self.client = client
        self.dynamicService = DynamicService(client: client)
    }

    public func fetchProfile(mid: Int64) async throws -> UserSpaceProfile {
        guard mid > 0 else {
            throw BiliAPIError.apiError(code: -400, message: "无效的用户 UID")
        }
        guard let infoURL = URL(string: "\(BiliHost.api)/x/space/wbi/acc/info"),
              let statURL = URL(string: "\(BiliHost.api)/x/relation/stat"),
              let upStatURL = URL(string: "\(BiliHost.api)/x/space/upstat") else {
            throw BiliAPIError.invalidURL
        }

        async let infoTask: SpaceAccInfoPayload = client.request(
            url: infoURL,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "mid", value: String(mid)),
                SignedQueryItem(name: "web_location", value: "1550101"),
            ],
            role: .main,
            signing: .wbi
        )

        async let statTask: RelationStatPayload? = try? await client.request(
            url: statURL,
            method: .get,
            queryItems: [SignedQueryItem(name: "vmid", value: String(mid))],
            role: .main,
            signing: .none
        )

        async let upStatTask: SpaceUpStatPayload? = try? await client.request(
            url: upStatURL,
            method: .get,
            queryItems: [SignedQueryItem(name: "mid", value: String(mid))],
            role: .main,
            signing: .none
        )

        let info = try await infoTask
        let stat = await statTask
        let upStat = await upStatTask

        return UserSpaceProfile(
            mid: info.mid ?? mid,
            name: info.name ?? "",
            face: info.face ?? "",
            sign: info.sign ?? "",
            level: info.level ?? 0,
            sex: info.sex ?? "",
            topPhoto: info.topPhoto ?? "",
            officialTitle: info.official?.title ?? "",
            isFollowed: info.isFollowed ?? false,
            followerCount: stat?.follower ?? 0,
            followingCount: stat?.following ?? 0,
            likesCount: upStat?.likes ?? 0
        )
    }

    public func fetchVideos(
        mid: Int64,
        page: Int = 1,
        pageSize: Int = 30,
        order: SpaceVideoSortOrder = .pubdate,
        keyword: String = ""
    ) async throws -> SpaceVideoPage {
        guard mid > 0 else {
            throw BiliAPIError.apiError(code: -400, message: "无效的用户 UID")
        }
        guard let url = URL(string: "\(BiliHost.api)/x/space/wbi/arc/search") else {
            throw BiliAPIError.invalidURL
        }

        var queryItems = [
            SignedQueryItem(name: "mid", value: String(mid)),
            SignedQueryItem(name: "pn", value: String(max(1, page))),
            SignedQueryItem(name: "ps", value: String(max(1, pageSize))),
            SignedQueryItem(name: "tid", value: "0"),
            SignedQueryItem(name: "order", value: order.rawValue),
            SignedQueryItem(name: "web_location", value: "1550101"),
        ]
        let trimmedKeyword = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedKeyword.isEmpty {
            queryItems.append(SignedQueryItem(name: "keyword", value: trimmedKeyword))
        }

        let payload: SpaceArcSearchPayload = try await client.request(
            url: url,
            method: .get,
            queryItems: queryItems,
            role: .main,
            signing: .wbi
        )

        let items = (payload.list?.vlist ?? []).compactMap { entry -> VideoCardItem? in
            let bvid = entry.bvid ?? ""
            let aid = entry.aid ?? 0
            guard !bvid.isEmpty || aid > 0 else { return nil }
            return VideoCardItem(
                bvid: bvid,
                aid: aid,
                title: BiliHTMLCleaner.stripHighlightTags(entry.title ?? ""),
                pic: entry.pic ?? "",
                duration: BiliDurationParser.parse(entry.length ?? ""),
                pubdate: entry.created ?? 0,
                owner: VideoOwner(
                    mid: entry.mid ?? mid,
                    name: entry.author ?? ""
                ),
                stat: VideoStat(
                    view: entry.play?.value ?? 0,
                    danmaku: entry.videoReview ?? 0,
                    reply: entry.comment ?? 0
                )
            )
        }

        return SpaceVideoPage(
            page: payload.page?.pn ?? page,
            pageSize: payload.page?.ps ?? pageSize,
            totalCount: payload.page?.count ?? items.count,
            items: items
        )
    }

    public func fetchDynamics(
        mid: Int64,
        offset: String? = nil
    ) async throws -> DynamicFeedPage {
        try await dynamicService.fetchSpaceFeed(mid: mid, offset: offset)
    }

    public func fetchSeasonsAndSeries(
        mid: Int64,
        page: Int = 1,
        pageSize: Int = 20
    ) async throws -> [SpaceSeasonSeriesItem] {
        guard mid > 0 else { return [] }
        guard let url = URL(string: "\(BiliHost.api)/x/polymer/web-space/seasons_series_list") else {
            throw BiliAPIError.invalidURL
        }

        struct SeasonsSeriesPayload: Decodable, Sendable {
            struct ItemsLists: Decodable, Sendable {
                struct ArchiveRaw: Decodable, Sendable {
                    struct Stat: Decodable, Sendable { let view: Int64? }
                    let aid: Int64?
                    let bvid: String?
                    let title: String?
                    let pic: String?
                    let duration: Int?
                    let pubdate: Int64?
                    let stat: Stat?
                }
                struct SeasonMeta: Decodable, Sendable {
                    let seasonId: Int64?
                    let name: String?
                    let cover: String?
                    let total: Int?
                    let description: String?
                    private enum CodingKeys: String, CodingKey {
                        case seasonId = "season_id"
                        case name
                        case cover
                        case total
                        case description
                    }
                }
                struct SeriesMeta: Decodable, Sendable {
                    let seriesId: Int64?
                    let name: String?
                    let total: Int?
                    let description: String?
                    private enum CodingKeys: String, CodingKey {
                        case seriesId = "series_id"
                        case name
                        case total
                        case description
                    }
                }
                struct SeasonEntry: Decodable, Sendable {
                    let meta: SeasonMeta?
                    let archives: [ArchiveRaw]?
                }
                struct SeriesEntry: Decodable, Sendable {
                    let meta: SeriesMeta?
                    let archives: [ArchiveRaw]?
                }
                let seasonsList: [SeasonEntry]?
                let seriesList: [SeriesEntry]?
                private enum CodingKeys: String, CodingKey {
                    case seasonsList = "seasons_list"
                    case seriesList = "series_list"
                }
            }
            let itemsLists: ItemsLists?
            private enum CodingKeys: String, CodingKey {
                case itemsLists = "items_lists"
            }
        }

        let payload: SeasonsSeriesPayload = try await client.request(
            url: url,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "mid", value: String(mid)),
                SignedQueryItem(name: "page_num", value: String(max(1, page))),
                SignedQueryItem(name: "page_size", value: String(max(1, pageSize))),
            ],
            role: .main,
            signing: .none
        )

        var results: [SpaceSeasonSeriesItem] = []

        for season in payload.itemsLists?.seasonsList ?? [] {
            guard let id = season.meta?.seasonId, id > 0 else { continue }
            let videos = (season.archives ?? []).compactMap { raw -> VideoCardItem? in
                guard let bvid = raw.bvid, !bvid.isEmpty else { return nil }
                return VideoCardItem(
                    bvid: bvid,
                    aid: raw.aid ?? 0,
                    title: raw.title ?? "",
                    pic: raw.pic ?? "",
                    duration: raw.duration ?? 0,
                    pubdate: raw.pubdate ?? 0,
                    owner: VideoOwner(mid: mid, name: ""),
                    stat: VideoStat(view: raw.stat?.view ?? 0)
                )
            }
            results.append(
                SpaceSeasonSeriesItem(
                    collectionId: id,
                    isSeason: true,
                    title: season.meta?.name ?? "合集",
                    cover: season.meta?.cover ?? videos.first?.pic ?? "",
                    total: season.meta?.total ?? videos.count,
                    description: season.meta?.description ?? "",
                    previewVideos: videos
                )
            )
        }

        for series in payload.itemsLists?.seriesList ?? [] {
            guard let id = series.meta?.seriesId, id > 0 else { continue }
            let videos = (series.archives ?? []).compactMap { raw -> VideoCardItem? in
                guard let bvid = raw.bvid, !bvid.isEmpty else { return nil }
                return VideoCardItem(
                    bvid: bvid,
                    aid: raw.aid ?? 0,
                    title: raw.title ?? "",
                    pic: raw.pic ?? "",
                    duration: raw.duration ?? 0,
                    pubdate: raw.pubdate ?? 0,
                    owner: VideoOwner(mid: mid, name: ""),
                    stat: VideoStat(view: raw.stat?.view ?? 0)
                )
            }
            results.append(
                SpaceSeasonSeriesItem(
                    collectionId: id,
                    isSeason: false,
                    title: series.meta?.name ?? "视频列表",
                    cover: videos.first?.pic ?? "",
                    total: series.meta?.total ?? videos.count,
                    description: series.meta?.description ?? "",
                    previewVideos: videos
                )
            )
        }

        return results
    }

    public func fetchCoinVideos(mid: Int64) async throws -> [VideoCardItem] {
        guard mid > 0 else { return [] }
        guard let url = URL(string: "\(BiliHost.api)/x/space/coin/video") else {
            throw BiliAPIError.invalidURL
        }

        struct CoinVideoRaw: Decodable, Sendable {
            let aid: Int64?
            let bvid: String?
            let title: String?
            let pic: String?
            let duration: Int?
            let pubdate: Int64?
            let owner: VideoOwner?
            let stat: VideoStat?
        }

        let list: [CoinVideoRaw] = try await client.request(
            url: url,
            method: .get,
            queryItems: [SignedQueryItem(name: "vmid", value: String(mid))],
            role: .main,
            signing: .none
        )

        return list.compactMap { raw -> VideoCardItem? in
            let bvid = raw.bvid ?? ""
            let aid = raw.aid ?? 0
            guard !bvid.isEmpty || aid > 0 else { return nil }
            return VideoCardItem(
                bvid: bvid,
                aid: aid,
                title: raw.title ?? "",
                pic: raw.pic ?? "",
                duration: raw.duration ?? 0,
                pubdate: raw.pubdate ?? 0,
                owner: raw.owner ?? VideoOwner(),
                stat: raw.stat ?? VideoStat()
            )
        }
    }

    public func fetchFollowTags() async throws -> [FollowTagItem] {
        guard let url = URL(string: "\(BiliHost.api)/x/relation/tags") else {
            throw BiliAPIError.invalidURL
        }

        struct TagRaw: Decodable, Sendable {
            let tagid: Int64?
            let name: String?
            let count: Int?
        }

        let list: [TagRaw] = try await client.request(
            url: url,
            method: .get,
            role: .main,
            signing: .none
        )

        return list.compactMap { raw -> FollowTagItem? in
            guard let id = raw.tagid, let name = raw.name, !name.isEmpty else { return nil }
            return FollowTagItem(tagId: id, name: name, count: raw.count ?? 0)
        }
    }

    public func assignFollowTags(mid: Int64, tagIDs: [Int64]) async throws {
        guard let creds = try await client.router.credentials(for: .main),
              creds.isLoggedIn,
              !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.api)/x/relation/tags/addUsers") else {
            throw BiliAPIError.invalidURL
        }

        let tagString = tagIDs.map(String.init).joined(separator: ",")
        let formBody = [
            "fids=\(mid)",
            "tagids=\(BiliCrypto.rfc3986Encode(tagString))",
            "csrf=\(BiliCrypto.rfc3986Encode(creds.csrf))",
        ].joined(separator: "&")

        let envelope: BiliEnvelope<EmptyResponseData> = try await client.sendEnvelope(
            url: url,
            method: .post,
            headers: ["Content-Type": "application/x-www-form-urlencoded"],
            body: Data(formBody.utf8),
            role: .main,
            signing: .none
        )
        guard envelope.code == 0 else {
            throw BiliAPIError.apiError(code: envelope.code, message: envelope.message)
        }
    }

    public func modifyRelation(mid: Int64, follow: Bool) async throws {
        try await modifyRelation(mid: mid, action: follow ? .follow : .unfollow)
    }

    public func modifyRelation(mid: Int64, action: SpaceRelationAction) async throws {
        guard let creds = try await client.router.credentials(for: .main),
              creds.isLoggedIn,
              !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }

        guard let url = URL(string: "\(BiliHost.api)/x/relation/modify") else {
            throw BiliAPIError.invalidURL
        }

        let formBody = [
            "fid=\(mid)",
            "act=\(action.rawValue)",
            "re_src=11",
            "csrf=\(BiliCrypto.rfc3986Encode(creds.csrf))",
        ].joined(separator: "&")

        let envelope: BiliEnvelope<EmptyResponseData> = try await client.sendEnvelope(
            url: url,
            method: .post,
            headers: ["Content-Type": "application/x-www-form-urlencoded"],
            body: Data(formBody.utf8),
            role: .main,
            signing: .none
        )

        guard envelope.code == 0 else {
            throw BiliAPIError.apiError(code: envelope.code, message: envelope.message)
        }
    }
}
