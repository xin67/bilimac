import Foundation
import BiliWire

private struct HistoryCursorPayload: Decodable, Sendable {
    struct Cursor: Decodable, Sendable {
        let max: Int64?
        let viewAt: Int64?

        private enum CodingKeys: String, CodingKey {
            case max
            case viewAt = "view_at"
        }
    }

    struct Entry: Decodable, Sendable {
        struct HistoryMeta: Decodable, Sendable {
            let oid: Int64?
            let bvid: String?
            let cid: Int64?
        }

        let title: String?
        let cover: String?
        let authorName: String?
        let authorMid: Int64?
        let authorFace: String?
        let duration: Int?
        let progress: Int?
        let viewAt: Int64?
        let history: HistoryMeta?

        private enum CodingKeys: String, CodingKey {
            case title
            case cover
            case authorName = "author_name"
            case authorMid = "author_mid"
            case authorFace = "author_face"
            case duration
            case progress
            case viewAt = "view_at"
            case history
        }
    }

    let cursor: Cursor?
    let list: [Entry]?
}

private struct WatchLaterResponsePayload: Decodable, Sendable {
    struct Entry: Decodable, Sendable {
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

    let count: Int?
    let list: [Entry]?
}

private struct FavFoldersResponsePayload: Decodable, Sendable {
    struct FolderEntry: Decodable, Sendable {
        let id: Int64
        let title: String?
        let mediaCount: Int?

        private enum CodingKeys: String, CodingKey {
            case id
            case title
            case mediaCount = "media_count"
        }
    }

    let list: [FolderEntry]?
}

private struct FavResourcesResponsePayload: Decodable, Sendable {
    struct MediaEntry: Decodable, Sendable {
        struct Upper: Decodable, Sendable {
            let mid: Int64?
            let name: String?
            let face: String?
        }

        struct CntInfo: Decodable, Sendable {
            let play: Int64?
            let danmaku: Int64?
            let reply: Int64?
            let collect: Int64?
        }

        let id: Int64?
        let bvid: String?
        let title: String?
        let cover: String?
        let duration: Int?
        let pubtime: Int64?
        let upper: Upper?
        let cntInfo: CntInfo?

        private enum CodingKeys: String, CodingKey {
            case id
            case bvid
            case title
            case cover
            case duration
            case pubtime
            case upper
            case cntInfo = "cnt_info"
        }
    }

    let hasMore: Bool?
    let medias: [MediaEntry]?

    private enum CodingKeys: String, CodingKey {
        case hasMore = "has_more"
        case medias
    }
}

public struct LibraryService: Sendable {
    public let client: BiliClient

    public init(client: BiliClient) {
        self.client = client
    }

    public func fetchHistory(
        max: Int64 = 0,
        viewAt: Int64 = 0,
        pageSize: Int = 20
    ) async throws -> HistoryPage {
        guard let url = URL(string: "\(BiliHost.api)/x/web-interface/history/cursor") else {
            throw BiliAPIError.invalidURL
        }

        let queryItems = [
            SignedQueryItem(name: "type", value: "archive"),
            SignedQueryItem(name: "ps", value: String(pageSize)),
            SignedQueryItem(name: "max", value: String(max)),
            SignedQueryItem(name: "view_at", value: String(viewAt)),
        ]

        let payload: HistoryCursorPayload = try await client.request(
            url: url,
            method: .get,
            queryItems: queryItems,
            role: .main,
            signing: .none
        )

        let items = (payload.list ?? []).compactMap { entry -> HistoryVideoItem? in
            let bvid = entry.history?.bvid ?? ""
            let aid = entry.history?.oid ?? 0
            guard !bvid.isEmpty || aid > 0 else { return nil }
            return HistoryVideoItem(
                bvid: bvid,
                aid: aid,
                cid: entry.history?.cid ?? 0,
                title: entry.title ?? "",
                cover: entry.cover ?? "",
                authorName: entry.authorName ?? "",
                authorMid: entry.authorMid ?? 0,
                authorFace: entry.authorFace ?? "",
                duration: entry.duration ?? 0,
                progress: entry.progress ?? 0,
                viewAt: entry.viewAt ?? 0
            )
        }

        return HistoryPage(
            items: items,
            cursorMax: payload.cursor?.max ?? 0,
            cursorViewAt: payload.cursor?.viewAt ?? 0
        )
    }

    public func searchHistory(
        keyword: String,
        page: Int = 1
    ) async throws -> HistoryPage {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return HistoryPage(items: [], cursorMax: 0, cursorViewAt: 0)
        }
        guard let url = URL(string: "\(BiliHost.api)/x/web-interface/history/search") else {
            throw BiliAPIError.invalidURL
        }

        let queryItems = [
            SignedQueryItem(name: "pn", value: String(max(1, page))),
            SignedQueryItem(name: "keyword", value: trimmed),
            SignedQueryItem(name: "business", value: "all"),
        ]

        let payload: HistoryCursorPayload = try await client.request(
            url: url,
            method: .get,
            queryItems: queryItems,
            role: .main,
            signing: .none
        )

        let items = (payload.list ?? []).compactMap { entry -> HistoryVideoItem? in
            let bvid = entry.history?.bvid ?? ""
            let aid = entry.history?.oid ?? 0
            guard !bvid.isEmpty || aid > 0 else { return nil }
            return HistoryVideoItem(
                bvid: bvid,
                aid: aid,
                cid: entry.history?.cid ?? 0,
                title: entry.title ?? "",
                cover: entry.cover ?? "",
                authorName: entry.authorName ?? "",
                authorMid: entry.authorMid ?? 0,
                authorFace: entry.authorFace ?? "",
                duration: entry.duration ?? 0,
                progress: entry.progress ?? 0,
                viewAt: entry.viewAt ?? 0
            )
        }

        return HistoryPage(
            items: items,
            cursorMax: payload.cursor?.max ?? 0,
            cursorViewAt: payload.cursor?.viewAt ?? 0
        )
    }

    public func fetchWatchLater(
        page: Int = 1,
        pageSize: Int = 20,
        viewed: Int = 0,
        keyword: String = "",
        asc: Bool = false
    ) async throws -> WatchLaterPage {
        guard let url = URL(string: "\(BiliHost.api)/x/v2/history/toview/web") else {
            throw BiliAPIError.invalidURL
        }

        let queryItems = [
            SignedQueryItem(name: "pn", value: String(page)),
            SignedQueryItem(name: "ps", value: String(pageSize)),
            SignedQueryItem(name: "viewed", value: String(viewed)),
            SignedQueryItem(name: "key", value: keyword),
            SignedQueryItem(name: "asc", value: asc ? "true" : "false"),
            SignedQueryItem(name: "need_split", value: "true"),
            SignedQueryItem(name: "web_location", value: "333.881"),
        ]

        let payload: WatchLaterResponsePayload = try await client.request(
            url: url,
            method: .get,
            queryItems: queryItems,
            role: .main,
            signing: .wbi
        )

        let items = (payload.list ?? []).compactMap { entry -> VideoCardItem? in
            let bvid = entry.bvid ?? ""
            let aid = entry.aid ?? 0
            guard !bvid.isEmpty || aid > 0 else { return nil }
            return VideoCardItem(
                bvid: bvid,
                aid: aid,
                cid: entry.cid ?? 0,
                title: entry.title ?? "",
                pic: entry.pic ?? "",
                duration: entry.duration ?? 0,
                pubdate: entry.pubdate ?? 0,
                owner: entry.owner ?? VideoOwner(),
                stat: entry.stat ?? VideoStat()
            )
        }

        return WatchLaterPage(
            count: payload.count ?? items.count,
            items: items
        )
    }

    public func addToWatchLater(bvid: String) async throws {
        guard let creds = try await client.router.credentials(for: .main),
              creds.isLoggedIn,
              !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }

        guard let url = URL(string: "\(BiliHost.api)/x/v2/history/toview/add") else {
            throw BiliAPIError.invalidURL
        }

        let formBody = "bvid=\(BiliCrypto.rfc3986Encode(bvid))&csrf=\(BiliCrypto.rfc3986Encode(creds.csrf))"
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

    public func fetchFavFolders(
        mid: Int64,
        page: Int = 1,
        pageSize: Int = 20
    ) async throws -> [FavFolder] {
        guard let url = URL(string: "\(BiliHost.api)/x/v3/fav/folder/created/list") else {
            throw BiliAPIError.invalidURL
        }

        let queryItems = [
            SignedQueryItem(name: "up_mid", value: String(mid)),
            SignedQueryItem(name: "pn", value: String(page)),
            SignedQueryItem(name: "ps", value: String(pageSize)),
        ]

        let payload: FavFoldersResponsePayload = try await client.request(
            url: url,
            method: .get,
            queryItems: queryItems,
            role: .main,
            signing: .none
        )

        return (payload.list ?? []).map { entry in
            FavFolder(
                id: entry.id,
                title: entry.title ?? "默认收藏夹",
                mediaCount: entry.mediaCount ?? 0
            )
        }
    }

    public func fetchCollectedFavFolders(
        mid: Int64,
        page: Int = 1,
        pageSize: Int = 20
    ) async throws -> [FavFolder] {
        guard let url = URL(string: "\(BiliHost.api)/x/v3/fav/folder/collected/list") else {
            throw BiliAPIError.invalidURL
        }

        let payload: FavFoldersResponsePayload = try await client.request(
            url: url,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "up_mid", value: String(mid)),
                SignedQueryItem(name: "pn", value: String(max(1, page))),
                SignedQueryItem(name: "ps", value: String(max(1, pageSize))),
                SignedQueryItem(name: "platform", value: "web"),
            ],
            role: .main,
            signing: .none
        )

        return (payload.list ?? []).map { entry in
            FavFolder(
                id: entry.id,
                title: entry.title ?? "订阅合集",
                mediaCount: entry.mediaCount ?? 0
            )
        }
    }

    public func fetchFavResources(
        mediaId: Int64,
        page: Int = 1,
        pageSize: Int = 20,
        keyword: String = ""
    ) async throws -> FavResourcePage {
        guard let url = URL(string: "\(BiliHost.api)/x/v3/fav/resource/list") else {
            throw BiliAPIError.invalidURL
        }

        var queryItems = [
            SignedQueryItem(name: "media_id", value: String(mediaId)),
            SignedQueryItem(name: "pn", value: String(page)),
            SignedQueryItem(name: "ps", value: String(pageSize)),
            SignedQueryItem(name: "order", value: "mtime"),
            SignedQueryItem(name: "type", value: "0"),
            SignedQueryItem(name: "tid", value: "0"),
            SignedQueryItem(name: "platform", value: "web"),
        ]
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            queryItems.append(SignedQueryItem(name: "keyword", value: trimmed))
        }

        let payload: FavResourcesResponsePayload = try await client.request(
            url: url,
            method: .get,
            queryItems: queryItems,
            role: .main,
            signing: .none
        )

        let items = (payload.medias ?? []).compactMap { entry -> VideoCardItem? in
            let bvid = entry.bvid ?? ""
            let aid = entry.id ?? 0
            guard !bvid.isEmpty || aid > 0 else { return nil }
            return VideoCardItem(
                bvid: bvid,
                aid: aid,
                title: entry.title ?? "",
                pic: entry.cover ?? "",
                duration: entry.duration ?? 0,
                pubdate: entry.pubtime ?? 0,
                owner: VideoOwner(
                    mid: entry.upper?.mid ?? 0,
                    name: entry.upper?.name ?? "",
                    face: entry.upper?.face ?? ""
                ),
                stat: VideoStat(
                    view: entry.cntInfo?.play ?? 0,
                    danmaku: entry.cntInfo?.danmaku ?? 0,
                    reply: entry.cntInfo?.reply ?? 0,
                    favorite: entry.cntInfo?.collect ?? 0
                )
            )
        }

        return FavResourcePage(
            hasMore: payload.hasMore ?? false,
            items: items
        )
    }

    public func fetchFavFoldersForResource(
        mid: Int64,
        rid: Int64
    ) async throws -> [FavFolderMembership] {
        guard let url = URL(string: "\(BiliHost.api)/x/v3/fav/folder/created/list-all") else {
            throw BiliAPIError.invalidURL
        }

        struct FolderListAllPayload: Decodable, Sendable {
            struct Entry: Decodable, Sendable {
                let id: Int64
                let title: String?
                let mediaCount: Int?
                let favState: Int?

                private enum CodingKeys: String, CodingKey {
                    case id
                    case title
                    case mediaCount = "media_count"
                    case favState = "fav_state"
                }
            }

            let list: [Entry]?
        }

        let payload: FolderListAllPayload = try await client.request(
            url: url,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "up_mid", value: String(mid)),
                SignedQueryItem(name: "rid", value: String(rid)),
                SignedQueryItem(name: "type", value: "2"),
            ],
            role: .main,
            signing: .none
        )

        return (payload.list ?? []).map { entry in
            FavFolderMembership(
                id: entry.id,
                title: entry.title ?? "默认收藏夹",
                mediaCount: entry.mediaCount ?? 0,
                isFavorited: (entry.favState ?? 0) != 0
            )
        }
    }

    public func updateResourceFavFolders(
        rid: Int64,
        addMediaIDs: [Int64],
        delMediaIDs: [Int64]
    ) async throws {
        guard let creds = try await client.router.credentials(for: .main),
              creds.isLoggedIn,
              !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }

        guard let url = URL(string: "\(BiliHost.api)/x/v3/fav/resource/deal") else {
            throw BiliAPIError.invalidURL
        }

        let addString = addMediaIDs.map(String.init).joined(separator: ",")
        let delString = delMediaIDs.map(String.init).joined(separator: ",")

        let formBody = [
            "rid=\(rid)",
            "type=2",
            "add_media_ids=\(BiliCrypto.rfc3986Encode(addString))",
            "del_media_ids=\(BiliCrypto.rfc3986Encode(delString))",
            "platform=web",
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

    public func createFavFolder(title: String, intro: String = "", isPublic: Bool = true) async throws -> FavFolder {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw BiliAPIError.apiError(code: -400, message: "收藏夹名称不能为空")
        }
        guard let creds = try await client.router.credentials(for: .main),
              creds.isLoggedIn,
              !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.api)/x/v3/fav/folder/add") else {
            throw BiliAPIError.invalidURL
        }

        struct CreatedFolderPayload: Decodable, Sendable {
            let id: Int64
            let title: String?
        }

        let formBody = [
            "title=\(BiliCrypto.rfc3986Encode(trimmed))",
            "intro=\(BiliCrypto.rfc3986Encode(intro))",
            "privacy=\(isPublic ? 0 : 1)",
            "csrf=\(BiliCrypto.rfc3986Encode(creds.csrf))",
        ].joined(separator: "&")

        let payload: CreatedFolderPayload = try await client.request(
            url: url,
            method: .post,
            headers: ["Content-Type": "application/x-www-form-urlencoded"],
            body: Data(formBody.utf8),
            role: .main,
            signing: .none
        )
        return FavFolder(id: payload.id, title: payload.title ?? trimmed, mediaCount: 0)
    }

    public func deleteFavFolder(mediaId: Int64) async throws {
        guard let creds = try await client.router.credentials(for: .main),
              creds.isLoggedIn,
              !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.api)/x/v3/fav/folder/del") else {
            throw BiliAPIError.invalidURL
        }
        let formBody = "media_ids=\(mediaId)&csrf=\(BiliCrypto.rfc3986Encode(creds.csrf))"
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

    public func deleteHistory(aid: Int64) async throws {
        guard let creds = try await client.router.credentials(for: .main),
              creds.isLoggedIn,
              !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }

        guard let url = URL(string: "\(BiliHost.api)/x/v2/history/delete") else {
            throw BiliAPIError.invalidURL
        }

        let formBody = [
            "kid=archive_\(aid)",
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

    public func clearHistory() async throws {
        guard let creds = try await client.router.credentials(for: .main),
              creds.isLoggedIn,
              !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.api)/x/v2/history/clear") else {
            throw BiliAPIError.invalidURL
        }
        let formBody = "csrf=\(BiliCrypto.rfc3986Encode(creds.csrf))"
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

    public func fetchHistoryPaused() async throws -> Bool {
        guard let url = URL(string: "\(BiliHost.api)/x/v2/history/shadow") else {
            throw BiliAPIError.invalidURL
        }
        let paused: Bool = try await client.request(
            url: url,
            method: .get,
            role: .main,
            signing: .none
        )
        return paused
    }

    public func setHistoryPaused(_ paused: Bool) async throws {
        guard let creds = try await client.router.credentials(for: .main),
              creds.isLoggedIn,
              !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.api)/x/v2/history/shadow/set") else {
            throw BiliAPIError.invalidURL
        }
        let formBody = "switch=\(paused ? "true" : "false")&csrf=\(BiliCrypto.rfc3986Encode(creds.csrf))"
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

    public func deleteFromWatchLater(aid: Int64) async throws {
        guard let creds = try await client.router.credentials(for: .main),
              creds.isLoggedIn,
              !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }

        guard let url = URL(string: "\(BiliHost.api)/x/v2/history/toview/del") else {
            throw BiliAPIError.invalidURL
        }

        let formBody = [
            "aid=\(aid)",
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

    public func batchDeleteFromWatchLater(aids: [Int64]) async throws {
        guard !aids.isEmpty else { return }
        guard let creds = try await client.router.credentials(for: .main),
              creds.isLoggedIn,
              !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.api)/x/v2/history/toview/del") else {
            throw BiliAPIError.invalidURL
        }
        let resources = aids.map(String.init).joined(separator: ",")
        let formBody = [
            "resources=\(BiliCrypto.rfc3986Encode(resources))",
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

    public func clearWatchLater(cleanType: Int? = nil) async throws {
        guard let creds = try await client.router.credentials(for: .main),
              creds.isLoggedIn,
              !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.api)/x/v2/history/toview/clear") else {
            throw BiliAPIError.invalidURL
        }
        var pairs: [(String, String)] = [("csrf", creds.csrf)]
        if let cleanType {
            pairs.append(("clean_type", String(cleanType)))
        }
        let formBody = pairs
            .map { "\(BiliCrypto.rfc3986Encode($0.0))=\(BiliCrypto.rfc3986Encode($0.1))" }
            .joined(separator: "&")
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
