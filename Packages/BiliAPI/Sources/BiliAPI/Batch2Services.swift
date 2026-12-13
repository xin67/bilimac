import Foundation

// MARK: - 云端弹幕屏蔽规则与弹幕互动

public enum CloudDanmakuFilterType: Int, CaseIterable, Identifiable, Sendable {
    case keyword = 0
    case regex = 1
    case userHash = 2

    public var id: Int { rawValue }
    public var displayName: String {
        switch self {
        case .keyword: return "关键词"
        case .regex: return "正则表达式"
        case .userHash: return "用户屏蔽"
        }
    }
}

public struct CloudDanmakuFilterRule: Identifiable, Hashable, Sendable {
    public let id: Int64
    public let type: CloudDanmakuFilterType
    public let filter: String

    public init(id: Int64, type: CloudDanmakuFilterType, filter: String) {
        self.id = id
        self.type = type
        self.filter = filter
    }
}

public struct DanmakuCloudService: Sendable {
    public let client: BiliClient

    public init(client: BiliClient) {
        self.client = client
    }

    public func fetchCloudFilters() async throws -> [CloudDanmakuFilterRule] {
        guard let url = URL(string: "\(BiliHost.api)/x/dm/filter/user") else {
            throw BiliAPIError.invalidURL
        }
        struct Payload: Decodable, Sendable {
            struct Rule: Decodable, Sendable {
                let id: Int64
                let type: Int
                let filter: String
            }
            let rule: [Rule]?
        }
        let payload: Payload = try await client.request(
            url: url,
            method: .get,
            role: .main,
            signing: .none
        )
        return (payload.rule ?? []).compactMap { item in
            guard let kind = CloudDanmakuFilterType(rawValue: item.type) else { return nil }
            return CloudDanmakuFilterRule(id: item.id, type: kind, filter: item.filter)
        }
    }

    public func addCloudFilter(filter: String, type: CloudDanmakuFilterType) async throws -> CloudDanmakuFilterRule {
        let trimmed = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw BiliAPIError.apiError(code: -400, message: "屏蔽规则不能为空")
        }
        guard let creds = try await client.router.credentials(for: .main), creds.isLoggedIn, !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.api)/x/dm/filter/user/add") else {
            throw BiliAPIError.invalidURL
        }
        struct AddPayload: Decodable, Sendable {
            let id: Int64?
            let type: Int?
            let filter: String?
        }
        let body = "type=\(type.rawValue)&filter=\(BiliCrypto.rfc3986Encode(trimmed))&csrf=\(BiliCrypto.rfc3986Encode(creds.csrf))"
        let payload: AddPayload = try await client.request(
            url: url,
            method: .post,
            headers: ["Content-Type": "application/x-www-form-urlencoded"],
            body: Data(body.utf8),
            role: .main,
            signing: .none
        )
        return CloudDanmakuFilterRule(
            id: payload.id ?? Int64(Date().timeIntervalSince1970),
            type: CloudDanmakuFilterType(rawValue: payload.type ?? type.rawValue) ?? type,
            filter: payload.filter ?? trimmed
        )
    }

    public func deleteCloudFilter(id: Int64) async throws {
        guard let creds = try await client.router.credentials(for: .main), creds.isLoggedIn, !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.api)/x/dm/filter/user/del") else {
            throw BiliAPIError.invalidURL
        }
        let body = "ids=\(id)&csrf=\(BiliCrypto.rfc3986Encode(creds.csrf))"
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

    public func likeDanmaku(cid: Int64, dmid: Int64, isLike: Bool) async throws {
        guard let creds = try await client.router.credentials(for: .main), creds.isLoggedIn, !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.api)/x/v2/dm/thumbup/add") else {
            throw BiliAPIError.invalidURL
        }
        let body = "oid=\(cid)&dmid=\(dmid)&op=\(isLike ? 1 : 2)&platform=web_player&csrf=\(BiliCrypto.rfc3986Encode(creds.csrf))"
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

    public func reportDanmaku(cid: Int64, dmid: Int64, reason: Int = 1, content: String = "") async throws {
        guard let creds = try await client.router.credentials(for: .main), creds.isLoggedIn, !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.api)/x/dm/report/add") else {
            throw BiliAPIError.invalidURL
        }
        let body = "cid=\(cid)&dmid=\(dmid)&reason=\(reason)&content=\(BiliCrypto.rfc3986Encode(content))&csrf=\(BiliCrypto.rfc3986Encode(creds.csrf))"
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

    public func recallDanmaku(cid: Int64, dmid: Int64) async throws {
        guard let creds = try await client.router.credentials(for: .main), creds.isLoggedIn, !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.api)/x/dm/recall") else {
            throw BiliAPIError.invalidURL
        }
        let body = "cid=\(cid)&dmid=\(dmid)&csrf=\(BiliCrypto.rfc3986Encode(creds.csrf))"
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

// MARK: - SponsorBlock 写操作（提交片段、投票与用户统计）

public struct SponsorBlockPostInput: Sendable, Equatable {
    public let startTime: Double
    public let endTime: Double
    public let category: SponsorSegmentCategory
    public let actionType: SponsorActionType

    public init(
        startTime: Double,
        endTime: Double,
        category: SponsorSegmentCategory,
        actionType: SponsorActionType = .skip
    ) {
        self.startTime = startTime
        self.endTime = endTime
        self.category = category
        self.actionType = actionType
    }
}

public struct SponsorBlockUserStats: Decodable, Sendable, Equatable {
    public let userName: String?
    public let minutesSaved: Double?
    public let segmentCount: Int?
    public let viewCount: Int?

    public init(userName: String? = nil, minutesSaved: Double? = nil, segmentCount: Int? = nil, viewCount: Int? = nil) {
        self.userName = userName
        self.minutesSaved = minutesSaved
        self.segmentCount = segmentCount
        self.viewCount = viewCount
    }
}

public extension SponsorBlockService {
    func postSkipSegments(
        bvid: String,
        cid: Int64,
        videoDuration: Double,
        segments: [SponsorBlockPostInput],
        userID: String,
        baseURL overrideBaseURL: String? = nil
    ) async throws {
        let rawBase = (overrideBaseURL ?? baseURL)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !rawBase.isEmpty, let url = URL(string: "\(rawBase)/api/skipSegments") else {
            throw BiliAPIError.invalidURL
        }
        struct SegmentBody: Encodable {
            let segment: [Double]
            let category: String
            let actionType: String
        }
        struct RequestBody: Encodable {
            let videoID: String
            let cid: String
            let userID: String
            let userAgent: String
            let videoDuration: Double
            let segments: [SegmentBody]
        }
        let body = RequestBody(
            videoID: bvid,
            cid: String(cid),
            userID: userID,
            userAgent: "BiliMac/1.0",
            videoDuration: videoDuration,
            segments: segments.map {
                SegmentBody(
                    segment: [$0.startTime, $0.endTime],
                    category: $0.category.rawValue,
                    actionType: $0.actionType.rawValue
                )
            }
        )
        var req = URLRequest(url: url)
        req.httpMethod = HTTPMethod.post.rawValue
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("BiliMac/1.0", forHTTPHeaderField: "User-Agent")
        req.httpBody = try JSONEncoder().encode(body)

        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw BiliAPIError.decodingFailed("Invalid HTTP response")
        }
        guard (200...299).contains(http.statusCode) else {
            let msg = String(data: data, encoding: .utf8) ?? "HTTP \(http.statusCode)"
            throw BiliAPIError.apiError(code: http.statusCode, message: msg)
        }
    }

    /// type: 1 = upvote, 0 = downvote, 20 = undo
    func voteOnSponsorTime(
        uuid: String,
        type: Int,
        userID: String,
        baseURL overrideBaseURL: String? = nil
    ) async throws {
        let rawBase = (overrideBaseURL ?? baseURL)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !rawBase.isEmpty,
              var components = URLComponents(string: "\(rawBase)/api/voteOnSponsorTime") else {
            throw BiliAPIError.invalidURL
        }
        components.queryItems = [
            URLQueryItem(name: "UUID", value: uuid),
            URLQueryItem(name: "type", value: String(type)),
            URLQueryItem(name: "userID", value: userID),
        ]
        guard let url = components.url else { throw BiliAPIError.invalidURL }
        var req = URLRequest(url: url)
        req.httpMethod = HTTPMethod.post.rawValue
        req.setValue("BiliMac/1.0", forHTTPHeaderField: "User-Agent")
        let (_, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw BiliAPIError.httpStatus((response as? HTTPURLResponse)?.statusCode ?? -1)
        }
    }

    func fetchUserStats(
        userID: String,
        baseURL overrideBaseURL: String? = nil
    ) async throws -> SponsorBlockUserStats {
        let rawBase = (overrideBaseURL ?? baseURL)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !rawBase.isEmpty,
              var components = URLComponents(string: "\(rawBase)/api/userInfo") else {
            throw BiliAPIError.invalidURL
        }
        components.queryItems = [
            URLQueryItem(name: "userID", value: userID),
            URLQueryItem(name: "values", value: #"["userName","minutesSaved","segmentCount","viewCount"]"#),
        ]
        guard let url = components.url else { throw BiliAPIError.invalidURL }
        let (data, response) = try await URLSession.shared.data(from: url)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw BiliAPIError.httpStatus((response as? HTTPURLResponse)?.statusCode ?? -1)
        }
        return try JSONDecoder().decode(SponsorBlockUserStats.self, from: data)
    }
}

// MARK: - 视频笔记服务（Video Notes）

public struct VideoNoteItem: Identifiable, Hashable, Sendable {
    public let id: Int64
    public let cvid: Int64
    public let title: String
    public let summary: String
    public let authorName: String
    public let authorFace: String
    public let authorMid: Int64
    public let pubTimeDesc: String

    public init(
        id: Int64,
        cvid: Int64 = 0,
        title: String,
        summary: String,
        authorName: String = "",
        authorFace: String = "",
        authorMid: Int64 = 0,
        pubTimeDesc: String = ""
    ) {
        self.id = id
        self.cvid = cvid
        self.title = title
        self.summary = summary
        self.authorName = authorName
        self.authorFace = BiliURLNormalizer.normalizeImageURL(authorFace)
        self.authorMid = authorMid
        self.pubTimeDesc = pubTimeDesc
    }
}

public struct VideoNoteService: Sendable {
    public let client: BiliClient

    public init(client: BiliClient) {
        self.client = client
    }

    public func fetchArchiveNotes(aid: Int64, page: Int = 1, pageSize: Int = 20) async throws -> [VideoNoteItem] {
        guard aid > 0 else { return [] }
        guard let url = URL(string: "\(BiliHost.api)/x/note/publish/list/archive") else {
            throw BiliAPIError.invalidURL
        }
        struct Payload: Decodable, Sendable {
            struct Author: Decodable, Sendable {
                let mid: Int64?
                let name: String?
                let face: String?
            }
            struct Entry: Decodable, Sendable {
                let cvid: Int64?
                let noteId: Int64?
                let title: String?
                let summary: String?
                let pubtime: String?
                let author: Author?

                private enum CodingKeys: String, CodingKey {
                    case cvid
                    case noteId = "note_id"
                    case title, summary, pubtime, author
                }
            }
            let list: [Entry]?
        }
        let payload: Payload = try await client.request(
            url: url,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "oid", value: String(aid)),
                SignedQueryItem(name: "oid_type", value: "0"),
                SignedQueryItem(name: "pn", value: String(max(1, page))),
                SignedQueryItem(name: "ps", value: String(max(1, pageSize))),
            ],
            role: .main,
            signing: .none
        )
        return (payload.list ?? []).enumerated().map { idx, item in
            VideoNoteItem(
                id: item.noteId ?? item.cvid ?? Int64(idx + 1),
                cvid: item.cvid ?? 0,
                title: item.title ?? "视频笔记",
                summary: item.summary ?? "",
                authorName: item.author?.name ?? "",
                authorFace: item.author?.face ?? "",
                authorMid: item.author?.mid ?? 0,
                pubTimeDesc: item.pubtime ?? ""
            )
        }
    }

    public func fetchMyNotes(page: Int = 1, pageSize: Int = 20) async throws -> [VideoNoteItem] {
        guard let url = URL(string: "\(BiliHost.api)/x/note/list") else {
            throw BiliAPIError.invalidURL
        }
        struct Payload: Decodable, Sendable {
            struct Entry: Decodable, Sendable {
                let noteId: Int64?
                let title: String?
                let summary: String?
                let mtime: String?

                private enum CodingKeys: String, CodingKey {
                    case noteId = "note_id"
                    case title, summary, mtime
                }
            }
            let list: [Entry]?
        }
        let payload: Payload = try await client.request(
            url: url,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "pn", value: String(max(1, page))),
                SignedQueryItem(name: "ps", value: String(max(1, pageSize))),
            ],
            role: .main,
            signing: .none
        )
        return (payload.list ?? []).compactMap { item in
            guard let nid = item.noteId else { return nil }
            return VideoNoteItem(
                id: nid,
                title: item.title ?? "我的笔记",
                summary: item.summary ?? "",
                pubTimeDesc: item.mtime ?? ""
            )
        }
    }

    public func saveNote(aid: Int64, title: String, content: String, publish: Bool = false) async throws {
        guard let creds = try await client.router.credentials(for: .main), creds.isLoggedIn, !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.api)/x/note/add") else {
            throw BiliAPIError.invalidURL
        }
        let deltaJSON = #"[{"insert":"\#(content.replacingOccurrences(of: "\"", with: "\\\"").replacingOccurrences(of: "\n", with: "\\n"))\n"}]"#
        let fields: [(String, String)] = [
            ("oid", String(aid)),
            ("oid_type", "0"),
            ("title", title),
            ("summary", String(content.prefix(120))),
            ("content", deltaJSON),
            ("cls", "0"),
            ("from", "web"),
            ("publish", publish ? "1" : "0"),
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

    public func deleteNote(noteId: Int64) async throws {
        guard let creds = try await client.router.credentials(for: .main), creds.isLoggedIn, !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.api)/x/note/del") else {
            throw BiliAPIError.invalidURL
        }
        let body = "note_ids=\(noteId)&csrf=\(BiliCrypto.rfc3986Encode(creds.csrf))"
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

// MARK: - PGC 番剧长评 / 短评服务

public struct PgcReviewItem: Identifiable, Hashable, Sendable {
    public let id: Int64
    public let authorName: String
    public let authorFace: String
    public let authorMid: Int64
    public let score: Int
    public let title: String
    public let content: String
    public let likes: Int
    public let ctime: Int64

    public init(
        id: Int64,
        authorName: String,
        authorFace: String = "",
        authorMid: Int64 = 0,
        score: Int = 10,
        title: String = "",
        content: String,
        likes: Int = 0,
        ctime: Int64 = 0
    ) {
        self.id = id
        self.authorName = authorName
        self.authorFace = BiliURLNormalizer.normalizeImageURL(authorFace)
        self.authorMid = authorMid
        self.score = score
        self.title = title
        self.content = content
        self.likes = likes
        self.ctime = ctime
    }
}

public struct PgcReviewService: Sendable {
    public let client: BiliClient

    public init(client: BiliClient) {
        self.client = client
    }

    public func fetchReviews(
        mediaId: Int64,
        isLong: Bool = false,
        sort: Int = 0,
        cursor: String? = nil
    ) async throws -> (items: [PgcReviewItem], nextCursor: String?) {
        guard mediaId > 0 else { return ([], nil) }
        let path = isLong ? "/pgc/review/long/list" : "/pgc/review/short/list"
        guard let url = URL(string: "\(BiliHost.api)\(path)") else {
            throw BiliAPIError.invalidURL
        }
        struct Payload: Decodable, Sendable {
            struct Author: Decodable, Sendable {
                let mid: Int64?
                let uname: String?
                let avatar: String?
            }
            struct Stat: Decodable, Sendable {
                let likes: Int?
            }
            struct Entry: Decodable, Sendable {
                let reviewId: Int64?
                let author: Author?
                let score: Int?
                let title: String?
                let content: String?
                let stat: Stat?
                let ctime: Int64?

                private enum CodingKeys: String, CodingKey {
                    case reviewId = "review_id"
                    case author, score, title, content, stat, ctime
                }
            }
            let list: [Entry]?
            let next: Int64?
        }
        var items = [
            SignedQueryItem(name: "media_id", value: String(mediaId)),
            SignedQueryItem(name: "ps", value: "20"),
            SignedQueryItem(name: "sort", value: String(sort)),
            SignedQueryItem(name: "web_location", value: "666.19"),
        ]
        if let cursor, !cursor.isEmpty {
            items.append(SignedQueryItem(name: "cursor", value: cursor))
        }
        let payload: Payload = try await client.request(
            url: url,
            method: .get,
            queryItems: items,
            role: .main,
            signing: .none
        )
        let mapped = (payload.list ?? []).compactMap { entry -> PgcReviewItem? in
            guard let rid = entry.reviewId else { return nil }
            return PgcReviewItem(
                id: rid,
                authorName: entry.author?.uname ?? "观众",
                authorFace: entry.author?.avatar ?? "",
                authorMid: entry.author?.mid ?? 0,
                score: entry.score ?? 10,
                title: entry.title ?? "",
                content: entry.content ?? "",
                likes: entry.stat?.likes ?? 0,
                ctime: entry.ctime ?? 0
            )
        }
        let next = payload.next.map(String.init)
        return (mapped, next)
    }

    public func likeReview(mediaId: Int64, reviewId: Int64) async throws {
        guard let creds = try await client.router.credentials(for: .main), creds.isLoggedIn, !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.api)/pgc/review/action/like") else {
            throw BiliAPIError.invalidURL
        }
        let body = "media_id=\(mediaId)&review_type=2&review_id=\(reviewId)&csrf=\(BiliCrypto.rfc3986Encode(creds.csrf))"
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

    public func postShortReview(mediaId: Int64, score: Int, content: String, shareFeed: Bool = false) async throws {
        guard let creds = try await client.router.credentials(for: .main), creds.isLoggedIn, !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.api)/pgc/review/short/post") else {
            throw BiliAPIError.invalidURL
        }
        var pairs = [
            ("media_id", String(mediaId)),
            ("score", String(max(2, min(10, score)))),
            ("content", content),
            ("csrf", creds.csrf),
        ]
        if shareFeed { pairs.append(("share_feed", "1")) }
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
}
