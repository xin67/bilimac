import Foundation

// MARK: - 动态高级创作（BFS 图片上传、话题、投票、预约、@提及）

public struct UploadedBfsImage: Sendable, Equatable, Hashable {
    public let url: String
    public let width: Int
    public let height: Int
    public let size: Double

    public init(url: String, width: Int, height: Int, size: Double = 0) {
        self.url = BiliURLNormalizer.normalizeImageURL(url)
        self.width = width
        self.height = height
        self.size = size
    }
}

public struct DynamicTopicItem: Identifiable, Hashable, Sendable {
    public let id: Int64
    public let name: String
    public let description: String
    public let viewCount: Int64
    public let discussCount: Int64

    public init(
        id: Int64,
        name: String,
        description: String = "",
        viewCount: Int64 = 0,
        discussCount: Int64 = 0
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.viewCount = viewCount
        self.discussCount = discussCount
    }
}

public struct MentionCandidateUser: Identifiable, Hashable, Sendable {
    public var id: Int64 { mid }
    public let mid: Int64
    public let name: String
    public let face: String
    public let fans: Int64

    public init(mid: Int64, name: String, face: String = "", fans: Int64 = 0) {
        self.mid = mid
        self.name = name
        self.face = BiliURLNormalizer.normalizeImageURL(face)
        self.fans = fans
    }
}

public struct DynamicVoteOption: Identifiable, Hashable, Sendable {
    public var id: Int { index }
    public let index: Int
    public let desc: String
    public let count: Int64

    public init(index: Int, desc: String, count: Int64 = 0) {
        self.index = index
        self.desc = desc
        self.count = count
    }
}

public struct DynamicVoteDetail: Identifiable, Hashable, Sendable {
    public var id: Int64 { voteId }
    public let voteId: Int64
    public let title: String
    public let choiceCount: Int
    public let totalCount: Int64
    public let endTime: Int64
    public let options: [DynamicVoteOption]
    public let myVotes: [Int]

    public var hasVoted: Bool { !myVotes.isEmpty }
    public var isExpired: Bool { endTime > 0 && Int64(Date().timeIntervalSince1970) > endTime }

    public init(
        voteId: Int64,
        title: String,
        choiceCount: Int = 1,
        totalCount: Int64 = 0,
        endTime: Int64 = 0,
        options: [DynamicVoteOption] = [],
        myVotes: [Int] = []
    ) {
        self.voteId = voteId
        self.title = title
        self.choiceCount = max(1, choiceCount)
        self.totalCount = max(0, totalCount)
        self.endTime = endTime
        self.options = options
        self.myVotes = myVotes
    }
}

public struct DynamicAdvancedService: Sendable {
    public let client: BiliClient

    public init(client: BiliClient) {
        self.client = client
    }

    public func uploadBfsImage(
        data: Data,
        filename: String = "image.jpg",
        biz: String = "new_dyn"
    ) async throws -> UploadedBfsImage {
        guard let creds = try await client.router.credentials(for: .main), creds.isLoggedIn, !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.api)/x/dynamic/feed/draw/upload_bfs") else {
            throw BiliAPIError.invalidURL
        }

        let boundary = "Boundary-\(UUID().uuidString)"
        var body = Data()
        func appendField(_ name: String, _ value: String) {
            body.append(Data("--\(boundary)\r\n".utf8))
            body.append(Data("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n".utf8))
            body.append(Data("\(value)\r\n".utf8))
        }
        appendField("biz", biz)
        appendField("category", "daily")
        appendField("csrf", creds.csrf)
        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"file_up\"; filename=\"\(filename)\"\r\n".utf8))
        body.append(Data("Content-Type: image/jpeg\r\n\r\n".utf8))
        body.append(data)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))

        struct UploadPayload: Decodable, Sendable {
            let imageUrl: String?
            let imageWidth: Int?
            let imageHeight: Int?
            let imgSize: Double?

            private enum CodingKeys: String, CodingKey {
                case imageUrl = "image_url"
                case imageWidth = "image_width"
                case imageHeight = "image_height"
                case imgSize = "img_size"
            }
        }

        let payload: UploadPayload = try await client.request(
            url: url,
            method: .post,
            headers: ["Content-Type": "multipart/form-data; boundary=\(boundary)"],
            body: body,
            role: .main,
            signing: .none
        )
        guard let imgURL = payload.imageUrl, !imgURL.isEmpty else {
            throw BiliAPIError.decodingFailed("BFS upload did not return image_url")
        }
        return UploadedBfsImage(
            url: imgURL,
            width: payload.imageWidth ?? 0,
            height: payload.imageHeight ?? 0,
            size: payload.imgSize ?? 0
        )
    }

    /// 将包含 @用户名 的纯文本拆分为 B 站富文本内容节点（type: 1 纯文本 / type: 2 @提及）
    private static func buildRichContentNodes(
        text: String,
        mentions: [MentionCandidateUser]
    ) -> [[String: Any]] {
        let validMentions = mentions
            .filter { $0.mid > 0 && !$0.name.isEmpty }
            .sorted { $0.name.count > $1.name.count }
        guard !validMentions.isEmpty else {
            return [["raw_text": text, "type": 1, "biz_id": ""]]
        }

        var nodes: [[String: Any]] = []
        var cursor = text.startIndex
        while cursor < text.endIndex {
            var earliestMatch: (range: Range<String.Index>, user: MentionCandidateUser)?
            for user in validMentions {
                let token = "@\(user.name)"
                if let range = text.range(of: token, range: cursor..<text.endIndex) {
                    if earliestMatch == nil || range.lowerBound < earliestMatch!.range.lowerBound {
                        earliestMatch = (range, user)
                    }
                }
            }
            guard let match = earliestMatch else {
                let tail = String(text[cursor...])
                if !tail.isEmpty {
                    nodes.append(["raw_text": tail, "type": 1, "biz_id": ""])
                }
                break
            }
            if match.range.lowerBound > cursor {
                let prefix = String(text[cursor..<match.range.lowerBound])
                nodes.append(["raw_text": prefix, "type": 1, "biz_id": ""])
            }
            nodes.append([
                "raw_text": "@\(match.user.name) ",
                "type": 2,
                "biz_id": String(match.user.mid),
            ])
            cursor = match.range.upperBound
            if cursor < text.endIndex && text[cursor] == " " {
                cursor = text.index(after: cursor)
            }
        }
        return nodes.isEmpty ? [["raw_text": text, "type": 1, "biz_id": ""]] : nodes
    }

    public func createRichDynamic(
        text: String,
        pics: [UploadedBfsImage] = [],
        topic: DynamicTopicItem? = nil,
        voteId: Int64? = nil,
        reserveId: Int64? = nil,
        publishTimeUnix: Int64? = nil,
        mentions: [MentionCandidateUser] = []
    ) async throws -> String {
        guard let creds = try await client.router.credentials(for: .main), creds.isLoggedIn, !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.api)/x/dynamic/feed/create/dyn") else {
            throw BiliAPIError.invalidURL
        }

        let contentNodes = Self.buildRichContentNodes(text: text, mentions: mentions)
        var dynReq: [String: Any] = [
            "content": [
                "contents": contentNodes
            ],
            "scene": pics.isEmpty ? 1 : 2,
            "meta": ["app_meta": ["from": "create.dynamic.web", "mobi_app": "web"]],
        ]

        if !pics.isEmpty {
            dynReq["pics"] = pics.map {
                [
                    "img_src": $0.url,
                    "img_width": $0.width,
                    "img_height": $0.height,
                    "img_size": $0.size,
                ] as [String: Any]
            }
        }
        if let topic {
            dynReq["topic"] = ["id": topic.id, "name": topic.name]
        }
        if let voteId, voteId > 0 {
            dynReq["attach_card"] = ["type": "vote", "biz_id": voteId]
        } else if let reserveId, reserveId > 0 {
            dynReq["attach_card"] = ["type": "reserve", "biz_id": reserveId]
        }
        if let publishTimeUnix, publishTimeUnix > Int64(Date().timeIntervalSince1970) {
            dynReq["option"] = ["timer_pub_time": publishTimeUnix]
        }

        let jsonObj: [String: Any] = ["dyn_req": dynReq]
        let bodyData = try JSONSerialization.data(withJSONObject: jsonObj)

        struct CreatePayload: Decodable, Sendable {
            let dynIdStr: String?
            private enum CodingKeys: String, CodingKey {
                case dynIdStr = "dyn_id_str"
            }
        }

        let payload: CreatePayload = try await client.request(
            url: url,
            method: .post,
            queryItems: [SignedQueryItem(name: "csrf", value: creds.csrf)],
            headers: ["Content-Type": "application/json"],
            body: bodyData,
            role: .main,
            signing: .none
        )
        return payload.dynIdStr ?? ""
    }

    public func fetchTopicRecommend(pageSize: Int = 25) async throws -> [DynamicTopicItem] {
        guard let url = URL(string: "\(BiliHost.api)/x/topic/web/dynamic/rcmd") else {
            throw BiliAPIError.invalidURL
        }
        struct Payload: Decodable, Sendable {
            struct Entry: Decodable, Sendable {
                let id: Int64
                let name: String
                let description: String?
                let view: Int64?
                let discuss: Int64?
            }
            let topicItems: [Entry]?
            private enum CodingKeys: String, CodingKey {
                case topicItems = "topic_items"
            }
        }
        let payload: Payload = try await client.request(
            url: url,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "source", value: "Web"),
                SignedQueryItem(name: "page_size", value: String(pageSize)),
                SignedQueryItem(name: "web_location", value: "333.1365"),
            ],
            role: .main,
            signing: .none
        )
        return (payload.topicItems ?? []).map {
            DynamicTopicItem(
                id: $0.id,
                name: $0.name,
                description: $0.description ?? "",
                viewCount: $0.view ?? 0,
                discussCount: $0.discuss ?? 0
            )
        }
    }

    public func searchPublishTopics(keyword: String) async throws -> [DynamicTopicItem] {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return try await fetchTopicRecommend() }
        guard let url = URL(string: "\(BiliHost.app)/x/topic/pub/search") else {
            throw BiliAPIError.invalidURL
        }
        struct Payload: Decodable, Sendable {
            struct Entry: Decodable, Sendable {
                let id: Int64
                let name: String
                let description: String?
                let view: Int64?
                let discuss: Int64?
            }
            let topicItems: [Entry]?
            private enum CodingKeys: String, CodingKey {
                case topicItems = "topic_items"
            }
        }
        let payload: Payload = try await client.request(
            url: url,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "keywords", value: trimmed),
                SignedQueryItem(name: "content", value: trimmed),
            ],
            role: .main,
            signing: .none
        )
        return (payload.topicItems ?? []).map {
            DynamicTopicItem(
                id: $0.id,
                name: $0.name,
                description: $0.description ?? "",
                viewCount: $0.view ?? 0,
                discussCount: $0.discuss ?? 0
            )
        }
    }

    public func fetchTopicDetail(topicId: Int64) async throws -> DynamicTopicItem {
        guard let url = URL(string: "\(BiliHost.app)/x/topic/web/details/top") else {
            throw BiliAPIError.invalidURL
        }
        struct Payload: Decodable, Sendable {
            struct TopDetails: Decodable, Sendable {
                struct TopicItem: Decodable, Sendable {
                    let id: Int64
                    let name: String
                    let description: String?
                    let view: Int64?
                    let discuss: Int64?
                }
                let topicItem: TopicItem?
                private enum CodingKeys: String, CodingKey {
                    case topicItem = "topic_item"
                }
            }
            let topDetails: TopDetails?
            private enum CodingKeys: String, CodingKey {
                case topDetails = "top_details"
            }
        }
        let payload: Payload = try await client.request(
            url: url,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "topic_id", value: String(topicId)),
                SignedQueryItem(name: "source", value: "Web"),
            ],
            role: .main,
            signing: .none
        )
        guard let item = payload.topDetails?.topicItem else {
            throw BiliAPIError.decodingFailed("Missing topic_item")
        }
        return DynamicTopicItem(
            id: item.id,
            name: item.name,
            description: item.description ?? "",
            viewCount: item.view ?? 0,
            discussCount: item.discuss ?? 0
        )
    }

    public func searchMentionUsers(keyword: String) async throws -> [MentionCandidateUser] {
        guard let url = URL(string: "\(BiliHost.api)/x/polymer/web-dynamic/v1/mention/search") else {
            throw BiliAPIError.invalidURL
        }
        struct Payload: Decodable, Sendable {
            struct Group: Decodable, Sendable {
                struct Item: Decodable, Sendable {
                    let uid: String?
                    let name: String?
                    let face: String?
                    let fans: Int64?
                }
                let items: [Item]?
            }
            let groups: [Group]?
        }
        let payload: Payload = try await client.request(
            url: url,
            method: .get,
            queryItems: [SignedQueryItem(name: "keyword", value: keyword)],
            role: .main,
            signing: .none
        )
        var seen = Set<Int64>()
        var result: [MentionCandidateUser] = []
        for group in payload.groups ?? [] {
            for item in group.items ?? [] {
                guard let uidStr = item.uid, let mid = Int64(uidStr), seen.insert(mid).inserted else { continue }
                result.append(
                    MentionCandidateUser(
                        mid: mid,
                        name: item.name ?? "UID \(mid)",
                        face: item.face ?? "",
                        fans: item.fans ?? 0
                    )
                )
            }
        }
        return result
    }

    public func createVote(
        title: String,
        options: [String],
        choiceCount: Int = 1,
        durationSeconds: Int64 = 86400 * 7
    ) async throws -> Int64 {
        guard let creds = try await client.router.credentials(for: .main), creds.isLoggedIn, !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.api)/x/vote/create") else {
            throw BiliAPIError.invalidURL
        }
        let bodyObj: [String: Any] = [
            "info": [
                "title": title,
                "desc": title,
                "type": 0,
                "duration": durationSeconds,
                "choice_cnt": max(1, min(choiceCount, options.count)),
                "options": options.enumerated().map { ["opt_idx": $0.offset + 1, "opt_desc": $0.element] },
            ] as [String: Any],
            "csrf": creds.csrf,
        ]
        let bodyData = try JSONSerialization.data(withJSONObject: bodyObj)
        struct VotePayload: Decodable, Sendable {
            let voteId: Int64?
            private enum CodingKeys: String, CodingKey { case voteId = "vote_id" }
        }
        let payload: VotePayload = try await client.request(
            url: url,
            method: .post,
            queryItems: [SignedQueryItem(name: "csrf", value: creds.csrf)],
            headers: ["Content-Type": "application/json"],
            body: bodyData,
            role: .main,
            signing: .none
        )
        return payload.voteId ?? 0
    }

    /// 查询投票详情（对齐 PiliPlus Api.voteInfo）
    public func fetchVoteInfo(voteId: Int64) async throws -> DynamicVoteDetail {
        guard voteId > 0 else {
            throw BiliAPIError.apiError(code: -400, message: "无效的投票 ID")
        }
        guard let url = URL(string: "\(BiliHost.api)/x/vote/vote_info") else {
            throw BiliAPIError.invalidURL
        }
        struct Payload: Decodable, Sendable {
            struct Opt: Decodable, Sendable {
                let optIdx: Int?
                let optDesc: String?
                let cnt: Int64?
                private enum CodingKeys: String, CodingKey {
                    case optIdx = "opt_idx"
                    case optDesc = "opt_desc"
                    case cnt
                }
            }
            struct Info: Decodable, Sendable {
                let voteId: Int64?
                let title: String?
                let choiceCnt: Int?
                let cnt: Int64?
                let endTime: Int64?
                let options: [Opt]?
                let myVotes: [Int]?
                private enum CodingKeys: String, CodingKey {
                    case voteId = "vote_id"
                    case title
                    case choiceCnt = "choice_cnt"
                    case cnt
                    case endTime = "end_time"
                    case options
                    case myVotes = "my_votes"
                }
            }
            let info: Info?
            let myVotes: [Int]?
            private enum CodingKeys: String, CodingKey {
                case info
                case myVotes = "my_votes"
            }
        }
        let payload: Payload = try await client.request(
            url: url,
            method: .get,
            queryItems: [SignedQueryItem(name: "vote_id", value: String(voteId))],
            role: .main,
            signing: .none
        )
        let info = payload.info
        let opts = (info?.options ?? []).enumerated().map { idx, opt in
            DynamicVoteOption(
                index: opt.optIdx ?? (idx + 1),
                desc: opt.optDesc ?? "选项 \(idx + 1)",
                count: opt.cnt ?? 0
            )
        }
        return DynamicVoteDetail(
            voteId: info?.voteId ?? voteId,
            title: info?.title ?? "动态投票",
            choiceCount: max(1, info?.choiceCnt ?? 1),
            totalCount: info?.cnt ?? opts.reduce(0) { $0 + $1.count },
            endTime: info?.endTime ?? 0,
            options: opts,
            myVotes: payload.myVotes ?? info?.myVotes ?? []
        )
    }

    /// 参与动态投票（对齐 PiliPlus Api.doVote）
    public func doVote(
        voteId: Int64,
        optionIndices: [Int],
        dynamicId: String = "",
        anonymous: Bool = false
    ) async throws -> DynamicVoteDetail {
        guard voteId > 0, !optionIndices.isEmpty else {
            throw BiliAPIError.apiError(code: -400, message: "请选择投票选项")
        }
        guard let creds = try await client.router.credentials(for: .main), creds.isLoggedIn, !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.api)/x/vote/do_vote") else {
            throw BiliAPIError.invalidURL
        }
        let bodyObj: [String: Any] = [
            "vote_id": voteId,
            "votes": optionIndices,
            "voter_uid": creds.mid,
            "status": anonymous ? 1 : 0,
            "op_bit": 0,
            "dynamic_id": Int64(dynamicId) ?? 0,
            "csrf_token": creds.csrf,
            "csrf": creds.csrf,
        ]
        let bodyData = try JSONSerialization.data(withJSONObject: bodyObj)
        struct DoVotePayload: Decodable, Sendable {
            struct VoteInfo: Decodable, Sendable {
                struct Opt: Decodable, Sendable {
                    let optIdx: Int?
                    let optDesc: String?
                    let cnt: Int64?
                    private enum CodingKeys: String, CodingKey {
                        case optIdx = "opt_idx"
                        case optDesc = "opt_desc"
                        case cnt
                    }
                }
                let voteId: Int64?
                let title: String?
                let choiceCnt: Int?
                let cnt: Int64?
                let endTime: Int64?
                let options: [Opt]?
                let myVotes: [Int]?
                private enum CodingKeys: String, CodingKey {
                    case voteId = "vote_id"
                    case title
                    case choiceCnt = "choice_cnt"
                    case cnt
                    case endTime = "end_time"
                    case options
                    case myVotes = "my_votes"
                }
            }
            let voteInfo: VoteInfo?
            private enum CodingKeys: String, CodingKey {
                case voteInfo = "vote_info"
            }
        }
        let payload: DoVotePayload = try await client.request(
            url: url,
            method: .post,
            queryItems: [SignedQueryItem(name: "csrf", value: creds.csrf)],
            headers: ["Content-Type": "application/json"],
            body: bodyData,
            role: .main,
            signing: .none
        )
        let info = payload.voteInfo
        let opts = (info?.options ?? []).enumerated().map { idx, opt in
            DynamicVoteOption(
                index: opt.optIdx ?? (idx + 1),
                desc: opt.optDesc ?? "选项 \(idx + 1)",
                count: opt.cnt ?? 0
            )
        }
        return DynamicVoteDetail(
            voteId: info?.voteId ?? voteId,
            title: info?.title ?? "动态投票",
            choiceCount: max(1, info?.choiceCnt ?? 1),
            totalCount: info?.cnt ?? opts.reduce(0) { $0 + $1.count },
            endTime: info?.endTime ?? 0,
            options: opts,
            myVotes: info?.myVotes ?? optionIndices
        )
    }

    public func createReserve(title: String, livePlanStartTime: Int64) async throws -> Int64 {
        guard let creds = try await client.router.credentials(for: .main), creds.isLoggedIn, !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.api)/x/new-reserve/up/reserve/create") else {
            throw BiliAPIError.invalidURL
        }
        let body = [
            ("title", title),
            ("type", "10"),
            ("live_plan_start_time", String(livePlanStartTime)),
            ("csrf", creds.csrf),
        ]
            .map { "\(BiliCrypto.rfc3986Encode($0.0))=\(BiliCrypto.rfc3986Encode($0.1))" }
            .joined(separator: "&")
        struct ReservePayload: Decodable, Sendable {
            let sid: Int64?
        }
        let payload: ReservePayload = try await client.request(
            url: url,
            method: .post,
            headers: ["Content-Type": "application/x-www-form-urlencoded"],
            body: Data(body.utf8),
            role: .main,
            signing: .none
        )
        return payload.sid ?? 0
    }
}

// MARK: - 专栏文集（Article List）

public struct ArticleListSummary: Sendable, Equatable {
    public let id: Int64
    public let name: String
    public let summary: String
    public let articles: [ArticleCardItem]

    public init(id: Int64, name: String, summary: String = "", articles: [ArticleCardItem] = []) {
        self.id = id
        self.name = name
        self.summary = summary
        self.articles = articles
    }
}

public extension ArticleService {
    func fetchArticleList(listId: Int64) async throws -> ArticleListSummary {
        guard let url = URL(string: "\(BiliHost.api)/x/article/list/web/articles") else {
            throw BiliAPIError.invalidURL
        }
        struct Payload: Decodable, Sendable {
            struct ListInfo: Decodable, Sendable {
                let id: Int64?
                let name: String?
                let summary: String?
            }
            struct ArticleEntry: Decodable, Sendable {
                let id: Int64
                let title: String?
                let summary: String?
                let imageUrls: [String]?
                let publishTime: Int64?

                private enum CodingKeys: String, CodingKey {
                    case id, title, summary
                    case imageUrls = "image_urls"
                    case publishTime = "publish_time"
                }
            }
            let list: ListInfo?
            let articles: [ArticleEntry]?
        }
        let payload: Payload = try await client.request(
            url: url,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "id", value: String(listId)),
                SignedQueryItem(name: "web_location", value: "333.1400"),
            ],
            role: .main,
            signing: .none
        )
        let cards = (payload.articles ?? []).map { entry in
            ArticleCardItem(
                cvId: entry.id,
                title: entry.title ?? "专栏 cv\(entry.id)",
                summary: entry.summary ?? "",
                authorName: "",
                authorMid: 0,
                cover: entry.imageUrls?.first ?? "",
                publishTime: entry.publishTime ?? 0
            )
        }
        return ArticleListSummary(
            id: payload.list?.id ?? listId,
            name: payload.list?.name ?? "专栏文集",
            summary: payload.list?.summary ?? "",
            articles: cards
        )
    }
}

// MARK: - BGM 音乐详情与同款视频服务

public struct BgmMusicDetail: Sendable, Equatable {
    public let musicId: String
    public let title: String
    public let author: String
    public let cover: String
    public let jumpURL: String
    public let wishListen: Bool
    public let useCount: Int64

    public init(
        musicId: String,
        title: String,
        author: String = "",
        cover: String = "",
        jumpURL: String = "",
        wishListen: Bool = false,
        useCount: Int64 = 0
    ) {
        self.musicId = musicId
        self.title = title
        self.author = author
        self.cover = BiliURLNormalizer.normalizeImageURL(cover)
        self.jumpURL = jumpURL
        self.wishListen = wishListen
        self.useCount = useCount
    }
}

public struct BgmMusicService: Sendable {
    public let client: BiliClient

    public init(client: BiliClient) {
        self.client = client
    }

    public func fetchBgmDetail(musicId: String) async throws -> BgmMusicDetail {
        guard let url = URL(string: "\(BiliHost.api)/x/copyright-music-publicity/bgm/detail") else {
            throw BiliAPIError.invalidURL
        }
        struct Payload: Decodable, Sendable {
            let musicTitle: String?
            let originArtist: String?
            let mvCover: String?
            let wishListen: Bool?
            let wishCount: Int64?
            let musicSource: String?

            private enum CodingKeys: String, CodingKey {
                case musicTitle = "music_title"
                case originArtist = "origin_artist"
                case mvCover = "mv_cover"
                case wishListen = "wish_listen"
                case wishCount = "wish_count"
                case musicSource = "music_source"
            }
        }
        let payload: Payload = try await client.request(
            url: url,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "music_id", value: musicId),
                SignedQueryItem(name: "relation_from", value: "bgm_page"),
            ],
            role: .main,
            signing: .wbi
        )
        return BgmMusicDetail(
            musicId: musicId,
            title: payload.musicTitle ?? musicId,
            author: payload.originArtist ?? payload.musicSource ?? "",
            cover: payload.mvCover ?? "",
            wishListen: payload.wishListen ?? false,
            useCount: payload.wishCount ?? 0
        )
    }

    public func toggleWish(musicId: String, currentlyLiked: Bool) async throws {
        guard let creds = try await client.router.credentials(for: .main), creds.isLoggedIn, !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.api)/x/copyright-music-publicity/bgm/wish/update") else {
            throw BiliAPIError.invalidURL
        }
        let body = "music_id=\(BiliCrypto.rfc3986Encode(musicId))&state=\(currentlyLiked ? 2 : 1)&csrf=\(BiliCrypto.rfc3986Encode(creds.csrf))"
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

    public func fetchRecommendVideos(musicId: String) async throws -> [VideoCardItem] {
        guard let url = URL(string: "\(BiliHost.api)/x/copyright-music-publicity/bgm/recommend_list") else {
            throw BiliAPIError.invalidURL
        }
        struct Payload: Decodable, Sendable {
            struct Entry: Decodable, Sendable {
                let aid: Int64?
                let bvid: String?
                let title: String?
                let cover: String?
                let author: String?
                let mid: Int64?
                let play: Int64?
                let duration: Int?
            }
            let list: [Entry]?
        }
        let payload: Payload = try await client.request(
            url: url,
            method: .get,
            queryItems: [SignedQueryItem(name: "music_id", value: musicId)],
            role: .main,
            signing: .none
        )
        return (payload.list ?? []).compactMap { entry in
            guard let bvid = entry.bvid, !bvid.isEmpty else { return nil }
            return VideoCardItem(
                bvid: bvid,
                aid: entry.aid ?? 0,
                cid: 0,
                title: entry.title ?? bvid,
                pic: entry.cover ?? "",
                duration: entry.duration ?? 0,
                owner: VideoOwner(mid: entry.mid ?? 0, name: entry.author ?? "", face: ""),
                stat: VideoStat(view: entry.play ?? 0, danmaku: 0, reply: 0, favorite: 0, coin: 0, share: 0, like: 0)
            )
        }
    }
}

// MARK: - 电竞赛事详情服务（Match Info）

public struct EsportsMatchDetail: Sendable, Equatable {
    public let id: Int64
    public let title: String
    public let homeName: String
    public let homeLogo: String
    public let homeScore: Int
    public let awayName: String
    public let awayLogo: String
    public let awayScore: Int
    public let liveRoomId: Int64
    public let startTime: Int64

    public init(
        id: Int64,
        title: String,
        homeName: String,
        homeLogo: String = "",
        homeScore: Int = 0,
        awayName: String,
        awayLogo: String = "",
        awayScore: Int = 0,
        liveRoomId: Int64 = 0,
        startTime: Int64 = 0
    ) {
        self.id = id
        self.title = title
        self.homeName = homeName
        self.homeLogo = BiliURLNormalizer.normalizeImageURL(homeLogo)
        self.homeScore = homeScore
        self.awayName = awayName
        self.awayLogo = BiliURLNormalizer.normalizeImageURL(awayLogo)
        self.awayScore = awayScore
        self.liveRoomId = liveRoomId
        self.startTime = startTime
    }
}

public struct EsportsMatchService: Sendable {
    public let client: BiliClient

    public init(client: BiliClient) {
        self.client = client
    }

    public func fetchMatchInfo(contestId: Int64) async throws -> EsportsMatchDetail {
        guard let url = URL(string: "\(BiliHost.api)/x/esports/match/info") else {
            throw BiliAPIError.invalidURL
        }
        struct Payload: Decodable, Sendable {
            struct Team: Decodable, Sendable {
                let title: String?
                let logo: String?
            }
            struct Contest: Decodable, Sendable {
                let id: Int64?
                let gameStage: String?
                let homeScore: Int?
                let awayScore: Int?
                let liveRoom: Int64?
                let stime: Int64?
                let homeTeam: Team?
                let awayTeam: Team?

                private enum CodingKeys: String, CodingKey {
                    case id
                    case gameStage = "game_stage"
                    case homeScore = "home_score"
                    case awayScore = "away_score"
                    case liveRoom = "live_room"
                    case stime
                    case homeTeam = "home_team"
                    case awayTeam = "away_team"
                }
            }
            let contest: Contest?
        }
        let payload: Payload = try await client.request(
            url: url,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "cid", value: String(contestId)),
                SignedQueryItem(name: "platform", value: "2"),
            ],
            role: .main,
            signing: .none
        )
        guard let c = payload.contest else {
            throw BiliAPIError.decodingFailed("Missing contest payload")
        }
        return EsportsMatchDetail(
            id: c.id ?? contestId,
            title: c.gameStage ?? "电竞赛事",
            homeName: c.homeTeam?.title ?? "主队",
            homeLogo: c.homeTeam?.logo ?? "",
            homeScore: c.homeScore ?? 0,
            awayName: c.awayTeam?.title ?? "客队",
            awayLogo: c.awayTeam?.logo ?? "",
            awayScore: c.awayScore ?? 0,
            liveRoomId: c.liveRoom ?? 0,
            startTime: c.stime ?? 0
        )
    }
}
