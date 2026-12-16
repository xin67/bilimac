import Foundation

private struct SearchVideoResponsePayload: Decodable, Sendable {
    struct Item: Decodable, Sendable {
        let aid: Int64?
        let bvid: String?
        let title: String?
        let pic: String?
        let author: String?
        let mid: Int64?
        let upic: String?
        let play: Int64?
        let danmaku: Int64?
        let videoReview: Int64?
        let review: Int64?
        let favorites: Int64?
        let like: Int64?
        let pubdate: Int64?
        let durationSeconds: Int

        private enum CodingKeys: String, CodingKey {
            case aid
            case bvid
            case title
            case pic
            case author
            case mid
            case upic
            case play
            case danmaku
            case videoReview = "video_review"
            case review
            case favorites
            case like
            case pubdate
            case duration
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.aid = try container.decodeIfPresent(Int64.self, forKey: .aid)
            self.bvid = try container.decodeIfPresent(String.self, forKey: .bvid)
            self.title = try container.decodeIfPresent(String.self, forKey: .title)
            self.pic = try container.decodeIfPresent(String.self, forKey: .pic)
            self.author = try container.decodeIfPresent(String.self, forKey: .author)
            self.mid = try container.decodeIfPresent(Int64.self, forKey: .mid)
            self.upic = try container.decodeIfPresent(String.self, forKey: .upic)
            self.play = (try? container.decodeIfPresent(Int64.self, forKey: .play)) ?? 0
            self.danmaku = try? container.decodeIfPresent(Int64.self, forKey: .danmaku)
            self.videoReview = try? container.decodeIfPresent(Int64.self, forKey: .videoReview)
            self.review = try? container.decodeIfPresent(Int64.self, forKey: .review)
            self.favorites = try? container.decodeIfPresent(Int64.self, forKey: .favorites)
            self.like = try? container.decodeIfPresent(Int64.self, forKey: .like)
            self.pubdate = try? container.decodeIfPresent(Int64.self, forKey: .pubdate)

            if let intDuration = try? container.decodeIfPresent(Int.self, forKey: .duration) {
                self.durationSeconds = intDuration
            } else if let strDuration = try? container.decodeIfPresent(String.self, forKey: .duration) {
                self.durationSeconds = BiliDurationParser.parse(strDuration)
            } else {
                self.durationSeconds = 0
            }
        }
    }

    let page: Int?
    let pagesize: Int?
    let numResults: Int?
    let numPages: Int?
    let vVoucher: String?
    let result: [Item]?

    private enum CodingKeys: String, CodingKey {
        case page
        case pagesize
        case numResults
        case numPages
        case vVoucher = "v_voucher"
        case result
    }
}

private struct SearchSuggestEnvelope: Decodable, Sendable {
    struct TagEntry: Decodable, Sendable {
        let value: String?
        let name: String?
    }

    struct ResultBlock: Decodable, Sendable {
        let tag: [TagEntry]?
    }

    struct DataBlock: Decodable, Sendable {
        let result: ResultBlock?
        let tag: [TagEntry]?
    }

    let code: Int?
    let message: String?
    let result: ResultBlock?
    let data: DataBlock?
}

public struct SearchService: Sendable {
    public let client: BiliClient

    public init(client: BiliClient) {
        self.client = client
    }

    public func searchVideos(
        keyword: String,
        page: Int = 1,
        order: SearchOrder = .totalrank,
        duration: Int = 0,
        tids: Int = 0,
        pubTimeBegin: Int64 = 0,
        pubTimeEnd: Int64 = 0
    ) async throws -> SearchVideoPage {
        guard let url = URL(string: "\(BiliHost.api)/x/web-interface/wbi/search/type") else {
            throw BiliAPIError.invalidURL
        }

        var queryItems = [
            SignedQueryItem(name: "search_type", value: "video"),
            SignedQueryItem(name: "keyword", value: keyword),
            SignedQueryItem(name: "page", value: String(page)),
            SignedQueryItem(name: "page_size", value: "20"),
            SignedQueryItem(name: "order", value: order.rawValue),
            SignedQueryItem(name: "duration", value: String(duration)),
            SignedQueryItem(name: "platform", value: "pc"),
            SignedQueryItem(name: "web_location", value: "1430654"),
        ]
        if tids > 0 {
            queryItems.append(SignedQueryItem(name: "tids", value: String(tids)))
        }
        if pubTimeBegin > 0 && pubTimeEnd > 0 {
            queryItems.append(SignedQueryItem(name: "pubtime_begin_s", value: String(pubTimeBegin)))
            queryItems.append(SignedQueryItem(name: "pubtime_end_s", value: String(pubTimeEnd)))
        }

        let encodedKeyword = BiliCrypto.rfc3986Encode(keyword)
        let headers = [
            "Origin": "https://search.bilibili.com",
            "Referer": "https://search.bilibili.com/video?keyword=\(encodedKeyword)",
        ]

        let payload: SearchVideoResponsePayload = try await client.request(
            url: url,
            method: .get,
            queryItems: queryItems,
            headers: headers,
            role: .recommend,
            signing: .wbi
        )

        if let voucher = payload.vVoucher, !voucher.isEmpty {
            throw BiliAPIError.apiError(code: -352, message: "触发风控验证")
        }

        let items = (payload.result ?? []).compactMap { item -> VideoCardItem? in
            let aid = item.aid ?? 0
            let bvid = item.bvid ?? ""
            guard !bvid.isEmpty || aid > 0 else { return nil }
            let cleanTitle = BiliHTMLCleaner.stripHighlightTags(item.title ?? "")
            return VideoCardItem(
                bvid: bvid,
                aid: aid,
                title: cleanTitle,
                pic: item.pic ?? "",
                duration: item.durationSeconds,
                pubdate: item.pubdate ?? 0,
                owner: VideoOwner(
                    mid: item.mid ?? 0,
                    name: item.author ?? "",
                    face: item.upic ?? ""
                ),
                stat: VideoStat(
                    view: item.play ?? 0,
                    danmaku: item.danmaku ?? item.videoReview ?? 0,
                    reply: item.review ?? 0,
                    favorite: item.favorites ?? 0,
                    like: item.like ?? 0
                )
            )
        }

        return SearchVideoPage(
            page: payload.page ?? page,
            pageSize: payload.pagesize ?? 20,
            numResults: payload.numResults ?? items.count,
            numPages: payload.numPages ?? 1,
            items: items
        )
    }

    public func fetchSuggest(term: String) async throws -> [String] {
        guard !term.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return []
        }
        guard let url = URL(string: "\(BiliHost.api)/x/web-interface/suggest") else {
            throw BiliAPIError.invalidURL
        }

        let queryItems = [
            SignedQueryItem(name: "term", value: term),
            SignedQueryItem(name: "highlight", value: "0"),
        ]

        let (data, _) = try await client.sendRaw(
            url: url,
            method: .get,
            queryItems: queryItems,
            role: .recommend,
            signing: .wbi
        )

        let envelope: SearchSuggestEnvelope
        do {
            envelope = try JSONDecoder().decode(SearchSuggestEnvelope.self, from: data)
        } catch {
            throw BiliAPIError.decodingFailed(error.localizedDescription)
        }

        if let code = envelope.code, code != 0 {
            throw BiliAPIError.apiError(code: code, message: envelope.message ?? "")
        }

        let tags = envelope.data?.result?.tag
            ?? envelope.data?.tag
            ?? envelope.result?.tag
            ?? []

        return tags.compactMap { entry -> String? in
            let raw = entry.value ?? entry.name ?? ""
            let cleaned = BiliHTMLCleaner.stripHighlightTags(raw)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return cleaned.isEmpty ? nil : cleaned
        }
    }

    public func fetchTrending(limit: Int = 10) async throws -> [SearchTrendingItem] {
        guard let url = URL(string: "\(BiliHost.api)/x/web-interface/wbi/search/square") else {
            throw BiliAPIError.invalidURL
        }

        struct TrendingPayload: Decodable, Sendable {
            struct TrendingBlock: Decodable, Sendable {
                struct Entry: Decodable, Sendable {
                    let keyword: String?
                    let showName: String?
                    let icon: String?
                    let position: Int?
                    let showLiveIcon: Bool?

                    private enum CodingKeys: String, CodingKey {
                        case keyword
                        case showName = "show_name"
                        case icon
                        case position
                        case showLiveIcon = "show_live_icon"
                    }
                }

                let list: [Entry]?
            }

            let trending: TrendingBlock?
        }

        let payload: TrendingPayload = try await client.request(
            url: url,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "limit", value: String(max(1, limit))),
                SignedQueryItem(name: "platform", value: "web"),
            ],
            role: .recommend,
            signing: .wbi
        )

        return (payload.trending?.list ?? []).enumerated().compactMap { idx, entry in
            let keyword = (entry.keyword ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !keyword.isEmpty else { return nil }
            return SearchTrendingItem(
                keyword: keyword,
                showName: entry.showName ?? keyword,
                icon: entry.icon ?? "",
                position: entry.position ?? (idx + 1),
                showLiveIcon: entry.showLiveIcon ?? false
            )
        }
    }

    /// PiliPlus 完整热搜榜接口 (`/x/v2/search/trending/ranking`)，支持置顶 `top_list`、`show_live_icon` 与 `icon` 徽标
    public func fetchTrendingRanking(
        limit: Int = 10,
        includeTopList: Bool = false
    ) async throws -> SearchTrendingResult {
        guard let url = URL(string: "\(BiliHost.api)/x/v2/search/trending/ranking") else {
            throw BiliAPIError.invalidURL
        }

        struct RankingPayload: Decodable, Sendable {
            struct Entry: Decodable, Sendable {
                let keyword: String?
                let showName: String?
                let icon: String?
                let position: Int?
                let showLiveIcon: Bool?
                let recommendReason: String?

                private enum CodingKeys: String, CodingKey {
                    case keyword
                    case showName = "show_name"
                    case icon
                    case position
                    case showLiveIcon = "show_live_icon"
                    case recommendReason = "recommend_reason"
                }
            }

            let list: [Entry]?
            let topList: [Entry]?

            private enum CodingKeys: String, CodingKey {
                case list
                case topList = "top_list"
            }
        }

        do {
            let payload: RankingPayload = try await client.request(
                url: url,
                method: .get,
                queryItems: [
                    SignedQueryItem(name: "limit", value: String(max(1, limit))),
                ],
                headers: ["Referer": BiliHost.web],
                role: .recommend,
                signing: .none
            )

            var combined: [SearchTrendingItem] = []
            var topCount = 0
            if includeTopList, let tops = payload.topList {
                for (idx, entry) in tops.enumerated() {
                    let keyword = (entry.keyword ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !keyword.isEmpty else { continue }
                    combined.append(
                        SearchTrendingItem(
                            keyword: keyword,
                            showName: entry.showName ?? keyword,
                            icon: entry.icon ?? "",
                            position: idx + 1,
                            showLiveIcon: entry.showLiveIcon ?? false,
                            recommendReason: (entry.recommendReason ?? "").replacingOccurrences(of: "·", with: " "),
                            isTopPinned: true
                        )
                    )
                }
                topCount = combined.count
            }

            for (idx, entry) in (payload.list ?? []).enumerated() {
                let keyword = (entry.keyword ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !keyword.isEmpty else { continue }
                combined.append(
                    SearchTrendingItem(
                        keyword: keyword,
                        showName: entry.showName ?? keyword,
                        icon: entry.icon ?? "",
                        position: entry.position ?? (idx + 1),
                        showLiveIcon: entry.showLiveIcon ?? false,
                        recommendReason: (entry.recommendReason ?? "").replacingOccurrences(of: "·", with: " "),
                        isTopPinned: false
                    )
                )
            }

            if !combined.isEmpty {
                return SearchTrendingResult(items: combined, topCount: topCount)
            }
        } catch {
            // Fallback to web square trending endpoint below
        }

        let fallback = try await fetchTrending(limit: limit)
        return SearchTrendingResult(items: fallback, topCount: 0)
    }

    /// PiliPlus 搜索发现接口 (`https://app.bilibili.com/x/v2/search/recommend`)
    public func fetchSearchRecommend() async throws -> [SearchTrendingItem] {
        guard let url = URL(string: "\(BiliHost.app)/x/v2/search/recommend") else {
            throw BiliAPIError.invalidURL
        }

        struct RecommendPayload: Decodable, Sendable {
            struct Entry: Decodable, Sendable {
                let keyword: String?
                let showName: String?
                let icon: String?
                let showLiveIcon: Bool?
                let recommendReason: String?

                private enum CodingKeys: String, CodingKey {
                    case keyword
                    case showName = "show_name"
                    case icon
                    case showLiveIcon = "show_live_icon"
                    case recommendReason = "recommend_reason"
                }
            }

            let list: [Entry]?
        }

        let payload: RecommendPayload = try await client.request(
            url: url,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "build", value: "8430300"),
                SignedQueryItem(name: "channel", value: "master"),
                SignedQueryItem(name: "version", value: "8.43.0"),
                SignedQueryItem(name: "c_locale", value: "zh_CN"),
                SignedQueryItem(name: "mobi_app", value: "android"),
                SignedQueryItem(name: "platform", value: "android"),
                SignedQueryItem(name: "s_locale", value: "zh_CN"),
                SignedQueryItem(name: "from", value: "2"),
            ],
            role: .recommend,
            signing: .none
        )

        return (payload.list ?? []).enumerated().compactMap { idx, entry in
            let keyword = (entry.keyword ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !keyword.isEmpty else { return nil }
            let reason = (entry.recommendReason ?? "")
                .replacingOccurrences(of: "·", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return SearchTrendingItem(
                keyword: keyword,
                showName: entry.showName ?? keyword,
                icon: entry.icon ?? "",
                position: idx + 1,
                showLiveIcon: entry.showLiveIcon ?? false,
                recommendReason: reason
            )
        }
    }

    public func searchUsers(
        keyword: String,
        page: Int = 1,
        order: SearchUserOrder = .defaultOrder,
        userType: SearchUserTypeFilter = .all
    ) async throws -> SearchUserPage {
        guard let url = URL(string: "\(BiliHost.api)/x/web-interface/wbi/search/type") else {
            throw BiliAPIError.invalidURL
        }

        struct SearchUserResponsePayload: Decodable, Sendable {
            struct Entry: Decodable, Sendable {
                struct OfficialVerify: Decodable, Sendable {
                    let desc: String?
                }

                let mid: Int64?
                let uname: String?
                let upic: String?
                let usign: String?
                let fans: Int64?
                let videos: Int?
                let level: Int?
                let isLive: Int?
                let roomId: Int64?
                let officialVerify: OfficialVerify?

                private enum CodingKeys: String, CodingKey {
                    case mid
                    case uname
                    case upic
                    case usign
                    case fans
                    case videos
                    case level
                    case isLive = "is_live"
                    case roomId = "room_id"
                    case officialVerify = "official_verify"
                }
            }

            let page: Int?
            let pagesize: Int?
            let numResults: Int?
            let numPages: Int?
            let vVoucher: String?
            let result: [Entry]?

            private enum CodingKeys: String, CodingKey {
                case page
                case pagesize
                case numResults
                case numPages
                case vVoucher = "v_voucher"
                case result
            }
        }

        var queryItems = [
            SignedQueryItem(name: "search_type", value: "bili_user"),
            SignedQueryItem(name: "keyword", value: keyword),
            SignedQueryItem(name: "page", value: String(max(1, page))),
            SignedQueryItem(name: "page_size", value: "20"),
            SignedQueryItem(name: "platform", value: "pc"),
            SignedQueryItem(name: "web_location", value: "1430654"),
        ]
        if !order.orderParam.isEmpty {
            queryItems.append(SignedQueryItem(name: "order", value: order.orderParam))
            queryItems.append(SignedQueryItem(name: "order_sort", value: String(order.orderSortParam)))
        }
        if userType != .all {
            queryItems.append(SignedQueryItem(name: "user_type", value: String(userType.rawValue)))
        }

        let payload: SearchUserResponsePayload = try await client.request(
            url: url,
            method: .get,
            queryItems: queryItems,
            headers: ["Referer": BiliHost.web],
            role: .recommend,
            signing: .wbi
        )

        if let voucher = payload.vVoucher, !voucher.isEmpty {
            throw BiliAPIError.apiError(code: -352, message: "触发风控验证")
        }

        let items = (payload.result ?? []).compactMap { entry -> SearchUserItem? in
            guard let mid = entry.mid, mid > 0 else { return nil }
            return SearchUserItem(
                mid: mid,
                uname: BiliHTMLCleaner.stripHighlightTags(entry.uname ?? ""),
                upic: entry.upic ?? "",
                usign: entry.usign ?? "",
                fans: entry.fans ?? 0,
                videos: entry.videos ?? 0,
                level: entry.level ?? 0,
                officialVerifyDesc: entry.officialVerify?.desc ?? "",
                isLive: (entry.isLive ?? 0) == 1,
                roomId: entry.roomId ?? 0
            )
        }

        return SearchUserPage(
            page: payload.page ?? page,
            pageSize: payload.pagesize ?? 20,
            numResults: payload.numResults ?? items.count,
            numPages: payload.numPages ?? 1,
            items: items
        )
    }

    public func searchPgc(
        keyword: String,
        page: Int = 1,
        searchType: String = "media_bangumi"
    ) async throws -> SearchPgcPage {
        guard let url = URL(string: "\(BiliHost.api)/x/web-interface/wbi/search/type") else {
            throw BiliAPIError.invalidURL
        }

        struct SearchPgcResponsePayload: Decodable, Sendable {
            struct MediaScore: Decodable, Sendable {
                let score: Double?
            }

            struct Entry: Decodable, Sendable {
                let seasonId: Int64?
                let mediaId: Int64?
                let title: String?
                let cover: String?
                let styles: String?
                let areas: String?
                let indexShow: String?
                let seasonTypeName: String?
                let mediaScore: MediaScore?

                private enum CodingKeys: String, CodingKey {
                    case seasonId = "season_id"
                    case mediaId = "media_id"
                    case title
                    case cover
                    case styles
                    case areas
                    case indexShow = "index_show"
                    case seasonTypeName = "season_type_name"
                    case mediaScore = "media_score"
                }
            }

            let page: Int?
            let pagesize: Int?
            let numResults: Int?
            let numPages: Int?
            let vVoucher: String?
            let result: [Entry]?

            private enum CodingKeys: String, CodingKey {
                case page
                case pagesize
                case numResults
                case numPages
                case vVoucher = "v_voucher"
                case result
            }
        }

        let queryItems = [
            SignedQueryItem(name: "search_type", value: searchType),
            SignedQueryItem(name: "keyword", value: keyword),
            SignedQueryItem(name: "page", value: String(max(1, page))),
            SignedQueryItem(name: "page_size", value: "20"),
            SignedQueryItem(name: "platform", value: "pc"),
            SignedQueryItem(name: "web_location", value: "1430654"),
        ]

        let payload: SearchPgcResponsePayload = try await client.request(
            url: url,
            method: .get,
            queryItems: queryItems,
            headers: ["Referer": BiliHost.web],
            role: .recommend,
            signing: .wbi
        )

        if let voucher = payload.vVoucher, !voucher.isEmpty {
            throw BiliAPIError.apiError(code: -352, message: "触发风控验证")
        }

        let items = (payload.result ?? []).compactMap { entry -> PgcCardItem? in
            guard let seasonId = entry.seasonId, seasonId > 0 else { return nil }
            let scoreText: String
            if let score = entry.mediaScore?.score, score > 0 {
                scoreText = String(format: "%.1f分", score)
            } else {
                scoreText = ""
            }
            let subtitleParts = [entry.areas, entry.styles]
                .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            return PgcCardItem(
                seasonId: seasonId,
                mediaId: entry.mediaId ?? 0,
                title: BiliHTMLCleaner.stripHighlightTags(entry.title ?? ""),
                cover: entry.cover ?? "",
                badge: entry.seasonTypeName ?? "",
                indexShow: entry.indexShow ?? "",
                score: scoreText,
                subtitle: subtitleParts.joined(separator: " · ")
            )
        }

        return SearchPgcPage(
            page: payload.page ?? page,
            pageSize: payload.pagesize ?? 20,
            numResults: payload.numResults ?? items.count,
            numPages: payload.numPages ?? 1,
            items: items
        )
    }

    public func searchLiveRooms(
        keyword: String,
        page: Int = 1
    ) async throws -> SearchLivePage {
        guard let url = URL(string: "\(BiliHost.api)/x/web-interface/wbi/search/type") else {
            throw BiliAPIError.invalidURL
        }

        struct SearchLiveResponsePayload: Decodable, Sendable {
            struct Entry: Decodable, Sendable {
                let roomid: Int64?
                let uid: Int64?
                let title: String?
                let uname: String?
                let uface: String?
                let userCover: String?
                let cover: String?
                let online: Int64?
                let cateName: String?

                private enum CodingKeys: String, CodingKey {
                    case roomid
                    case uid
                    case title
                    case uname
                    case uface
                    case userCover = "user_cover"
                    case cover
                    case online
                    case cateName = "cate_name"
                }
            }

            let page: Int?
            let pagesize: Int?
            let numResults: Int?
            let numPages: Int?
            let vVoucher: String?
            let result: [Entry]?

            private enum CodingKeys: String, CodingKey {
                case page
                case pagesize
                case numResults
                case numPages
                case vVoucher = "v_voucher"
                case result
            }
        }

        let payload: SearchLiveResponsePayload = try await client.request(
            url: url,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "search_type", value: "live_room"),
                SignedQueryItem(name: "keyword", value: keyword),
                SignedQueryItem(name: "page", value: String(max(1, page))),
                SignedQueryItem(name: "page_size", value: "20"),
                SignedQueryItem(name: "platform", value: "pc"),
                SignedQueryItem(name: "web_location", value: "1430654"),
            ],
            headers: ["Referer": BiliHost.web],
            role: .recommend,
            signing: .wbi
        )

        if let voucher = payload.vVoucher, !voucher.isEmpty {
            throw BiliAPIError.apiError(code: -352, message: "触发风控验证")
        }

        let items = (payload.result ?? []).compactMap { entry -> LiveRoomCard? in
            guard let roomId = entry.roomid, roomId > 0 else { return nil }
            let coverStr = (entry.userCover?.isEmpty == false ? entry.userCover : entry.cover) ?? ""
            return LiveRoomCard(
                roomId: roomId,
                uid: entry.uid ?? 0,
                title: BiliHTMLCleaner.stripHighlightTags(entry.title ?? ""),
                uname: BiliHTMLCleaner.stripHighlightTags(entry.uname ?? ""),
                face: entry.uface ?? "",
                cover: coverStr,
                areaName: entry.cateName ?? "",
                parentAreaName: "",
                online: entry.online ?? 0
            )
        }

        return SearchLivePage(
            page: payload.page ?? page,
            pageSize: payload.pagesize ?? 20,
            numResults: payload.numResults ?? items.count,
            numPages: payload.numPages ?? 1,
            items: items
        )
    }

    public func searchArticles(
        keyword: String,
        page: Int = 1,
        order: SearchArticleOrder = .totalrank,
        categoryId: Int = 0
    ) async throws -> SearchArticlePage {
        guard let url = URL(string: "\(BiliHost.api)/x/web-interface/wbi/search/type") else {
            throw BiliAPIError.invalidURL
        }

        struct SearchArticleResponsePayload: Decodable, Sendable {
            struct Entry: Decodable, Sendable {
                let id: Int64?
                let mid: Int64?
                let title: String?
                let desc: String?
                let imageUrls: [String]?
                let view: Int64?
                let like: Int64?
                let reply: Int64?
                let pubTime: Int64?

                private enum CodingKeys: String, CodingKey {
                    case id
                    case mid
                    case title
                    case desc
                    case imageUrls = "image_urls"
                    case view
                    case like
                    case reply
                    case pubTime = "pub_time"
                }
            }

            let page: Int?
            let pagesize: Int?
            let numResults: Int?
            let numPages: Int?
            let vVoucher: String?
            let result: [Entry]?

            private enum CodingKeys: String, CodingKey {
                case page
                case pagesize
                case numResults
                case numPages
                case vVoucher = "v_voucher"
                case result
            }
        }

        var queryItems = [
            SignedQueryItem(name: "search_type", value: "article"),
            SignedQueryItem(name: "keyword", value: keyword),
            SignedQueryItem(name: "page", value: String(max(1, page))),
            SignedQueryItem(name: "page_size", value: "20"),
            SignedQueryItem(name: "order", value: order.rawValue),
            SignedQueryItem(name: "platform", value: "pc"),
            SignedQueryItem(name: "web_location", value: "1430654"),
        ]
        if categoryId > 0 {
            queryItems.append(SignedQueryItem(name: "category_id", value: String(categoryId)))
        }

        let payload: SearchArticleResponsePayload = try await client.request(
            url: url,
            method: .get,
            queryItems: queryItems,
            headers: ["Referer": BiliHost.web],
            role: .recommend,
            signing: .wbi
        )

        if let voucher = payload.vVoucher, !voucher.isEmpty {
            throw BiliAPIError.apiError(code: -352, message: "触发风控验证")
        }

        let items = (payload.result ?? []).compactMap { entry -> ArticleCardItem? in
            guard let cvId = entry.id, cvId > 0 else { return nil }
            return ArticleCardItem(
                cvId: cvId,
                title: BiliHTMLCleaner.stripHighlightTags(entry.title ?? ""),
                summary: BiliHTMLCleaner.stripHighlightTags(entry.desc ?? ""),
                authorMid: entry.mid ?? 0,
                cover: entry.imageUrls?.first ?? "",
                viewCount: entry.view ?? 0,
                likeCount: entry.like ?? 0,
                replyCount: entry.reply ?? 0,
                publishTime: entry.pubTime ?? 0
            )
        }

        return SearchArticlePage(
            page: payload.page ?? page,
            pageSize: payload.pagesize ?? 20,
            numResults: payload.numResults ?? items.count,
            numPages: payload.numPages ?? 1,
            items: items
        )
    }
}

public struct SearchPgcPage: Sendable, Equatable {
    public let page: Int
    public let pageSize: Int
    public let numResults: Int
    public let numPages: Int
    public let items: [PgcCardItem]

    public init(
        page: Int,
        pageSize: Int,
        numResults: Int,
        numPages: Int,
        items: [PgcCardItem]
    ) {
        self.page = page
        self.pageSize = pageSize
        self.numResults = numResults
        self.numPages = numPages
        self.items = items
    }
}
