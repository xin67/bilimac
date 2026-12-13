import Foundation

// MARK: - M27 独立音频区（au 曲目与播放流）

public struct AudioTrackItem: Identifiable, Hashable, Sendable {
    public let id: Int64
    public let auid: Int64
    public let title: String
    public let author: String
    public let mid: Int64
    public let cover: String
    public let duration: Int
    public let intro: String
    public let lyricURL: String

    public init(
        auid: Int64,
        title: String,
        author: String,
        mid: Int64 = 0,
        cover: String = "",
        duration: Int = 0,
        intro: String = "",
        lyricURL: String = ""
    ) {
        self.id = auid
        self.auid = auid
        self.title = title
        self.author = author
        self.mid = mid
        self.cover = BiliURLNormalizer.normalizeImageURL(cover)
        self.duration = duration
        self.intro = intro
        self.lyricURL = lyricURL
    }
}

public struct AudioZoneService: Sendable {
    public let client: BiliClient

    public init(client: BiliClient) {
        self.client = client
    }

    public func fetchAudioDetail(auid: Int64) async throws -> AudioTrackItem {
        guard let url = URL(string: "\(BiliHost.web)/audio/music-service-c/web/song/info") else {
            throw BiliAPIError.invalidURL
        }
        struct Payload: Decodable, Sendable {
            let id: Int64?
            let uid: Int64?
            let uname: String?
            let author: String?
            let title: String?
            let cover: String?
            let duration: Int?
            let intro: String?
            let lyric: String?
        }
        let payload: Payload = try await client.request(
            url: url,
            method: .get,
            queryItems: [SignedQueryItem(name: "sid", value: String(auid))],
            role: .main,
            signing: .none
        )
        return AudioTrackItem(
            auid: payload.id ?? auid,
            title: payload.title ?? "音频 au\(auid)",
            author: payload.author ?? payload.uname ?? "未知作者",
            mid: payload.uid ?? 0,
            cover: payload.cover ?? "",
            duration: payload.duration ?? 0,
            intro: payload.intro ?? "",
            lyricURL: payload.lyric ?? ""
        )
    }

    public func fetchAudioStreamURL(auid: Int64, quality: Int = 2) async throws -> URL {
        guard let url = URL(string: "\(BiliHost.web)/audio/music-service-c/web/url") else {
            throw BiliAPIError.invalidURL
        }
        struct Payload: Decodable, Sendable {
            let cdns: [String]?
        }
        let payload: Payload = try await client.request(
            url: url,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "sid", value: String(auid)),
                SignedQueryItem(name: "privilege", value: "2"),
                SignedQueryItem(name: "quality", value: String(quality)),
            ],
            role: .main,
            signing: .none
        )
        guard let first = payload.cdns?.first, let streamURL = URL(string: first) else {
            throw BiliAPIError.decodingFailed("未能获取音频流地址")
        }
        return streamURL
    }

    public func fetchSpaceAudios(mid: Int64, page: Int = 1) async throws -> [AudioTrackItem] {
        guard let url = URL(string: "\(BiliHost.api)/audio/music-service/web/song/upper") else {
            throw BiliAPIError.invalidURL
        }
        struct Payload: Decodable, Sendable {
            struct Entry: Decodable, Sendable {
                let id: Int64?
                let uid: Int64?
                let uname: String?
                let author: String?
                let title: String?
                let cover: String?
                let duration: Int?
                let intro: String?
            }
            let data: [Entry]?
        }
        let payload: Payload = try await client.request(
            url: url,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "uid", value: String(mid)),
                SignedQueryItem(name: "pn", value: String(max(1, page))),
                SignedQueryItem(name: "ps", value: "30"),
                SignedQueryItem(name: "order", value: "1"),
            ],
            role: .main,
            signing: .none
        )
        return (payload.data ?? []).compactMap { entry in
            guard let id = entry.id else { return nil }
            return AudioTrackItem(
                auid: id,
                title: entry.title ?? "音频 au\(id)",
                author: entry.author ?? entry.uname ?? "",
                mid: entry.uid ?? mid,
                cover: entry.cover ?? "",
                duration: entry.duration ?? 0,
                intro: entry.intro ?? ""
            )
        }
    }
}

// MARK: - M27 个人空间漫画 / 小店与关注细分

public struct SpaceComicItem: Identifiable, Hashable, Sendable {
    public let id: Int64
    public let title: String
    public let cover: String
    public let badge: String
    public let linkURL: String

    public init(id: Int64, title: String, cover: String = "", badge: String = "", linkURL: String = "") {
        self.id = id
        self.title = title
        self.cover = BiliURLNormalizer.normalizeImageURL(cover)
        self.badge = badge
        self.linkURL = linkURL
    }
}

public struct SpaceShopGoodsItem: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let cover: String
    public let priceDesc: String
    public let linkURL: String

    public init(id: String, title: String, cover: String = "", priceDesc: String = "", linkURL: String = "") {
        self.id = id
        self.title = title
        self.cover = BiliURLNormalizer.normalizeImageURL(cover)
        self.priceDesc = priceDesc
        self.linkURL = linkURL
    }
}

public enum FollowRelationCategory: String, CaseIterable, Identifiable, Sendable {
    case all = "全部关注"
    case special = "特别关注"
    case quiet = "悄悄关注"
    case common = "共同关注"

    public var id: String { rawValue }
}

public struct SpaceM27Service: Sendable {
    public let client: BiliClient

    public init(client: BiliClient) {
        self.client = client
    }

    public func fetchTypedFollowings(
        mid: Int64,
        category: FollowRelationCategory,
        page: Int = 1
    ) async throws -> [RelationUserItem] {
        let endpoint: String
        var items: [SignedQueryItem] = [
            SignedQueryItem(name: "pn", value: String(max(1, page))),
            SignedQueryItem(name: "ps", value: "30"),
        ]
        switch category {
        case .all:
            endpoint = "\(BiliHost.api)/x/relation/followings"
            items.append(SignedQueryItem(name: "vmid", value: String(mid)))
        case .special:
            endpoint = "\(BiliHost.api)/x/relation/tag"
            items.append(SignedQueryItem(name: "mid", value: String(mid)))
            items.append(SignedQueryItem(name: "tagid", value: "-10"))
        case .quiet:
            endpoint = "\(BiliHost.api)/x/relation/whispers"
        case .common:
            endpoint = "\(BiliHost.api)/x/relation/same/followings"
            items.append(SignedQueryItem(name: "vmid", value: String(mid)))
        }
        guard let url = URL(string: endpoint) else { throw BiliAPIError.invalidURL }

        struct UserEntry: Decodable, Sendable {
            let mid: Int64?
            let uname: String?
            let face: String?
            let sign: String?
            let attribute: Int?
        }
        struct ListPayload: Decodable, Sendable {
            let list: [UserEntry]?
        }

        if category == .special {
            let entries: [UserEntry] = try await client.request(
                url: url,
                method: .get,
                queryItems: items,
                role: .main,
                signing: .none
            )
            return entries.compactMap { e -> RelationUserItem? in
                guard let id = e.mid else { return nil }
                return RelationUserItem(mid: id, uname: e.uname ?? "UID \(id)", face: e.face ?? "", sign: e.sign ?? "", isMutual: (e.attribute ?? 0) == 6)
            }
        } else {
            let payload: ListPayload = try await client.request(
                url: url,
                method: .get,
                queryItems: items,
                role: .main,
                signing: .none
            )
            return (payload.list ?? []).compactMap { e -> RelationUserItem? in
                guard let id = e.mid else { return nil }
                return RelationUserItem(mid: id, uname: e.uname ?? "UID \(id)", face: e.face ?? "", sign: e.sign ?? "", isMutual: (e.attribute ?? 0) == 6)
            }
        }
    }

    public func fetchSpaceComics(mid: Int64, page: Int = 1) async throws -> [SpaceComicItem] {
        guard let url = URL(string: "\(BiliHost.api)/x/space/comic") else {
            throw BiliAPIError.invalidURL
        }
        struct Payload: Decodable, Sendable {
            struct Entry: Decodable, Sendable {
                let id: Int64?
                let title: String?
                let cover: String?
                let url: String?
            }
            let item: [Entry]?
        }
        let payload: Payload = try await client.request(
            url: url,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "mid", value: String(mid)),
                SignedQueryItem(name: "pn", value: String(max(1, page))),
                SignedQueryItem(name: "ps", value: "20"),
            ],
            role: .main,
            signing: .none
        )
        return (payload.item ?? []).compactMap { item in
            guard let id = item.id else { return nil }
            return SpaceComicItem(
                id: id,
                title: item.title ?? "漫画 #\(id)",
                cover: item.cover ?? "",
                badge: "漫画",
                linkURL: item.url ?? ""
            )
        }
    }

    public func fetchSpaceShopGoods(mid: Int64, page: Int = 1) async throws -> [SpaceShopGoodsItem] {
        guard let url = URL(string: "\(BiliHost.api)/x/space/shop") else {
            throw BiliAPIError.invalidURL
        }
        struct Payload: Decodable, Sendable {
            struct Entry: Decodable, Sendable {
                let id: Int64?
                let name: String?
                let img: String?
                let priceDesc: String?
                let jumpUrl: String?
            }
            let list: [Entry]?
        }
        let payload: Payload = try await client.request(
            url: url,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "mid", value: String(mid)),
                SignedQueryItem(name: "pn", value: String(max(1, page))),
                SignedQueryItem(name: "ps", value: "20"),
            ],
            role: .main,
            signing: .none
        )
        return (payload.list ?? []).enumerated().map { idx, item in
            let sid = item.id.map(String.init) ?? "shop_\(idx)"
            return SpaceShopGoodsItem(
                id: sid,
                title: item.name ?? "UP 主小店商品",
                cover: item.img ?? "",
                priceDesc: item.priceDesc ?? "",
                linkURL: item.jumpUrl ?? ""
            )
        }
    }
}

// MARK: - M27 收藏夹编辑、排序与批量整理

public struct FavM27Service: Sendable {
    public let client: BiliClient

    public init(client: BiliClient) {
        self.client = client
    }

    public func editFavFolder(mediaId: Int64, title: String, intro: String, isPublic: Bool) async throws {
        guard let creds = try await client.router.credentials(for: .main), creds.isLoggedIn, !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.api)/x/v3/fav/folder/edit") else {
            throw BiliAPIError.invalidURL
        }
        let pairs: [(String, String)] = [
            ("media_id", String(mediaId)),
            ("title", title),
            ("intro", intro),
            ("privacy", isPublic ? "0" : "1"),
            ("csrf", creds.csrf),
        ]
        let body = pairs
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

    public func sortFavFolders(sortedIds: [Int64]) async throws {
        guard !sortedIds.isEmpty else { return }
        guard let creds = try await client.router.credentials(for: .main), creds.isLoggedIn, !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.api)/x/v3/fav/folder/sort") else {
            throw BiliAPIError.invalidURL
        }
        let sortParam = sortedIds.map(String.init).joined(separator: ",")
        let body = "sort=\(BiliCrypto.rfc3986Encode(sortParam))&csrf=\(BiliCrypto.rfc3986Encode(creds.csrf))"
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

    public func batchMoveOrCopyResources(
        srcMediaId: Int64,
        tarMediaId: Int64,
        aids: [Int64],
        isCopy: Bool
    ) async throws {
        guard !aids.isEmpty else { return }
        guard let creds = try await client.router.credentials(for: .main), creds.isLoggedIn, !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        let path = isCopy ? "/x/v3/fav/resource/copy" : "/x/v3/fav/resource/move"
        guard let url = URL(string: "\(BiliHost.api)\(path)") else {
            throw BiliAPIError.invalidURL
        }
        let resources = aids.map { "\($0):2" }.joined(separator: ",")
        let body = "src_media_id=\(srcMediaId)&tar_media_id=\(tarMediaId)&resources=\(BiliCrypto.rfc3986Encode(resources))&platform=web&csrf=\(BiliCrypto.rfc3986Encode(creds.csrf))"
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

    public func batchDeleteResources(mediaId: Int64, aids: [Int64]) async throws {
        guard !aids.isEmpty else { return }
        guard let creds = try await client.router.credentials(for: .main), creds.isLoggedIn, !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.api)/x/v3/fav/resource/batch-del") else {
            throw BiliAPIError.invalidURL
        }
        let resources = aids.map { "\($0):2" }.joined(separator: ",")
        let body = "media_id=\(mediaId)&resources=\(BiliCrypto.rfc3986Encode(resources))&platform=web&csrf=\(BiliCrypto.rfc3986Encode(creds.csrf))"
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

// MARK: - M27 搜索默认词

public struct SearchDefaultWordInfo: Sendable, Equatable {
    public let showName: String
    public let keyword: String

    public init(showName: String, keyword: String) {
        self.showName = showName
        self.keyword = keyword
    }
}

public struct SearchM27Service: Sendable {
    public let client: BiliClient

    public init(client: BiliClient) {
        self.client = client
    }

    public func fetchSearchDefaultWord() async throws -> SearchDefaultWordInfo? {
        guard let url = URL(string: "\(BiliHost.api)/x/web-interface/wbi/search/default") else {
            throw BiliAPIError.invalidURL
        }
        struct Payload: Decodable, Sendable {
            let showName: String?
            let name: String?
            private enum CodingKeys: String, CodingKey {
                case showName = "show_name"
                case name
            }
        }
        let payload: Payload = try await client.request(
            url: url,
            method: .get,
            role: .anonymous,
            signing: .wbi
        )
        guard let show = payload.showName, !show.isEmpty else { return nil }
        return SearchDefaultWordInfo(showName: show, keyword: payload.name ?? show)
    }
}
