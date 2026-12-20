import Foundation

private struct FlexibleInt64: Decodable, Sendable {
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

private struct DynamicFeedResponsePayload: Decodable, Sendable {
    final class Item: Decodable, Sendable {
        struct Modules: Decodable, Sendable {
            struct AuthorModule: Decodable, Sendable {
                let mid: Int64?
                let name: String?
                let face: String?
                let pubAction: String?
                let pubTime: String?

                private enum CodingKeys: String, CodingKey {
                    case mid
                    case name
                    case face
                    case pubAction = "pub_action"
                    case pubTime = "pub_time"
                }
            }

            struct DynamicModule: Decodable, Sendable {
                struct RichTextNode: Decodable, Sendable {
                    struct EmojiInfo: Decodable, Sendable {
                        let text: String?
                        let iconURL: String?
                        let size: Int?

                        private enum CodingKeys: String, CodingKey {
                            case text
                            case iconURL = "icon_url"
                            case size
                        }
                    }

                    let type: String?
                    let text: String?
                    let emoji: EmojiInfo?
                }

                struct Desc: Decodable, Sendable {
                    let text: String?
                    let richTextNodes: [RichTextNode]?

                    private enum CodingKeys: String, CodingKey {
                        case text
                        case richTextNodes = "rich_text_nodes"
                    }
                }

                struct Major: Decodable, Sendable {
                    struct Archive: Decodable, Sendable {
                        struct Stat: Decodable, Sendable {
                            let play: FlexibleInt64?
                            let danmaku: FlexibleInt64?
                        }

                        let aid: FlexibleInt64?
                        let bvid: String?
                        let title: String?
                        let desc: String?
                        let cover: String?
                        let durationText: String?
                        let stat: Stat?

                        private enum CodingKeys: String, CodingKey {
                            case aid
                            case bvid
                            case title
                            case desc
                            case cover
                            case durationText = "duration_text"
                            case stat
                        }
                    }

                    struct Draw: Decodable, Sendable {
                        struct DrawItem: Decodable, Sendable {
                            let src: String?
                            let liveURL: String?

                            private enum CodingKeys: String, CodingKey {
                                case src
                                case liveURL = "live_url"
                            }
                        }
                        let items: [DrawItem]?
                    }

                    struct Opus: Decodable, Sendable {
                        struct Summary: Decodable, Sendable {
                            let text: String?
                            let richTextNodes: [RichTextNode]?

                            private enum CodingKeys: String, CodingKey {
                                case text
                                case richTextNodes = "rich_text_nodes"
                            }
                        }
                        struct Pic: Decodable, Sendable {
                            let url: String?
                            let liveURL: String?

                            private enum CodingKeys: String, CodingKey {
                                case url
                                case liveURL = "live_url"
                            }
                        }
                        let title: String?
                        let summary: Summary?
                        let pics: [Pic]?
                        let jumpURL: String?
                        let foldAction: [String]?

                        private enum CodingKeys: String, CodingKey {
                            case title
                            case summary
                            case pics
                            case jumpURL = "jump_url"
                            case foldAction = "fold_action"
                        }
                    }

                    struct Article: Decodable, Sendable {
                        let id: FlexibleInt64?
                        let title: String?
                        let desc: String?
                        let covers: [String]?
                        let jumpURL: String?

                        private enum CodingKeys: String, CodingKey {
                            case id
                            case title
                            case desc
                            case covers
                            case jumpURL = "jump_url"
                        }
                    }

                    struct LiveRcmd: Decodable, Sendable {
                        let content: String?
                    }

                    struct Pgc: Decodable, Sendable {
                        struct Stat: Decodable, Sendable {
                            let play: FlexibleInt64?
                            let danmaku: FlexibleInt64?
                        }
                        let epid: FlexibleInt64?
                        let seasonId: FlexibleInt64?
                        let title: String?
                        let cover: String?
                        let stat: Stat?

                        private enum CodingKeys: String, CodingKey {
                            case epid
                            case seasonId = "season_id"
                            case title
                            case cover
                            case stat
                        }
                    }

                    let type: String?
                    let archive: Archive?
                    let draw: Draw?
                    let opus: Opus?
                    let article: Article?
                    let liveRcmd: LiveRcmd?
                    let pgc: Pgc?

                    private enum CodingKeys: String, CodingKey {
                        case type
                        case archive
                        case draw
                        case opus
                        case article
                        case liveRcmd = "live_rcmd"
                        case pgc
                    }
                }

                struct Topic: Decodable, Sendable {
                    let id: FlexibleInt64?
                    let name: String?
                }

                struct Additional: Decodable, Sendable {
                    struct Vote: Decodable, Sendable {
                        let voteId: FlexibleInt64?
                        let desc: String?

                        private enum CodingKeys: String, CodingKey {
                            case voteId = "vote_id"
                            case desc
                        }
                    }

                    let type: String?
                    let vote: Vote?
                }

                let desc: Desc?
                let major: Major?
                let topic: Topic?
                let additional: Additional?
            }

            struct TagModule: Decodable, Sendable {
                let text: String?
            }

            struct StatModule: Decodable, Sendable {
                struct CountItem: Decodable, Sendable {
                    let count: FlexibleInt64?
                    let status: Bool?
                }
                let forward: CountItem?
                let comment: CountItem?
                let like: CountItem?
            }

            let moduleAuthor: AuthorModule?
            let moduleDynamic: DynamicModule?
            let moduleStat: StatModule?
            let moduleTag: TagModule?

            private enum CodingKeys: String, CodingKey {
                case moduleAuthor = "module_author"
                case moduleDynamic = "module_dynamic"
                case moduleStat = "module_stat"
                case moduleTag = "module_tag"
            }
        }

        struct Basic: Decodable, Sendable {
            let commentIdStr: String?
            let commentType: Int?

            private enum CodingKeys: String, CodingKey {
                case commentIdStr = "comment_id_str"
                case commentType = "comment_type"
            }
        }

        let idStr: String?
        let type: String?
        let basic: Basic?
        let modules: Modules?
        let orig: Item?

        private enum CodingKeys: String, CodingKey {
            case idStr = "id_str"
            case type
            case basic
            case modules
            case orig
        }
    }

    let hasMore: Bool?
    let offset: String?
    let items: [Item]?

    private enum CodingKeys: String, CodingKey {
        case hasMore = "has_more"
        case offset
        case items
    }
}

public struct DynamicService: Sendable {
    public static let defaultFeatures = "itemOpusStyle,listOnlyfans,opusBigCover,onlyfansVote,decorationCard,onlyfansAssetsV2,forwardListHidden,ugcDelete,onlyfansQaCard,commentsNewVersion"

    public let client: BiliClient

    public init(client: BiliClient) {
        self.client = client
    }

    public func fetchFeed(
        type: DynamicFeedType = .video,
        offset: String? = nil,
        hostMid: Int64? = nil
    ) async throws -> DynamicFeedPage {
        guard let url = URL(string: "\(BiliHost.api)/x/polymer/web-dynamic/v1/feed/all") else {
            throw BiliAPIError.invalidURL
        }

        var queryItems = [
            SignedQueryItem(name: "type", value: type.rawValue),
            SignedQueryItem(name: "features", value: Self.defaultFeatures),
        ]
        if let hostMid, hostMid > 0 {
            queryItems.append(SignedQueryItem(name: "host_mid", value: String(hostMid)))
        }
        if let offset, !offset.isEmpty {
            queryItems.append(SignedQueryItem(name: "offset", value: offset))
        }

        let payload: DynamicFeedResponsePayload = try await client.request(
            url: url,
            method: .get,
            queryItems: queryItems,
            role: .main,
            signing: .none
        )

        return Self.mapDynamicFeedPayload(payload)
    }

    public func fetchUpPortalList() async throws -> [DynamicUpItem] {
        guard let url = URL(string: "\(BiliHost.api)/x/polymer/web-dynamic/v1/portal") else {
            throw BiliAPIError.invalidURL
        }

        struct PortalPayload: Decodable, Sendable {
            struct UpItem: Decodable, Sendable {
                let mid: FlexibleInt64?
                let uname: String?
                let face: String?
                let hasUpdate: Bool?

                private enum CodingKeys: String, CodingKey {
                    case mid
                    case uname
                    case face
                    case hasUpdate = "has_update"
                }
            }

            enum UpListContainer: Decodable, Sendable {
                case list([UpItem])
                case wrapped([UpItem])

                var items: [UpItem] {
                    switch self {
                    case let .list(arr), let .wrapped(arr):
                        return arr
                    }
                }

                private enum CodingKeys: String, CodingKey {
                    case items
                }

                init(from decoder: Decoder) throws {
                    if let container = try? decoder.container(keyedBy: CodingKeys.self),
                       let wrappedItems = try? container.decodeIfPresent([UpItem].self, forKey: .items) {
                        self = .wrapped(wrappedItems)
                        return
                    }
                    if let single = try? decoder.singleValueContainer(),
                       let array = try? single.decode([UpItem].self) {
                        self = .list(array)
                        return
                    }
                    self = .list([])
                }
            }

            struct LiveUsers: Decodable, Sendable {
                struct LiveItem: Decodable, Sendable {
                    let mid: FlexibleInt64?
                }
                let items: [LiveItem]?
            }

            let upList: UpListContainer?
            let liveUsers: LiveUsers?

            private enum CodingKeys: String, CodingKey {
                case upList = "up_list"
                case liveUsers = "live_users"
            }
        }

        let payload: PortalPayload = try await client.request(
            url: url,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "up_list_more", value: "1"),
                SignedQueryItem(name: "web_location", value: "333.1365"),
            ],
            role: .main,
            signing: .none
        )

        let liveMids = Set((payload.liveUsers?.items ?? []).compactMap { $0.mid?.value })
        var seen = Set<Int64>()
        return (payload.upList?.items ?? []).compactMap { raw in
            guard let mid = raw.mid?.value, mid > 0, seen.insert(mid).inserted else { return nil }
            let uname = (raw.uname ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !uname.isEmpty else { return nil }
            return DynamicUpItem(
                mid: mid,
                uname: uname,
                face: raw.face ?? "",
                hasUpdate: raw.hasUpdate ?? false,
                isLive: liveMids.contains(mid)
            )
        }
    }

    public func fetchSpaceFeed(
        mid: Int64,
        offset: String? = nil
    ) async throws -> DynamicFeedPage {
        guard mid > 0 else {
            throw BiliAPIError.apiError(code: -400, message: "无效的用户 UID")
        }
        guard let url = URL(string: "\(BiliHost.api)/x/polymer/web-dynamic/v1/feed/space") else {
            throw BiliAPIError.invalidURL
        }

        var queryItems = [
            SignedQueryItem(name: "host_mid", value: String(mid)),
            SignedQueryItem(name: "features", value: Self.defaultFeatures),
        ]
        if let offset, !offset.isEmpty {
            queryItems.append(SignedQueryItem(name: "offset", value: offset))
        }

        let payload: DynamicFeedResponsePayload = try await client.request(
            url: url,
            method: .get,
            queryItems: queryItems,
            role: .main,
            signing: .none
        )

        return Self.mapDynamicFeedPayload(payload)
    }

    public func fetchDynamicDetail(id: String) async throws -> DynamicFeedItem {
        let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw BiliAPIError.apiError(code: -400, message: "无效的动态 ID")
        }
        guard let url = URL(string: "\(BiliHost.api)/x/polymer/web-dynamic/v1/detail") else {
            throw BiliAPIError.invalidURL
        }
        struct DetailPayload: Decodable, Sendable {
            let item: DynamicFeedResponsePayload.Item?
        }
        let payload: DetailPayload = try await client.request(
            url: url,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "id", value: trimmed),
                SignedQueryItem(name: "features", value: Self.defaultFeatures),
            ],
            role: .main,
            signing: .none
        )
        guard let rawItem = payload.item else {
            throw BiliAPIError.apiError(code: -404, message: "未找到该动态详情")
        }
        let page = Self.mapDynamicFeedPayload(
            DynamicFeedResponsePayload(hasMore: false, offset: nil, items: [rawItem])
        )
        guard let mapped = page.items.first else {
            throw BiliAPIError.decodingFailed("无法解析动态详情")
        }
        return mapped
    }

    public func createTextDynamic(text: String) async throws -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw BiliAPIError.apiError(code: -400, message: "动态内容不能为空")
        }
        guard let creds = try await client.router.credentials(for: .main),
              creds.isLoggedIn,
              !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.api)/x/dynamic/feed/create/dyn") else {
            throw BiliAPIError.invalidURL
        }

        let bodyObj: [String: Any] = [
            "dyn_req": [
                "content": [
                    "contents": [
                        [
                            "raw_text": trimmed,
                            "type": 1,
                            "biz_id": "",
                        ],
                    ],
                ],
                "scene": 1,
                "meta": [
                    "app_meta": [
                        "from": "create.dynamic.web",
                        "mobi_app": "web",
                    ],
                ],
            ],
        ]
        let bodyData = try JSONSerialization.data(withJSONObject: bodyObj)

        struct CreateDynPayload: Decodable, Sendable {
            let dynIdStr: String?
            private enum CodingKeys: String, CodingKey {
                case dynIdStr = "dyn_id_str"
            }
        }

        let payload: CreateDynPayload = try await client.request(
            url: url,
            method: .post,
            queryItems: [SignedQueryItem(name: "csrf", value: creds.csrf)],
            headers: [
                "Content-Type": "application/json",
                "Referer": "\(BiliHost.web)/",
            ],
            body: bodyData,
            role: .main,
            signing: .none
        )
        return payload.dynIdStr ?? ""
    }

    public func repostDynamic(origDynIdStr: String, content: String = "转发动态") async throws -> String {
        guard !origDynIdStr.isEmpty else {
            throw BiliAPIError.apiError(code: -400, message: "无效的原动态 ID")
        }
        guard let creds = try await client.router.credentials(for: .main),
              creds.isLoggedIn,
              !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.api)/x/dynamic/feed/create/dyn") else {
            throw BiliAPIError.invalidURL
        }

        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalText = trimmed.isEmpty ? "转发动态" : trimmed
        let bodyObj: [String: Any] = [
            "dyn_req": [
                "content": [
                    "contents": [
                        [
                            "raw_text": finalText,
                            "type": 1,
                            "biz_id": "",
                        ],
                    ],
                ],
                "scene": 4,
                "meta": [
                    "app_meta": [
                        "from": "create.dynamic.web",
                        "mobi_app": "web",
                    ],
                ],
            ],
            "web_repost_src": [
                "dyn_id_str": origDynIdStr,
            ],
        ]
        let bodyData = try JSONSerialization.data(withJSONObject: bodyObj)

        struct CreateDynPayload: Decodable, Sendable {
            let dynIdStr: String?
            private enum CodingKeys: String, CodingKey {
                case dynIdStr = "dyn_id_str"
            }
        }

        let payload: CreateDynPayload = try await client.request(
            url: url,
            method: .post,
            queryItems: [SignedQueryItem(name: "csrf", value: creds.csrf)],
            headers: [
                "Content-Type": "application/json",
                "Referer": "\(BiliHost.web)/",
            ],
            body: bodyData,
            role: .main,
            signing: .none
        )
        return payload.dynIdStr ?? ""
    }

    /// 删除动态（对齐 PiliPlus Api.removeDynamic）
    public func removeDynamic(dynIdStr: String, dynType: Int? = nil, ridStr: String? = nil) async throws {
        guard !dynIdStr.isEmpty else {
            throw BiliAPIError.apiError(code: -400, message: "无效的动态 ID")
        }
        guard let creds = try await client.router.credentials(for: .main),
              creds.isLoggedIn,
              !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.api)/x/dynamic/feed/operate/remove") else {
            throw BiliAPIError.invalidURL
        }
        var bodyObj: [String: Any] = ["dyn_id_str": dynIdStr]
        if let dynType { bodyObj["dyn_type"] = dynType }
        if let ridStr, !ridStr.isEmpty { bodyObj["rid_str"] = ridStr }
        let bodyData = try JSONSerialization.data(withJSONObject: bodyObj)
        let envelope: BiliEnvelope<EmptyResponseData> = try await client.sendEnvelope(
            url: url,
            method: .post,
            queryItems: [
                SignedQueryItem(name: "platform", value: "web"),
                SignedQueryItem(name: "csrf", value: creds.csrf),
            ],
            headers: ["Content-Type": "application/json"],
            body: bodyData,
            role: .main,
            signing: .none
        )
        guard envelope.code == 0 else {
            throw BiliAPIError.apiError(code: envelope.code, message: envelope.message)
        }
    }

    /// 置顶 / 取消置顶动态（对齐 PiliPlus Api.setTopDyn / Api.rmTopDyn）
    public func setTopDynamic(dynIdStr: String, isTop: Bool) async throws {
        guard !dynIdStr.isEmpty else {
            throw BiliAPIError.apiError(code: -400, message: "无效的动态 ID")
        }
        guard let creds = try await client.router.credentials(for: .main),
              creds.isLoggedIn,
              !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        let path = isTop ? "/x/dynamic/feed/space/set_top" : "/x/dynamic/feed/space/rm_top"
        guard let url = URL(string: "\(BiliHost.api)\(path)") else {
            throw BiliAPIError.invalidURL
        }
        let bodyData = try JSONSerialization.data(withJSONObject: ["dyn_str": dynIdStr])
        let envelope: BiliEnvelope<EmptyResponseData> = try await client.sendEnvelope(
            url: url,
            method: .post,
            queryItems: [SignedQueryItem(name: "csrf", value: creds.csrf)],
            headers: ["Content-Type": "application/json"],
            body: bodyData,
            role: .main,
            signing: .none
        )
        guard envelope.code == 0 else {
            throw BiliAPIError.apiError(code: envelope.code, message: envelope.message)
        }
    }

    /// 编辑动态（对齐 PiliPlus Api.editDyn）
    public func editDynamic(
        dynIdStr: String,
        text: String,
        topic: DynamicTopicItem? = nil
    ) async throws {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !dynIdStr.isEmpty else {
            throw BiliAPIError.apiError(code: -400, message: "无效的动态 ID")
        }
        guard !trimmed.isEmpty else {
            throw BiliAPIError.apiError(code: -400, message: "动态内容不能为空")
        }
        guard let creds = try await client.router.credentials(for: .main),
              creds.isLoggedIn,
              !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.api)/x/dynamic/feed/edit/dyn") else {
            throw BiliAPIError.invalidURL
        }
        let uploadId = "\(creds.mid)_\(Int64(Date().timeIntervalSince1970))_\(Int.random(in: 1000...9999))"
        var dynReq: [String: Any] = [
            "content": [
                "contents": [
                    ["raw_text": trimmed, "type": 1, "biz_id": ""]
                ]
            ],
            "scene": 1,
            "upload_id": uploadId,
            "meta": ["app_meta": ["from": "create.dynamic.web", "mobi_app": "web"]],
        ]
        if let topic, topic.id > 0 {
            dynReq["topic"] = [
                "id": topic.id,
                "name": topic.name,
                "from_source": "dyn.web.list",
                "from_topic_id": 0,
            ]
        }
        let bodyData = try JSONSerialization.data(withJSONObject: [
            "dyn_req": dynReq,
            "dyn_id_str": dynIdStr,
        ])
        let envelope: BiliEnvelope<EmptyResponseData> = try await client.sendEnvelope(
            url: url,
            method: .post,
            queryItems: [
                SignedQueryItem(name: "platform", value: "web"),
                SignedQueryItem(name: "csrf", value: creds.csrf),
                SignedQueryItem(name: "x-bili-device-req-json", value: #"{"platform":"web","device":"pc","spmid":"333.1368"}"#),
                SignedQueryItem(name: "w_dyn_req.upload_id", value: uploadId),
                SignedQueryItem(name: "w_dyn_req.meta", value: #"{"app_meta":{"from":"create.dynamic.web","mobi_app":"web"}}"#),
            ],
            headers: ["Content-Type": "application/json"],
            body: bodyData,
            role: .main,
            signing: .wbi
        )
        guard envelope.code == 0 else {
            throw BiliAPIError.apiError(code: envelope.code, message: envelope.message)
        }
    }

    /// 获取话题下的动态列表（对齐 PiliPlus Api.topicFeed）
    public func fetchTopicFeed(
        topicId: Int64,
        offset: String? = nil,
        sortBy: Int = 2
    ) async throws -> DynamicFeedPage {
        guard topicId > 0 else {
            return DynamicFeedPage(items: [], offset: "", hasMore: false)
        }
        guard let url = URL(string: "\(BiliHost.api)/x/polymer/web-dynamic/v1/feed/topic") else {
            throw BiliAPIError.invalidURL
        }
        var queryItems = [
            SignedQueryItem(name: "topic_id", value: String(topicId)),
            SignedQueryItem(name: "sort_by", value: String(sortBy)),
            SignedQueryItem(name: "page_size", value: "20"),
            SignedQueryItem(name: "source", value: "Web"),
            SignedQueryItem(name: "features", value: Self.defaultFeatures),
        ]
        if let offset, !offset.isEmpty {
            queryItems.append(SignedQueryItem(name: "offset", value: offset))
        }
        struct TopicFeedPayload: Decodable, Sendable {
            struct TopicCardList: Decodable, Sendable {
                struct CardEntry: Decodable, Sendable {
                    let dynamicCardItem: DynamicFeedResponsePayload.Item?
                    private enum CodingKeys: String, CodingKey {
                        case dynamicCardItem = "dynamic_card_item"
                    }
                }
                let hasMore: Bool?
                let offset: String?
                let items: [CardEntry]?

                private enum CodingKeys: String, CodingKey {
                    case hasMore = "has_more"
                    case offset
                    case items
                }
            }
            let topicCardList: TopicCardList?
            private enum CodingKeys: String, CodingKey {
                case topicCardList = "topic_card_list"
            }
        }
        let payload: TopicFeedPayload = try await client.request(
            url: url,
            method: .get,
            queryItems: queryItems,
            role: .main,
            signing: .none
        )
        let cardList = payload.topicCardList
        let dynItems = (cardList?.items ?? []).compactMap(\.dynamicCardItem)
        return Self.mapDynamicFeedPayload(
            DynamicFeedResponsePayload(
                hasMore: cardList?.hasMore ?? false,
                offset: cardList?.offset ?? "",
                items: dynItems
            )
        )
    }

    public func likeDynamic(dynIdStr: String, isLike: Bool) async throws {
        guard !dynIdStr.isEmpty else {
            throw BiliAPIError.apiError(code: -400, message: "无效的动态 ID")
        }
        guard let creds = try await client.router.credentials(for: .main),
              creds.isLoggedIn,
              !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.api)/x/dynamic/feed/dyn/thumb") else {
            throw BiliAPIError.invalidURL
        }
        let form = [
            "dyn_id_str=\(BiliCrypto.rfc3986Encode(dynIdStr))",
            "up=\(isLike ? 1 : 2)",
            "csrf=\(BiliCrypto.rfc3986Encode(creds.csrf))",
        ].joined(separator: "&")
        let envelope: BiliEnvelope<EmptyResponseData> = try await client.sendEnvelope(
            url: url,
            method: .post,
            headers: [
                "Content-Type": "application/x-www-form-urlencoded",
                "Referer": "\(BiliHost.web)/",
            ],
            body: Data(form.utf8),
            role: .main,
            signing: .none
        )
        guard envelope.code == 0 else {
            throw BiliAPIError.apiError(code: envelope.code, message: envelope.message)
        }
    }

    public func fetchUnreadCount() async throws -> Int {
        guard (try? await client.router.hasLoggedInCredentials(for: .main)) == true else {
            return 0
        }
        guard let url = URL(string: "\(BiliHost.api)/x/web-interface/dynamic/entrance") else {
            throw BiliAPIError.invalidURL
        }

        struct EntrancePayload: Decodable, Sendable {
            struct UpdateInfo: Decodable, Sendable {
                struct Item: Decodable, Sendable {
                    let count: Int?
                }
                let item: Item?
            }
            let updateInfo: UpdateInfo?
            let updateNum: Int?

            private enum CodingKeys: String, CodingKey {
                case updateInfo = "update_info"
                case updateNum = "update_num"
            }
        }

        let payload: EntrancePayload = try await client.request(
            url: url,
            method: .get,
            role: .main,
            signing: .none
        )
        return max(0, payload.updateInfo?.item?.count ?? payload.updateNum ?? 0)
    }

    private static func mapDynamicFeedPayload(_ payload: DynamicFeedResponsePayload) -> DynamicFeedPage {
        let items = (payload.items ?? []).compactMap { raw -> DynamicFeedItem? in
            guard let idStr = raw.idStr, !idStr.isEmpty else { return nil }
            let authorRaw = raw.modules?.moduleAuthor
            let author = DynamicAuthor(
                mid: authorRaw?.mid ?? 0,
                name: authorRaw?.name ?? "",
                face: authorRaw?.face ?? "",
                pubAction: authorRaw?.pubAction ?? "",
                pubTime: authorRaw?.pubTime ?? ""
            )

            let dynRaw = raw.modules?.moduleDynamic
            let major = dynRaw?.major

            let opusTitle = (major?.opus?.title ?? major?.article?.title ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let opusJumpURL = (major?.opus?.jumpURL ?? major?.article?.jumpURL ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let foldHasFullText = major?.opus?.foldAction?.contains("全文") == true
            let extractedCvId = major?.article?.id?.value
                ?? Self.extractCvId(from: opusJumpURL)
                ?? ((raw.basic?.commentType == 12) ? Int64(raw.basic?.commentIdStr ?? "") : nil)
                ?? 0
            let isOpusOrArticle = (raw.type == "DYNAMIC_TYPE_ARTICLE")
                || extractedCvId > 0
                || !opusTitle.isEmpty
                || author.pubAction.contains("文章")
                || foldHasFullText

            let textCandidates: [String?] = [
                dynRaw?.desc?.text,
                major?.opus?.summary?.text,
                major?.article?.desc,
                major?.archive?.desc,
            ]
            let rawBodyText = textCandidates
                .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first(where: { !$0.isEmpty }) ?? ""
            let bodyText = isOpusOrArticle ? Self.sanitizeOpusSummary(rawBodyText) : rawBodyText

            let emotes = Self.extractEmotes(
                descNodes: dynRaw?.desc?.richTextNodes,
                opusNodes: major?.opus?.summary?.richTextNodes
            )

            var linkedVideo: VideoCardItem?
            if let archive = major?.archive {
                let bvid = archive.bvid ?? ""
                let aid = archive.aid?.value ?? 0
                if !bvid.isEmpty || aid > 0 {
                    linkedVideo = VideoCardItem(
                        bvid: bvid,
                        aid: aid,
                        title: archive.title ?? "",
                        pic: archive.cover ?? "",
                        duration: BiliDurationParser.parse(archive.durationText ?? ""),
                        owner: VideoOwner(mid: author.mid, name: author.name, face: author.face),
                        stat: VideoStat(
                            view: archive.stat?.play?.value ?? 0,
                            danmaku: archive.stat?.danmaku?.value ?? 0
                        )
                    )
                }
            } else if let pgc = major?.pgc, (pgc.epid?.value ?? 0) > 0 || (pgc.seasonId?.value ?? 0) > 0 {
                linkedVideo = VideoCardItem(
                    bvid: "",
                    aid: 0,
                    title: pgc.title ?? "",
                    pic: pgc.cover ?? "",
                    duration: 0,
                    owner: VideoOwner(mid: author.mid, name: author.name, face: author.face),
                    stat: VideoStat(
                        view: pgc.stat?.play?.value ?? 0,
                        danmaku: pgc.stat?.danmaku?.value ?? 0
                    ),
                    epId: pgc.epid?.value ?? 0,
                    seasonId: pgc.seasonId?.value ?? 0
                )
            }

            let liveRoom = Self.parseLiveRcmd(major?.liveRcmd?.content, author: author)

            var images: [String] = []
            var livePhotoURLs: [String: String] = [:]
            if let opusPics = major?.opus?.pics {
                for pic in opusPics {
                    guard let url = pic.url, !url.isEmpty else { continue }
                    images.append(url)
                    if let live = pic.liveURL, !live.isEmpty {
                        livePhotoURLs[url] = live
                    }
                }
            } else if let articleCovers = major?.article?.covers {
                for cover in articleCovers where !cover.isEmpty {
                    images.append(cover)
                }
            } else if let drawItems = major?.draw?.items {
                for drawItem in drawItems {
                    guard let src = drawItem.src, !src.isEmpty else { continue }
                    images.append(src)
                    if let live = drawItem.liveURL, !live.isEmpty {
                        livePhotoURLs[src] = live
                    }
                }
            }

            let origItem = raw.orig.flatMap { Self.mapOrigItem($0) }
            let statModule = raw.modules?.moduleStat
            let topicId = dynRaw?.topic?.id?.value ?? 0
            let topicName = (dynRaw?.topic?.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let voteId = dynRaw?.additional?.vote?.voteId?.value ?? 0
            let voteTitle = (dynRaw?.additional?.vote?.desc ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let isTop = (raw.modules?.moduleTag?.text ?? "").contains("置顶")

            return DynamicFeedItem(
                idStr: idStr,
                type: raw.type ?? "",
                author: author,
                text: bodyText,
                opusTitle: opusTitle,
                opusJumpURL: opusJumpURL,
                articleCvId: extractedCvId,
                hasFullOpus: foldHasFullText || (major?.type == "MAJOR_TYPE_OPUS" && isOpusOrArticle),
                topicId: topicId,
                topicName: topicName,
                voteId: voteId,
                voteTitle: voteTitle,
                isTop: isTop,
                emotes: emotes,
                video: linkedVideo,
                liveRoom: liveRoom,
                images: images,
                livePhotoURLs: livePhotoURLs,
                commentIdStr: raw.basic?.commentIdStr ?? "",
                commentType: raw.basic?.commentType ?? (linkedVideo != nil ? 1 : (extractedCvId > 0 ? 12 : 17)),
                forwardCount: statModule?.forward?.count?.value ?? 0,
                commentCount: statModule?.comment?.count?.value ?? 0,
                likeCount: statModule?.like?.count?.value ?? 0,
                isLiked: statModule?.like?.status ?? false,
                orig: origItem
            )
        }

        return DynamicFeedPage(
            items: items,
            offset: payload.offset ?? "",
            hasMore: payload.hasMore ?? false
        )
    }

    private static func mapOrigItem(_ raw: DynamicFeedResponsePayload.Item) -> DynamicOrigItem? {
        let idStr = raw.idStr ?? ""
        let authorRaw = raw.modules?.moduleAuthor
        let author = DynamicAuthor(
            mid: authorRaw?.mid ?? 0,
            name: authorRaw?.name ?? "",
            face: authorRaw?.face ?? "",
            pubAction: authorRaw?.pubAction ?? "",
            pubTime: authorRaw?.pubTime ?? ""
        )

        let dynRaw = raw.modules?.moduleDynamic
        let major = dynRaw?.major

        let textCandidates: [String?] = [
            dynRaw?.desc?.text,
            major?.opus?.summary?.text,
            major?.opus?.title,
            major?.archive?.desc,
        ]
        let bodyText = textCandidates
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty }) ?? ""

        let emotes = Self.extractEmotes(
            descNodes: dynRaw?.desc?.richTextNodes,
            opusNodes: major?.opus?.summary?.richTextNodes
        )

        var linkedVideo: VideoCardItem?
        if let archive = major?.archive {
            let bvid = archive.bvid ?? ""
            let aid = archive.aid?.value ?? 0
            if !bvid.isEmpty || aid > 0 {
                linkedVideo = VideoCardItem(
                    bvid: bvid,
                    aid: aid,
                    title: archive.title ?? "",
                    pic: archive.cover ?? "",
                    duration: BiliDurationParser.parse(archive.durationText ?? ""),
                    owner: VideoOwner(mid: author.mid, name: author.name, face: author.face),
                    stat: VideoStat(
                        view: archive.stat?.play?.value ?? 0,
                        danmaku: archive.stat?.danmaku?.value ?? 0
                    )
                )
            }
        }

        var images: [String] = []
        var livePhotoURLs: [String: String] = [:]
        if let opusPics = major?.opus?.pics {
            for pic in opusPics {
                guard let url = pic.url, !url.isEmpty else { continue }
                images.append(url)
                if let live = pic.liveURL, !live.isEmpty {
                    livePhotoURLs[url] = live
                }
            }
        } else if let drawItems = major?.draw?.items {
            for drawItem in drawItems {
                guard let src = drawItem.src, !src.isEmpty else { continue }
                images.append(src)
                if let live = drawItem.liveURL, !live.isEmpty {
                    livePhotoURLs[src] = live
                }
            }
        }

        guard !bodyText.isEmpty || linkedVideo != nil || !images.isEmpty || !author.name.isEmpty else {
            return nil
        }

        return DynamicOrigItem(
            idStr: idStr,
            type: raw.type ?? "",
            author: author,
            text: bodyText,
            emotes: emotes,
            video: linkedVideo,
            images: images,
            livePhotoURLs: livePhotoURLs
        )
    }

    private static func extractEmotes(
        descNodes: [DynamicFeedResponsePayload.Item.Modules.DynamicModule.RichTextNode]?,
        opusNodes: [DynamicFeedResponsePayload.Item.Modules.DynamicModule.RichTextNode]?
    ) -> [String: ReplyCommentEmote] {
        var result: [String: ReplyCommentEmote] = [:]
        for node in (descNodes ?? []) + (opusNodes ?? []) {
            guard node.type == "RICH_TEXT_NODE_TYPE_EMOJI",
                  let emoji = node.emoji,
                  let rawText = emoji.text ?? node.text,
                  !rawText.isEmpty,
                  let iconURL = emoji.iconURL,
                  !iconURL.isEmpty else {
                continue
            }
            if result[rawText] == nil {
                result[rawText] = ReplyCommentEmote(
                    text: rawText,
                    url: iconURL,
                    size: emoji.size ?? 1
                )
            }
        }
        return result
    }

    private static func extractCvId(from jumpURL: String) -> Int64? {
        guard !jumpURL.isEmpty,
              let regex = try? NSRegularExpression(pattern: #"/read/cv(\d+)"#) else {
            return nil
        }
        let ns = jumpURL as NSString
        guard let match = regex.firstMatch(in: jumpURL, range: NSRange(location: 0, length: ns.length)),
              match.numberOfRanges > 1 else {
            return nil
        }
        return Int64(ns.substring(with: match.range(at: 1)))
    }

    private static func parseLiveRcmd(_ contentJSON: String?, author: DynamicAuthor) -> LiveRoomCard? {
        guard let raw = contentJSON?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty,
              let data = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let info = obj["live_play_info"] as? [String: Any] else {
            return nil
        }
        let roomId = (info["room_id"] as? NSNumber)?.int64Value ?? 0
        guard roomId > 0 else { return nil }
        let uid = (info["uid"] as? NSNumber)?.int64Value ?? author.mid
        let title = (info["title"] as? String) ?? "直播间 \(roomId)"
        let cover = (info["cover"] as? String) ?? ""
        let areaName = (info["area_name"] as? String) ?? ""
        let parentAreaName = (info["parent_area_name"] as? String) ?? ""
        let watchedDict = info["watched_show"] as? [String: Any]
        let watchedNum = (watchedDict?["num"] as? NSNumber)?.int64Value
            ?? (info["online"] as? NSNumber)?.int64Value
            ?? 0
        return LiveRoomCard(
            roomId: roomId,
            uid: uid,
            title: title,
            uname: author.name,
            face: author.face,
            cover: cover,
            areaName: areaName,
            parentAreaName: parentAreaName,
            online: watchedNum
        )
    }

    /// Strips raw `[图片]` placeholder lines that Bilibili injects into Opus summary text.
    private static func sanitizeOpusSummary(_ raw: String) -> String {
        let lines = raw.components(separatedBy: .newlines)
        var cleaned: [String] = []
        for line in lines {
            let trimmed = line
                .replacingOccurrences(of: "[图片]", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed == "..." || trimmed == "…" {
                continue
            }
            cleaned.append(trimmed)
        }
        return cleaned.joined(separator: "\n")
    }
}
