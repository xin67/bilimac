import Foundation

// MARK: - 收藏夹排序、订阅中心与非视频收藏（专栏/课堂/话题）

public struct SubFolderItem: Identifiable, Hashable, Sendable {
    public let id: Int64
    public let title: String
    public let cover: String
    public let mediaCount: Int
    public let type: Int
    public let upperName: String

    public init(
        id: Int64,
        title: String,
        cover: String = "",
        mediaCount: Int = 0,
        type: Int = 11,
        upperName: String = ""
    ) {
        self.id = id
        self.title = title
        self.cover = BiliURLNormalizer.normalizeImageURL(cover)
        self.mediaCount = mediaCount
        self.type = type
        self.upperName = upperName
    }

    public var kindLabel: String {
        type == 11 ? "收藏夹" : "合集"
    }
}

public struct FavTopicItem: Identifiable, Hashable, Sendable {
    public let id: Int64
    public let name: String
    public let description: String
    public let viewCount: Int64
    public let discussCount: Int64

    public init(id: Int64, name: String, description: String = "", viewCount: Int64 = 0, discussCount: Int64 = 0) {
        self.id = id
        self.name = name
        self.description = description
        self.viewCount = viewCount
        self.discussCount = discussCount
    }
}

public extension LibraryService {
    func fetchCollectedSubFolders(mid: Int64, page: Int = 1, pageSize: Int = 20) async throws -> [SubFolderItem] {
        guard let url = URL(string: "\(BiliHost.api)/x/v3/fav/folder/collected/list") else {
            throw BiliAPIError.invalidURL
        }
        struct Payload: Decodable, Sendable {
            struct Entry: Decodable, Sendable {
                struct Upper: Decodable, Sendable { let name: String? }
                let id: Int64
                let title: String?
                let cover: String?
                let mediaCount: Int?
                let type: Int?
                let upper: Upper?
                private enum CodingKeys: String, CodingKey {
                    case id, title, cover, type, upper
                    case mediaCount = "media_count"
                }
            }
            let list: [Entry]?
        }
        let payload: Payload = try await client.request(
            url: url,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "up_mid", value: String(mid)),
                SignedQueryItem(name: "pn", value: String(max(1, page))),
                SignedQueryItem(name: "ps", value: String(pageSize)),
                SignedQueryItem(name: "platform", value: "web"),
            ],
            role: .main,
            signing: .none
        )
        return (payload.list ?? []).map { entry in
            SubFolderItem(
                id: entry.id,
                title: entry.title ?? "订阅 #\(entry.id)",
                cover: entry.cover ?? "",
                mediaCount: entry.mediaCount ?? 0,
                type: entry.type ?? 11,
                upperName: entry.upper?.name ?? ""
            )
        }
    }

    func fetchFavSeasonVideos(seasonId: Int64, page: Int = 1, pageSize: Int = 20) async throws -> [VideoCardItem] {
        guard let url = URL(string: "\(BiliHost.api)/x/space/fav/season/list") else {
            throw BiliAPIError.invalidURL
        }
        struct Payload: Decodable, Sendable {
            struct Media: Decodable, Sendable {
                struct Upper: Decodable, Sendable {
                    let mid: Int64?
                    let name: String?
                }
                struct CntInfo: Decodable, Sendable {
                    let play: Int64?
                    let danmaku: Int64?
                }
                let id: Int64?
                let bvid: String?
                let title: String?
                let cover: String?
                let duration: Int?
                let upper: Upper?
                let cntInfo: CntInfo?
                private enum CodingKeys: String, CodingKey {
                    case id, bvid, title, cover, duration, upper
                    case cntInfo = "cnt_info"
                }
            }
            let medias: [Media]?
        }
        let payload: Payload = try await client.request(
            url: url,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "season_id", value: String(seasonId)),
                SignedQueryItem(name: "pn", value: String(max(1, page))),
                SignedQueryItem(name: "ps", value: String(pageSize)),
            ],
            role: .main,
            signing: .none
        )
        return (payload.medias ?? []).compactMap { media in
            guard let bvid = media.bvid, !bvid.isEmpty else { return nil }
            return VideoCardItem(
                bvid: bvid,
                aid: media.id ?? 0,
                cid: 0,
                title: media.title ?? bvid,
                pic: media.cover ?? "",
                duration: media.duration ?? 0,
                owner: VideoOwner(mid: media.upper?.mid ?? 0, name: media.upper?.name ?? "", face: ""),
                stat: VideoStat(view: media.cntInfo?.play ?? 0, danmaku: media.cntInfo?.danmaku ?? 0, reply: 0, favorite: 0, coin: 0, share: 0, like: 0)
            )
        }
    }

    func subscribeSeason(seasonId: Int64, subscribe: Bool) async throws {
        guard let creds = try await client.router.credentials(for: .main), creds.isLoggedIn, !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        let endpoint = subscribe
            ? "\(BiliHost.api)/x/v3/fav/season/fav"
            : "\(BiliHost.api)/x/v3/fav/season/unfav"
        guard let url = URL(string: endpoint) else { throw BiliAPIError.invalidURL }
        let fields: [(String, String)] = [
            ("platform", "web"),
            ("season_id", String(seasonId)),
            ("csrf", creds.csrf),
        ]
        let body = fields
            .map { "\(BiliCrypto.rfc3986Encode($0.0))=\(BiliCrypto.rfc3986Encode($0.1))" }
            .joined(separator: "&")
        let envelope: BiliEnvelope<EmptyResponseData> = try await client.sendEnvelope(
            url: url,
            method: .post,
            headers: ["Content-Type": "application/x-www-form-urlencoded"],
            body: Data(body.utf8),
            role: .main,
            signing: .none
        )
        guard envelope.code == 0 else {
            throw BiliAPIError.apiError(code: envelope.code, message: envelope.message)
        }
    }

    func cancelSubscription(id: Int64, type: Int) async throws {
        guard let creds = try await client.router.credentials(for: .main), creds.isLoggedIn, !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        let endpoint = type == 11 ? "\(BiliHost.api)/x/v3/fav/folder/unfav" : "\(BiliHost.api)/x/v3/fav/season/unfav"
        guard let url = URL(string: endpoint) else { throw BiliAPIError.invalidURL }
        let fields: [(String, String)] = type == 11
            ? [("media_id", String(id)), ("csrf", creds.csrf)]
            : [("platform", "web"), ("season_id", String(id)), ("csrf", creds.csrf)]
        let body = fields
            .map { "\(BiliCrypto.rfc3986Encode($0.0))=\(BiliCrypto.rfc3986Encode($0.1))" }
            .joined(separator: "&")
        let envelope: BiliEnvelope<EmptyResponseData> = try await client.sendEnvelope(
            url: url,
            method: .post,
            headers: ["Content-Type": "application/x-www-form-urlencoded"],
            body: Data(body.utf8),
            role: .main,
            signing: .none
        )
        guard envelope.code == 0 else {
            throw BiliAPIError.apiError(code: envelope.code, message: envelope.message)
        }
    }

    func sortFavoriteFolders(sortedFolderIds: [Int64]) async throws {
        guard let creds = try await client.router.credentials(for: .main), creds.isLoggedIn, !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.api)/x/v3/fav/folder/sort") else {
            throw BiliAPIError.invalidURL
        }
        let sortValue = sortedFolderIds.map(String.init).joined(separator: ",")
        let signed = AppSigner.sign(items: [
            SignedQueryItem(name: "sort", value: sortValue),
            SignedQueryItem(name: "csrf", value: creds.csrf),
        ])
        let envelope: BiliEnvelope<EmptyResponseData> = try await client.sendEnvelope(
            url: url,
            method: .post,
            headers: ["Content-Type": "application/x-www-form-urlencoded"],
            body: Data(signed.signedQuery.utf8),
            role: .main,
            signing: .none
        )
        guard envelope.code == 0 else {
            throw BiliAPIError.apiError(code: envelope.code, message: envelope.message)
        }
    }

    func sortFavoriteResources(mediaId: Int64, sortSpec: String) async throws {
        guard let creds = try await client.router.credentials(for: .main), creds.isLoggedIn, !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.api)/x/v3/fav/resource/sort") else {
            throw BiliAPIError.invalidURL
        }
        let signed = AppSigner.sign(items: [
            SignedQueryItem(name: "media_id", value: String(mediaId)),
            SignedQueryItem(name: "sort", value: sortSpec),
            SignedQueryItem(name: "csrf", value: creds.csrf),
        ])
        let envelope: BiliEnvelope<EmptyResponseData> = try await client.sendEnvelope(
            url: url,
            method: .post,
            headers: ["Content-Type": "application/x-www-form-urlencoded"],
            body: Data(signed.signedQuery.utf8),
            role: .main,
            signing: .none
        )
        guard envelope.code == 0 else {
            throw BiliAPIError.apiError(code: envelope.code, message: envelope.message)
        }
    }

    func copyOrMoveFavoriteResources(
        isCopy: Bool,
        srcMediaId: Int64,
        tarMediaId: Int64,
        mid: Int64,
        resources: [String]
    ) async throws {
        guard let creds = try await client.router.credentials(for: .main), creds.isLoggedIn, !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        let endpoint = isCopy ? "\(BiliHost.api)/x/v3/fav/resource/copy" : "\(BiliHost.api)/x/v3/fav/resource/move"
        guard let url = URL(string: endpoint) else { throw BiliAPIError.invalidURL }
        let fields = [
            ("src_media_id", String(srcMediaId)),
            ("tar_media_id", String(tarMediaId)),
            ("mid", String(mid)),
            ("resources", resources.joined(separator: ",")),
            ("platform", "web"),
            ("csrf", creds.csrf),
        ]
        let body = fields
            .map { "\(BiliCrypto.rfc3986Encode($0.0))=\(BiliCrypto.rfc3986Encode($0.1))" }
            .joined(separator: "&")
        let envelope: BiliEnvelope<EmptyResponseData> = try await client.sendEnvelope(
            url: url,
            method: .post,
            headers: ["Content-Type": "application/x-www-form-urlencoded"],
            body: Data(body.utf8),
            role: .main,
            signing: .none
        )
        guard envelope.code == 0 else {
            throw BiliAPIError.apiError(code: envelope.code, message: envelope.message)
        }
    }

    func fetchFavArticles(page: Int = 1) async throws -> [SpaceOpusItem] {
        guard let url = URL(string: "\(BiliHost.api)/x/polymer/web-dynamic/v1/opus/feed/fav") else {
            throw BiliAPIError.invalidURL
        }
        struct Payload: Decodable, Sendable {
            struct Entry: Decodable, Sendable {
                let opusId: String?
                let title: String?
                let cover: String?
                let pubTime: String?
                let jumpUrl: String?
                private enum CodingKeys: String, CodingKey {
                    case opusId = "opus_id"
                    case title, cover
                    case pubTime = "pub_time"
                    case jumpUrl = "jump_url"
                }
            }
            let items: [Entry]?
        }
        let payload: Payload = try await client.request(
            url: url,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "page_size", value: "20"),
                SignedQueryItem(name: "page", value: String(max(1, page))),
            ],
            role: .main,
            signing: .none
        )
        return (payload.items ?? []).compactMap { entry in
            guard let id = entry.opusId, !id.isEmpty else { return nil }
            return SpaceOpusItem(
                id: id,
                title: entry.title ?? "收藏专栏 #\(id)",
                cover: entry.cover ?? "",
                statText: entry.pubTime ?? "",
                jumpURL: entry.jumpUrl ?? "\(BiliHost.web)/opus/\(id)"
            )
        }
    }

    func fetchFavPugv(mid: Int64, page: Int = 1) async throws -> [SpaceCheeseItem] {
        guard let url = URL(string: "\(BiliHost.api)/pugv/app/web/favorite/page") else {
            throw BiliAPIError.invalidURL
        }
        struct Payload: Decodable, Sendable {
            struct Entry: Decodable, Sendable {
                let seasonId: Int64?
                let title: String?
                let subtitle: String?
                let cover: String?
                let status: String?
                let link: String?
                private enum CodingKeys: String, CodingKey {
                    case seasonId = "season_id"
                    case title, subtitle, cover, status, link
                }
            }
            let items: [Entry]?
        }
        let payload: Payload = try await client.request(
            url: url,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "mid", value: String(mid)),
                SignedQueryItem(name: "ps", value: "20"),
                SignedQueryItem(name: "pn", value: String(max(1, page))),
                SignedQueryItem(name: "web_location", value: "333.1387"),
            ],
            role: .main,
            signing: .none
        )
        return (payload.items ?? []).enumerated().map { idx, item in
            SpaceCheeseItem(
                id: item.seasonId ?? Int64(idx + 1),
                title: item.title ?? "收藏课程",
                subtitle: item.subtitle ?? "",
                cover: item.cover ?? "",
                statusInfo: item.status ?? "",
                link: item.link ?? ""
            )
        }
    }

    func fetchFavTopics(page: Int = 1) async throws -> [FavTopicItem] {
        guard let url = URL(string: "\(BiliHost.api)/x/topic/web/fav/list") else {
            throw BiliAPIError.invalidURL
        }
        struct Payload: Decodable, Sendable {
            struct Entry: Decodable, Sendable {
                let id: Int64
                let name: String?
                let description: String?
                let view: Int64?
                let discuss: Int64?
            }
            let topicList: TopicList?
            struct TopicList: Decodable, Sendable {
                let topicItems: [Entry]?
                private enum CodingKeys: String, CodingKey {
                    case topicItems = "topic_items"
                }
            }
            private enum CodingKeys: String, CodingKey {
                case topicList = "topic_list"
            }
        }
        let payload: Payload = try await client.request(
            url: url,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "page_size", value: "24"),
                SignedQueryItem(name: "page_num", value: String(max(1, page))),
                SignedQueryItem(name: "web_location", value: "333.1387"),
            ],
            role: .main,
            signing: .none
        )
        return (payload.topicList?.topicItems ?? []).map { item in
            FavTopicItem(
                id: item.id,
                name: item.name ?? "话题 #\(item.id)",
                description: item.description ?? "",
                viewCount: item.view ?? 0,
                discussCount: item.discuss ?? 0
            )
        }
    }

    func toggleFavTopic(topicId: Int64, add: Bool) async throws {
        guard let creds = try await client.router.credentials(for: .main), creds.isLoggedIn, !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        let endpoint = add ? "\(BiliHost.api)/x/topic/web/fav/add" : "\(BiliHost.api)/x/topic/web/fav/del"
        guard let url = URL(string: endpoint) else { throw BiliAPIError.invalidURL }
        let body = "topic_id=\(topicId)&csrf=\(BiliCrypto.rfc3986Encode(creds.csrf))"
        let envelope: BiliEnvelope<EmptyResponseData> = try await client.sendEnvelope(
            url: url,
            method: .post,
            headers: ["Content-Type": "application/x-www-form-urlencoded"],
            body: Data(body.utf8),
            role: .main,
            signing: .none
        )
        guard envelope.code == 0 else {
            throw BiliAPIError.apiError(code: envelope.code, message: envelope.message)
        }
    }
}
